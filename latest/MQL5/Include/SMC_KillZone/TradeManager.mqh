//+------------------------------------------------------------------+
//|                                                 TradeManager.mqh |
//|  Order placement (market / limit / stop, layered), OCO, pending   |
//|  expiry, partial take-profits at 1R/2R/3R, breakeven, trailing    |
//|  stop, retry logic and restart recovery.                          |
//|  Install path: MQL5/Include/SMC_KillZone/TradeManager.mqh         |
//+------------------------------------------------------------------+
#ifndef SMCKZ_TRADEMANAGER_MQH
#define SMCKZ_TRADEMANAGER_MQH

#include <Trade/Trade.mqh>
#include <Trade/PositionInfo.mqh>
#include <Trade/OrderInfo.mqh>
#include <Trade/SymbolInfo.mqh>
#include <SMC_KillZone/Common.mqh>
#include <SMC_KillZone/RiskManager.mqh>

//--- order group codes stored in the comment
#define GROUP_LIMIT  'L'
#define GROUP_STOP   'S'
#define GROUP_MARKET 'M'

//--- how the partial targets are split
#define SPLIT_NONE   0
#define SPLIT_VOLUME 1   // % of total volume at each target
#define SPLIT_LAYER  2   // whole layers assigned to targets (too small to split)

struct STradeConfig
  {
   ulong             magic;
   ENUM_TIMEFRAMES   tf;
   int               deviationPoints;
   int               maxRetries;
   int               retryDelayMs;
   ENUM_TP_MODE      tpMode;
   ENUM_SINGLE_TP_R  singleR;
   double            tp1Percent;
   double            tp2Percent;
   bool              useBreakeven;
   int               beOffsetPoints;
   ENUM_TRAIL_MODE   trailMode;
   double            trailStartR;
   int               trailPoints;
   double            trailATRMult;
   int               trailStepPoints;
   int               trailSwingBufferPoints;
   int               pendingExpiryBars;   // 0 = no bar-based expiry
   bool              drawPlan;
  };

//--- One order group of a setup (limit layers, stop layers or market layers).
struct SOrderGroup
  {
   ushort            group;                 // GROUP_LIMIT / GROUP_STOP / GROUP_MARKET
   ENUM_ORDER_TYPE   type;                  // BUY_LIMIT, SELL_STOP, BUY, ...
   double            prices[SMCKZ_LAYERS];  // entry price per layer
   double            lots[SMCKZ_LAYERS];    // 0 = layer not placed
   double            tp;                    // broker-side final target
  };

//--- Live state of one setup (all layers share the id and one stop loss).
struct SSetup
  {
   long              id;
   int               dir;
   double            sl0;        // initial stop loss (defines R)
   bool              tp1Done;
   bool              tp2Done;
   double            refEntry;   // average entry (frozen at TP1)
   double            refR;       // |refEntry - sl0| (frozen at TP1)
   int               split;      // SPLIT_*
   double            tp2Vol;     // volume to close at TP2 (SPLIT_VOLUME)
   int               tp2Layer;   // layer closed at TP2 (SPLIT_LAYER), 0 = none
   double            lastSig;    // sum(volume*price) last time TPs were aligned
   datetime          emptySince; // first time no order/position was found
  };

//--- Snapshot of one position belonging to a setup.
struct SPosSnap
  {
   ulong             ticket;
   int               layer;
   ushort            group;
   double            volume;
   double            price;
  };

//--- Inputs for the per-tick management pass.
struct SManageInput
  {
   datetime          now;
   double            atr;
   bool              swingLowValid;
   double            swingLow;
   bool              swingHighValid;
   double            swingHigh;
   bool              marketOpen;
  };

//+------------------------------------------------------------------+
//| CTradeManager                                                     |
//+------------------------------------------------------------------+
class CTradeManager
  {
private:
   STradeConfig      m_cfg;
   string            m_symbol;
   CTrade            m_trade;
   CPositionInfo     m_pos;
   COrderInfo        m_ord;
   CSymbolInfo       m_si;
   CRiskManager     *m_risk;
   SSetup            m_setups[];
   long              m_placedIds[];
   string            m_gv;
   bool              m_persist;
   bool              m_expirySpecified;
   ENUM_ORDER_TYPE_FILLING m_filling;

   //--- comments / ids
   string            MakeComment(const long id, const int layer, const ushort group) const;
   bool              ParseComment(const string comment, long &id, int &layer, ushort &group) const;
   void              ResolveIds(const string comment, const datetime openTime, long &id, int &layer, ushort &group) const;
   int               FindSetup(const long id) const;
   int               AddSetup(const long id, const int dir, const double sl0);
   void              RemoveSetup(const int index);

   //--- persistence
   string            GvName(const long id, const string field) const;
   void              SaveSetup(const SSetup &s) const;
   void              LoadSetup(SSetup &s) const;
   void              DeleteSetupGV(const long id) const;

   //--- low-level trade operations
   bool              IsSuccess(const uint rc) const;
   bool              IsRetryable(const uint rc) const;
   void              LogResult(const string action, const bool ok);
   double            StopsLevelPrice() const;
   double            FreezeLevelPrice() const;
   double            FloorToStep(const double volume) const;
   bool              SendMarket(const int dir, const double vol, const double sl, const double tp, const string comment);
   bool              SendPending(const ENUM_ORDER_TYPE type, const double vol, const double price, const double sl,
                                 const double tp, const datetime expiry, const string comment);
   bool              ModifyPosition(const ulong ticket, const double sl, const double tp);
   bool              ClosePosition(const ulong ticket, const double vol, const double posVol);
   bool              DeleteOrder(const ulong ticket);

   //--- management helpers
   int               CollectPositions(const long id, SPosSnap &snaps[]);
   int               DeleteSetupOrders(const long id, const ushort onlyGroup);
   void              ExpireOrders(const long id, const datetime now);
   double            CloseVolume(SPosSnap &snaps[], const double volume);
   int               CloseLayer(const SPosSnap &snaps[], const int layer);
   void              TryImproveSL(const ulong ticket, const int dir, const double newSL, const double minStep);
   void              SetTP(const ulong ticket, const int dir, const double tp);
   void              OnFirstTarget(const int index, SPosSnap &snaps[]);
   void              ManageSetup(const int index, const SManageInput &in);
   void              SyncSetups();
   void              DrawPlan(const long id, const int dir, const SOrderGroup &g, const double sl, const datetime now);

public:
                     CTradeManager();
   bool              Init(const string symbol, const STradeConfig &cfg, CRiskManager *risk);
   void              Recover();
   bool              ValidatePending(const ENUM_ORDER_TYPE type, const double price, const double sl,
                                     const double tp, string &why);
   int               PlaceSetup(const long id, const int dir, const double sl, const SOrderGroup &groups[],
                                const int groupCount, const datetime now);
   void              Manage(const SManageInput &in);
   int               CancelAllPendings(const string reason);
   int               CloseAllPositions(const string reason);
   bool              HasActiveSetup(const int dir) const;
   int               ActiveSetups() const { return(ArraySize(m_setups)); }
   int               CountSetupsSince(const datetime from) const;
   int               CountPositions();
   int               CountPendings();
   double            FloatingPL();
   bool              IsHedging() const;
   double            StopsLevel() const { return(StopsLevelPrice()); }
   string            FillingText() const;
  };

//+------------------------------------------------------------------+
CTradeManager::CTradeManager()
  {
   m_symbol          = _Symbol;
   m_risk            = NULL;
   m_gv              = "";
   m_persist         = false;
   m_expirySpecified = false;
   m_filling         = ORDER_FILLING_FOK;
  }

//+------------------------------------------------------------------+
//| Configure CTrade: magic, slippage, filling mode, logging.         |
//+------------------------------------------------------------------+
bool CTradeManager::Init(const string symbol, const STradeConfig &cfg, CRiskManager *risk)
  {
   m_symbol  = symbol;
   m_cfg     = cfg;
   m_risk    = risk;
   m_persist = !SMC_IsTester();
   m_gv      = SMCKZ_PREFIX + IntegerToString((long)cfg.magic) + "_" + symbol + "_S";
   if(!m_si.Name(symbol))
      return(false);

   //--- filling mode: FOK if allowed, else IOC, else RETURN
   long fillFlags = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      m_filling = ORDER_FILLING_FOK;
   else
      if((fillFlags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
         m_filling = ORDER_FILLING_IOC;
      else
         m_filling = ORDER_FILLING_RETURN;

   long expFlags = SymbolInfoInteger(symbol, SYMBOL_EXPIRATION_MODE);
   m_expirySpecified = ((expFlags & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED);

   m_trade.SetExpertMagicNumber(cfg.magic);
   m_trade.SetDeviationInPoints((ulong)MathMax(0, cfg.deviationPoints));
   m_trade.SetTypeFilling(m_filling);
   m_trade.SetMarginMode();
   m_trade.SetAsyncMode(false);
   m_trade.LogLevel(LOG_LEVEL_NO);   // we log every result ourselves
   return(true);
  }

string CTradeManager::FillingText() const
  {
   if(m_filling == ORDER_FILLING_FOK)
      return("FOK");
   if(m_filling == ORDER_FILLING_IOC)
      return("IOC");
   return("RETURN");
  }

bool CTradeManager::IsHedging() const
  {
   return((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
  }

//+------------------------------------------------------------------+
//| Comment format: SKZ<id>_L<layer><group>, e.g. SKZ29651234_L2L     |
//+------------------------------------------------------------------+
string CTradeManager::MakeComment(const long id, const int layer, const ushort group) const
  {
   return(SMCKZ_COMMENT_TAG + IntegerToString(id) + "_L" + IntegerToString(layer) + ShortToString(group));
  }

bool CTradeManager::ParseComment(const string comment, long &id, int &layer, ushort &group) const
  {
   int tagLen = StringLen(SMCKZ_COMMENT_TAG);
   if(StringFind(comment, SMCKZ_COMMENT_TAG) != 0)
      return(false);
   int us = StringFind(comment, "_L", tagLen);
   if(us <= tagLen || StringLen(comment) < us + 4)
      return(false);
   id = StringToInteger(StringSubstr(comment, tagLen, us - tagLen));
   layer = (int)StringToInteger(StringSubstr(comment, us + 2, 1));
   group = StringGetCharacter(comment, us + 3);
   if(id <= 0 || layer < 1 || layer > SMCKZ_LAYERS)
      return(false);
   return(group == GROUP_LIMIT || group == GROUP_STOP || group == GROUP_MARKET);
  }

//+------------------------------------------------------------------+
//| If a broker altered the comment, fall back to an id derived from  |
//| the open time so the position is still managed consistently.      |
//+------------------------------------------------------------------+
void CTradeManager::ResolveIds(const string comment, const datetime openTime, long &id, int &layer, ushort &group) const
  {
   if(ParseComment(comment, id, layer, group))
      return;
   id    = (long)(openTime / 60);
   layer = 1;
   group = GROUP_MARKET;
  }

int CTradeManager::FindSetup(const long id) const
  {
   for(int i = 0; i < ArraySize(m_setups); i++)
      if(m_setups[i].id == id)
         return(i);
   return(-1);
  }

int CTradeManager::AddSetup(const long id, const int dir, const double sl0)
  {
   int n = ArraySize(m_setups);
   ArrayResize(m_setups, n + 1);
   m_setups[n].id         = id;
   m_setups[n].dir        = dir;
   m_setups[n].sl0        = sl0;
   m_setups[n].tp1Done    = false;
   m_setups[n].tp2Done    = false;
   m_setups[n].refEntry   = 0.0;
   m_setups[n].refR       = 0.0;
   m_setups[n].split      = SPLIT_NONE;
   m_setups[n].tp2Vol     = 0.0;
   m_setups[n].tp2Layer   = 0;
   m_setups[n].lastSig    = 0.0;
   m_setups[n].emptySince = 0;

   bool known = false;
   for(int i = 0; i < ArraySize(m_placedIds); i++)
      if(m_placedIds[i] == id)
         known = true;
   if(!known)
     {
      int p = ArraySize(m_placedIds);
      ArrayResize(m_placedIds, p + 1);
      m_placedIds[p] = id;
     }
   return(n);
  }

void CTradeManager::RemoveSetup(const int index)
  {
   int n = ArraySize(m_setups);
   if(index < 0 || index >= n)
      return;
   for(int i = index; i < n - 1; i++)
      m_setups[i] = m_setups[i + 1];
   ArrayResize(m_setups, n - 1);
  }

//+------------------------------------------------------------------+
//| Persistence via terminal global variables (skipped in tester).    |
//+------------------------------------------------------------------+
string CTradeManager::GvName(const long id, const string field) const
  {
   return(m_gv + IntegerToString(id) + "_" + field);
  }

void CTradeManager::SaveSetup(const SSetup &s) const
  {
   if(!m_persist)
      return;
   GlobalVariableSet(GvName(s.id, "SL0"), s.sl0);
   GlobalVariableSet(GvName(s.id, "DIR"), (double)s.dir);
   GlobalVariableSet(GvName(s.id, "TP1"), s.tp1Done ? 1.0 : 0.0);
   GlobalVariableSet(GvName(s.id, "TP2"), s.tp2Done ? 1.0 : 0.0);
   GlobalVariableSet(GvName(s.id, "REF"), s.refEntry);
   GlobalVariableSet(GvName(s.id, "R"), s.refR);
   GlobalVariableSet(GvName(s.id, "SPL"), (double)s.split);
   GlobalVariableSet(GvName(s.id, "T2V"), s.tp2Vol);
   GlobalVariableSet(GvName(s.id, "T2L"), (double)s.tp2Layer);
  }

void CTradeManager::LoadSetup(SSetup &s) const
  {
   if(!m_persist || !GlobalVariableCheck(GvName(s.id, "SL0")))
      return;
   s.sl0      = GlobalVariableGet(GvName(s.id, "SL0"));
   s.tp1Done  = GlobalVariableGet(GvName(s.id, "TP1")) > 0.5;
   s.tp2Done  = GlobalVariableGet(GvName(s.id, "TP2")) > 0.5;
   s.refEntry = GlobalVariableGet(GvName(s.id, "REF"));
   s.refR     = GlobalVariableGet(GvName(s.id, "R"));
   s.split    = (int)GlobalVariableGet(GvName(s.id, "SPL"));
   s.tp2Vol   = GlobalVariableGet(GvName(s.id, "T2V"));
   s.tp2Layer = (int)GlobalVariableGet(GvName(s.id, "T2L"));
  }

void CTradeManager::DeleteSetupGV(const long id) const
  {
   if(m_persist)
      GlobalVariablesDeleteAll(m_gv + IntegerToString(id) + "_");
  }

//+------------------------------------------------------------------+
//| Retcode classification                                            |
//+------------------------------------------------------------------+
bool CTradeManager::IsSuccess(const uint rc) const
  {
   return(rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL ||
          rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_NO_CHANGES);
  }

bool CTradeManager::IsRetryable(const uint rc) const
  {
   return(rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED ||
          rc == TRADE_RETCODE_PRICE_OFF || rc == TRADE_RETCODE_TIMEOUT ||
          rc == TRADE_RETCODE_CONNECTION || rc == TRADE_RETCODE_TOO_MANY_REQUESTS ||
          rc == TRADE_RETCODE_LOCKED);
  }

//--- Every trade request result goes to the Experts log.
void CTradeManager::LogResult(const string action, const bool ok)
  {
   SMC_Log(StringFormat("%s %s: retcode=%u (%s) order=%I64u deal=%I64u price=%s",
                        action, ok ? "OK" : "FAILED", m_trade.ResultRetcode(),
                        m_trade.ResultRetcodeDescription(), m_trade.ResultOrder(), m_trade.ResultDeal(),
                        DoubleToString(m_trade.ResultPrice(), (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
  }

//--- Minimum stop distance (plus one point of safety margin).
double CTradeManager::StopsLevelPrice() const
  {
   double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   long   lvl   = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
   return((double)(lvl + 1) * point);
  }

double CTradeManager::FreezeLevelPrice() const
  {
   double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   long   lvl   = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return((double)lvl * point);
  }

double CTradeManager::FloorToStep(const double volume) const
  {
   double step = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0)
      step = 0.01;
   return(NormalizeDouble(MathFloor(volume / step + 1e-7) * step, SMC_VolumeDigits(step)));
  }

//+------------------------------------------------------------------+
//| Market order with retries on requote / price change / timeouts.   |
//+------------------------------------------------------------------+
bool CTradeManager::SendMarket(const int dir, const double vol, const double sl, const double tp, const string comment)
  {
   string why = "";
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      if(!m_si.RefreshRates())
        {
         Sleep(m_cfg.retryDelayMs);
         continue;
        }
      double price = (dir > 0) ? m_si.Ask() : m_si.Bid();
      if(m_risk != NULL && !m_risk.CheckMargin(dir, vol, price, why))
        {
         SMC_Log("Market order skipped: " + why);
         return(false);
        }
      bool ok = (dir > 0) ? m_trade.Buy(vol, m_symbol, price, sl, tp, comment)
                          : m_trade.Sell(vol, m_symbol, price, sl, tp, comment);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("%s %.2f %s SL=%s TP=%s [%s] try %d", dir > 0 ? "BUY" : "SELL", vol, m_symbol,
                             DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), comment, attempt + 1), ok);
      if(ok)
         return(true);
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Pending order price/SL/TP validation against the live quote.      |
//+------------------------------------------------------------------+
bool CTradeManager::ValidatePending(const ENUM_ORDER_TYPE type, const double price, const double sl,
                                    const double tp, string &why)
  {
   if(!m_si.RefreshRates())
     {
      why = "no quote";
      return(false);
     }
   double ask   = m_si.Ask();
   double bid   = m_si.Bid();
   double stops = StopsLevelPrice();
   double dist  = MathMax(stops, FreezeLevelPrice());
   bool   isBuy = (type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP);

   if(type == ORDER_TYPE_BUY_LIMIT && price > ask - dist)
      why = "buy limit must be below Ask - stops level";
   if(type == ORDER_TYPE_SELL_LIMIT && price < bid + dist)
      why = "sell limit must be above Bid + stops level";
   if(type == ORDER_TYPE_BUY_STOP && price < ask + dist)
      why = "buy stop must be above Ask + stops level";
   if(type == ORDER_TYPE_SELL_STOP && price > bid - dist)
      why = "sell stop must be below Bid - stops level";
   if(why != "")
      return(false);

   if(isBuy)
     {
      if(sl > 0.0 && sl > price - stops)
         why = "SL too close to the entry";
      if(tp > 0.0 && tp < price + stops)
         why = "TP too close to the entry";
     }
   else
     {
      if(sl > 0.0 && sl < price + stops)
         why = "SL too close to the entry";
      if(tp > 0.0 && tp > price - stops)
         why = "TP too close to the entry";
     }
   return(why == "");
  }

//+------------------------------------------------------------------+
//| Pending order with retries. Broker-side expiry when supported.    |
//+------------------------------------------------------------------+
bool CTradeManager::SendPending(const ENUM_ORDER_TYPE type, const double vol, const double price, const double sl,
                                const double tp, const datetime expiry, const string comment)
  {
   int  dir = (type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP) ? 1 : -1;
   string why = "";
   ENUM_ORDER_TYPE_TIME typeTime = ORDER_TIME_GTC;
   datetime expTime = 0;
   if(expiry > 0 && m_expirySpecified)
     {
      typeTime = ORDER_TIME_SPECIFIED;
      expTime  = expiry;
     }
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      if(!ValidatePending(type, price, sl, tp, why))
        {
         SMC_Log(StringFormat("%s %.2f @ %s skipped: %s", EnumToString(type), vol, DoubleToString(price, _Digits), why));
         return(false);
        }
      if(m_risk != NULL && !m_risk.CheckMargin(dir, vol, price, why))
        {
         SMC_Log("Pending order skipped: " + why);
         return(false);
        }
      bool ok = false;
      switch(type)
        {
         case ORDER_TYPE_BUY_LIMIT:
            ok = m_trade.BuyLimit(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         case ORDER_TYPE_SELL_LIMIT:
            ok = m_trade.SellLimit(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         case ORDER_TYPE_BUY_STOP:
            ok = m_trade.BuyStop(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         case ORDER_TYPE_SELL_STOP:
            ok = m_trade.SellStop(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         default:
            return(false);
        }
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("%s %.2f @ %s SL=%s TP=%s [%s] try %d", EnumToString(type), vol,
                             DoubleToString(price, _Digits), DoubleToString(sl, _Digits),
                             DoubleToString(tp, _Digits), comment, attempt + 1), ok);
      if(ok)
         return(true);
      //--- some brokers reject specified expiry despite advertising it: retry as GTC
      if(rc == TRADE_RETCODE_INVALID_EXPIRATION && typeTime != ORDER_TIME_GTC)
        {
         typeTime = ORDER_TIME_GTC;
         expTime  = 0;
         continue;
        }
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

bool CTradeManager::ModifyPosition(const ulong ticket, const double sl, const double tp)
  {
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = m_trade.PositionModify(ticket, sl, tp);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("MODIFY #%I64u SL=%s TP=%s", ticket, DoubleToString(sl, _Digits), DoubleToString(tp, _Digits)), ok);
      if(ok)
         return(true);
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Close vol of a position (full close when vol >= position volume). |
//+------------------------------------------------------------------+
bool CTradeManager::ClosePosition(const ulong ticket, const double vol, const double posVol)
  {
   bool full = (vol >= posVol - 1e-9);
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = full ? m_trade.PositionClose(ticket, (ulong)m_cfg.deviationPoints)
                     : m_trade.PositionClosePartial(ticket, vol, (ulong)m_cfg.deviationPoints);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("CLOSE #%I64u %.2f%s", ticket, vol, full ? " (full)" : " (partial)"), ok);
      if(ok)
         return(true);
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

bool CTradeManager::DeleteOrder(const ulong ticket)
  {
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = m_trade.OrderDelete(ticket);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("DELETE order #%I64u", ticket), ok);
      if(ok)
         return(true);
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Place every layer of every group. Returns the number of orders    |
//| accepted. The setup record is created as soon as one succeeds.    |
//+------------------------------------------------------------------+
int CTradeManager::PlaceSetup(const long id, const int dir, const double sl, const SOrderGroup &groups[],
                              const int groupCount, const datetime now)
  {
   int placed = 0;
   datetime expiry = 0;
   if(m_cfg.pendingExpiryBars > 0)
      expiry = now + (datetime)(m_cfg.pendingExpiryBars * PeriodSeconds(m_cfg.tf));

   for(int g = 0; g < groupCount; g++)
     {
      for(int l = 0; l < SMCKZ_LAYERS; l++)
        {
         if(groups[g].lots[l] <= 0.0)
            continue;
         string comment = MakeComment(id, l + 1, groups[g].group);
         bool ok = false;
         if(groups[g].group == GROUP_MARKET)
            ok = SendMarket(dir, groups[g].lots[l], sl, groups[g].tp, comment);
         else
            ok = SendPending(groups[g].type, groups[g].lots[l], groups[g].prices[l], sl, groups[g].tp, expiry, comment);
         if(ok)
           {
            placed++;
            if(FindSetup(id) < 0)
              {
               int idx = AddSetup(id, dir, sl);
               SaveSetup(m_setups[idx]);
              }
           }
         else
            if(m_trade.ResultRetcode() == TRADE_RETCODE_NO_MONEY)
              {
               SMC_Log("Not enough money - remaining layers not placed.");
               return(placed);
              }
        }
      if(placed > 0)
         DrawPlan(id, dir, groups[g], sl, now);
     }
   return(placed);
  }

//+------------------------------------------------------------------+
//| Planned entry / SL / target lines for one group.                  |
//+------------------------------------------------------------------+
void CTradeManager::DrawPlan(const long id, const int dir, const SOrderGroup &g, const double sl, const datetime now)
  {
   if(!g_SMC_Draw || !m_cfg.drawPlan)
      return;
   datetime t2 = now + (datetime)(20 * PeriodSeconds(m_cfg.tf));
   string base = SMCKZ_PREFIX + "PLAN_" + IntegerToString(id) + "_" + ShortToString(g.group);
   double sumV = 0.0, sumPV = 0.0;
   for(int l = 0; l < SMCKZ_LAYERS; l++)
     {
      if(g.lots[l] <= 0.0)
         continue;
      sumV  += g.lots[l];
      sumPV += g.lots[l] * g.prices[l];
      string n = base + "_E" + IntegerToString(l + 1);
      SMC_DrawTrend(n, now, g.prices[l], t2, g.prices[l], clrDeepSkyBlue, STYLE_DASH, 1);
      SMC_DrawText(n + "_T", t2, g.prices[l], StringFormat("L%d %.2f", l + 1, g.lots[l]), clrDeepSkyBlue, ANCHOR_LEFT, 7);
     }
   if(sumV <= 0.0)
      return;
   double avg = sumPV / sumV;
   double r   = MathAbs(avg - sl);
   SMC_DrawTrend(base + "_SL", now, sl, t2, sl, clrRed, STYLE_SOLID, 1);
   SMC_DrawText(base + "_SL_T", t2, sl, "SL", clrRed, ANCHOR_LEFT, 7);
   for(int k = 1; k <= 3; k++)
     {
      double p = avg + dir * k * r;
      string n = base + "_TP" + IntegerToString(k);
      SMC_DrawTrend(n, now, p, t2, p, clrLimeGreen, STYLE_DOT, 1);
      SMC_DrawText(n + "_T", t2, p, IntegerToString(k) + "R", clrLimeGreen, ANCHOR_LEFT, 7);
     }
  }

//+------------------------------------------------------------------+
//| Rebuild setup records from the terminal after a restart and       |
//| recount today's setups from order history.                        |
//+------------------------------------------------------------------+
void CTradeManager::Recover()
  {
   ArrayResize(m_placedIds, 0);
   datetime now = SMC_ServerNow();
   if(HistorySelect(now - 3 * 86400, now + 86400))
     {
      for(int i = HistoryOrdersTotal() - 1; i >= 0; i--)
        {
         ulong ticket = HistoryOrderGetTicket(i);
         if(ticket == 0)
            continue;
         if((ulong)HistoryOrderGetInteger(ticket, ORDER_MAGIC) != m_cfg.magic ||
            HistoryOrderGetString(ticket, ORDER_SYMBOL) != m_symbol)
            continue;
         long id = 0;
         int layer = 0;
         ushort group = 0;
         if(!ParseComment(HistoryOrderGetString(ticket, ORDER_COMMENT), id, layer, group))
            continue;
         bool known = false;
         for(int k = 0; k < ArraySize(m_placedIds); k++)
            if(m_placedIds[k] == id)
               known = true;
         if(!known)
           {
            int p = ArraySize(m_placedIds);
            ArrayResize(m_placedIds, p + 1);
            m_placedIds[p] = id;
           }
        }
     }
   SyncSetups();
   if(ArraySize(m_setups) > 0)
      SMC_Log(StringFormat("Recovered %d active setup(s) from open positions/orders.", ArraySize(m_setups)));
  }

//+------------------------------------------------------------------+
//| Make sure every EA position/order has a setup record.             |
//+------------------------------------------------------------------+
void CTradeManager::SyncSetups()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_pos.SelectByIndex(i))
         continue;
      if(m_pos.Symbol() != m_symbol || m_pos.Magic() != (long)m_cfg.magic)
         continue;
      long id = 0;
      int layer = 0;
      ushort group = 0;
      ResolveIds(m_pos.Comment(), m_pos.Time(), id, layer, group);
      if(FindSetup(id) >= 0)
         continue;
      int dir = (m_pos.PositionType() == POSITION_TYPE_BUY) ? 1 : -1;
      int idx = AddSetup(id, dir, m_pos.StopLoss());
      LoadSetup(m_setups[idx]);
      if(m_setups[idx].sl0 <= 0.0)
         SMC_Log(StringFormat("Position #%I64u has no stop loss - R cannot be computed; only trailing/backup exits apply.",
                              m_pos.Ticket()));
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(!m_ord.SelectByIndex(i))
         continue;
      if(m_ord.Symbol() != m_symbol || m_ord.Magic() != (long)m_cfg.magic)
         continue;
      long id = 0;
      int layer = 0;
      ushort group = 0;
      ResolveIds(m_ord.Comment(), m_ord.TimeSetup(), id, layer, group);
      if(FindSetup(id) >= 0)
         continue;
      ENUM_ORDER_TYPE t = m_ord.OrderType();
      int dir = (t == ORDER_TYPE_BUY_LIMIT || t == ORDER_TYPE_BUY_STOP || t == ORDER_TYPE_BUY_STOP_LIMIT) ? 1 : -1;
      int idx = AddSetup(id, dir, m_ord.StopLoss());
      LoadSetup(m_setups[idx]);
     }
  }

//+------------------------------------------------------------------+
//| Snapshot positions of one setup, sorted by layer (1, 2, 3).       |
//+------------------------------------------------------------------+
int CTradeManager::CollectPositions(const long id, SPosSnap &snaps[])
  {
   ArrayResize(snaps, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_pos.SelectByIndex(i))
         continue;
      if(m_pos.Symbol() != m_symbol || m_pos.Magic() != (long)m_cfg.magic)
         continue;
      long pid = 0;
      int layer = 0;
      ushort group = 0;
      ResolveIds(m_pos.Comment(), m_pos.Time(), pid, layer, group);
      if(pid != id)
         continue;
      int n = ArraySize(snaps);
      ArrayResize(snaps, n + 1);
      snaps[n].ticket = m_pos.Ticket();
      snaps[n].layer  = layer;
      snaps[n].group  = group;
      snaps[n].volume = m_pos.Volume();
      snaps[n].price  = m_pos.PriceOpen();
     }
   //--- insertion sort by layer (at most a handful of entries)
   int n = ArraySize(snaps);
   for(int i = 1; i < n; i++)
     {
      SPosSnap key = snaps[i];
      int j = i - 1;
      while(j >= 0 && snaps[j].layer > key.layer)
        {
         snaps[j + 1] = snaps[j];
         j--;
        }
      snaps[j + 1] = key;
     }
   return(n);
  }

//+------------------------------------------------------------------+
//| Delete pending orders of a setup (onlyGroup = 0 -> all groups).   |
//+------------------------------------------------------------------+
int CTradeManager::DeleteSetupOrders(const long id, const ushort onlyGroup)
  {
   int deleted = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(!m_ord.SelectByIndex(i))
         continue;
      if(m_ord.Symbol() != m_symbol || m_ord.Magic() != (long)m_cfg.magic)
         continue;
      long oid = 0;
      int layer = 0;
      ushort group = 0;
      ResolveIds(m_ord.Comment(), m_ord.TimeSetup(), oid, layer, group);
      if(oid != id || (onlyGroup != 0 && group != onlyGroup))
         continue;
      if(DeleteOrder(m_ord.Ticket()))
         deleted++;
     }
   return(deleted);
  }

//+------------------------------------------------------------------+
//| Bar-based expiry (works even where broker expiry is unsupported). |
//+------------------------------------------------------------------+
void CTradeManager::ExpireOrders(const long id, const datetime now)
  {
   if(m_cfg.pendingExpiryBars <= 0)
      return;
   long life = (long)m_cfg.pendingExpiryBars * PeriodSeconds(m_cfg.tf);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(!m_ord.SelectByIndex(i))
         continue;
      if(m_ord.Symbol() != m_symbol || m_ord.Magic() != (long)m_cfg.magic)
         continue;
      long oid = 0;
      int layer = 0;
      ushort group = 0;
      ResolveIds(m_ord.Comment(), m_ord.TimeSetup(), oid, layer, group);
      if(oid != id)
         continue;
      if((long)now - (long)m_ord.TimeSetup() >= life)
        {
         SMC_LogV(StringFormat("Pending #%I64u expired after %d bars", m_ord.Ticket(), m_cfg.pendingExpiryBars));
         DeleteOrder(m_ord.Ticket());
        }
     }
  }

//+------------------------------------------------------------------+
//| Close 'volume' from the setup, lowest layer first. Never leaves a |
//| remainder below the broker minimum (closes the whole position).   |
//| Returns the volume actually closed.                               |
//+------------------------------------------------------------------+
double CTradeManager::CloseVolume(SPosSnap &snaps[], const double volume)
  {
   double vmin      = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double remaining = volume;
   double closed    = 0.0;
   for(int i = 0; i < ArraySize(snaps); i++)
     {
      if(remaining < vmin - 1e-9)
         break;
      double pv = snaps[i].volume;
      if(pv <= 0.0)
         continue;
      double c = FloorToStep(MathMin(remaining, pv));
      if(c < vmin - 1e-9)
         continue;
      if(pv - c < vmin - 1e-9)
         c = pv;
      if(ClosePosition(snaps[i].ticket, c, pv))
        {
         remaining -= c;
         closed    += c;
         snaps[i].volume = pv - c;
        }
     }
   return(closed);
  }

//--- Close every position of a given layer. Returns how many were closed.
int CTradeManager::CloseLayer(const SPosSnap &snaps[], const int layer)
  {
   int cnt = 0;
   for(int i = 0; i < ArraySize(snaps); i++)
      if(snaps[i].layer == layer && snaps[i].volume > 0.0)
         if(ClosePosition(snaps[i].ticket, snaps[i].volume, snaps[i].volume))
            cnt++;
   return(cnt);
  }

//+------------------------------------------------------------------+
//| Move SL only in the profitable direction, respecting stops and    |
//| freeze levels. minStep avoids spamming tiny modifications.        |
//+------------------------------------------------------------------+
void CTradeManager::TryImproveSL(const ulong ticket, const int dir, const double newSL, const double minStep)
  {
   if(!PositionSelectByTicket(ticket) || !m_si.RefreshRates())
      return;
   double curSL  = PositionGetDouble(POSITION_SL);
   double curTP  = PositionGetDouble(POSITION_TP);
   double target = SMC_NormalizePrice(m_symbol, newSL);
   double stops  = StopsLevelPrice();
   double freeze = FreezeLevelPrice();
   double step   = MathMax(minStep, m_si.Point() * 0.5);
   double bid    = m_si.Bid();
   double ask    = m_si.Ask();

   if(dir > 0)
     {
      if(curSL > 0.0 && target <= curSL + step)
         return;
      if(target >= bid - stops)
         return;
      if(curSL > 0.0 && bid - curSL <= freeze)
         return;
      if(curTP > 0.0 && curTP - bid <= freeze)
         return;
     }
   else
     {
      if(curSL > 0.0 && target >= curSL - step)
         return;
      if(target <= ask + stops)
         return;
      if(curSL > 0.0 && curSL - ask <= freeze)
         return;
      if(curTP > 0.0 && ask - curTP <= freeze)
         return;
     }
   ModifyPosition(ticket, target, curTP);
  }

//+------------------------------------------------------------------+
//| Set a position's broker take-profit (only if it really changes).  |
//+------------------------------------------------------------------+
void CTradeManager::SetTP(const ulong ticket, const int dir, const double tp)
  {
   if(!PositionSelectByTicket(ticket) || !m_si.RefreshRates())
      return;
   double curSL  = PositionGetDouble(POSITION_SL);
   double curTP  = PositionGetDouble(POSITION_TP);
   double target = SMC_NormalizePrice(m_symbol, tp);
   double stops  = StopsLevelPrice();
   double freeze = FreezeLevelPrice();
   if(MathAbs(curTP - target) < m_si.Point() * 1.5)
      return;
   if(dir > 0)
     {
      if(target <= m_si.Bid() + stops)
         return;
      if((curTP > 0.0 && curTP - m_si.Bid() <= freeze) || (curSL > 0.0 && m_si.Bid() - curSL <= freeze))
         return;
     }
   else
     {
      if(target >= m_si.Ask() - stops)
         return;
      if((curTP > 0.0 && m_si.Ask() - curTP <= freeze) || (curSL > 0.0 && curSL - m_si.Ask() <= freeze))
         return;
     }
   ModifyPosition(ticket, curSL, target);
  }

//+------------------------------------------------------------------+
//| First target (1R) reached.                                        |
//|  - unfilled layers are cancelled (no adding after taking profit)  |
//|  - PARTIALS: decide volume split vs whole-layer assignment and    |
//|    close the TP1 portion                                          |
//|  - entry and R are frozen for TP2/TP3/BE/trailing                 |
//+------------------------------------------------------------------+
void CTradeManager::OnFirstTarget(const int index, SPosSnap &snaps[])
  {
   SSetup s = m_setups[index];
   DeleteSetupOrders(s.id, 0);

   if(m_cfg.tpMode == TP_PARTIALS)
     {
      double vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double total = 0.0;
      for(int i = 0; i < ArraySize(snaps); i++)
         total += snaps[i].volume;
      double v1 = FloorToStep(total * m_cfg.tp1Percent / 100.0);
      double v2 = FloorToStep(total * m_cfg.tp2Percent / 100.0);
      double v3 = total - v1 - v2;

      if(v1 >= vmin - 1e-9 && v2 >= vmin - 1e-9 && v3 >= vmin - 1e-9)
        {
         s.split  = SPLIT_VOLUME;
         s.tp2Vol = v2;
         double done = CloseVolume(snaps, v1);
         SMC_Log(StringFormat("Setup %I64d TP1 (1R): closed %.2f of %.2f lots (volume split)", s.id, done, total));
        }
      else
        {
         //--- too small to split: lowest present layer -> 1R, next -> 2R, the rest -> 3R
         s.split = SPLIT_LAYER;
         int layers[];
         ArrayResize(layers, 0);
         for(int i = 0; i < ArraySize(snaps); i++)
           {
            bool seen = false;
            for(int k = 0; k < ArraySize(layers); k++)
               if(layers[k] == snaps[i].layer)
                  seen = true;
            if(!seen)
              {
               int n = ArraySize(layers);
               ArrayResize(layers, n + 1);
               layers[n] = snaps[i].layer;
              }
           }
         ArraySort(layers);
         int first = (ArraySize(layers) > 0) ? layers[0] : 0;
         s.tp2Layer = (ArraySize(layers) > 1) ? layers[1] : 0;
         int closedCnt = CloseLayer(snaps, first);
         SMC_Log(StringFormat("Setup %I64d TP1 (1R): volume too small to split - closed layer %d (%d position(s))",
                              s.id, first, closedCnt));
         //--- the 2R layer gets a broker-side TP at 2R
         if(s.tp2Layer > 0)
           {
            double tp2 = s.refEntry + s.dir * 2.0 * s.refR;
            for(int i = 0; i < ArraySize(snaps); i++)
               if(snaps[i].layer == s.tp2Layer)
                  SetTP(snaps[i].ticket, s.dir, tp2);
           }
        }
     }
   s.tp1Done = true;
   m_setups[index] = s;
   SaveSetup(s);
  }

//+------------------------------------------------------------------+
//| Per-tick management of one setup.                                 |
//+------------------------------------------------------------------+
void CTradeManager::ManageSetup(const int index, const SManageInput &in)
  {
   long id = m_setups[index].id;
   SPosSnap snaps[];
   int posCount = CollectPositions(id, snaps);

   //--- count pending orders of this setup and note which groups have filled
   int ordCount = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(!m_ord.SelectByIndex(i))
         continue;
      if(m_ord.Symbol() != m_symbol || m_ord.Magic() != (long)m_cfg.magic)
         continue;
      long oid = 0;
      int layer = 0;
      ushort group = 0;
      ResolveIds(m_ord.Comment(), m_ord.TimeSetup(), oid, layer, group);
      if(oid == id)
         ordCount++;
     }

   //--- nothing left: finish the setup (after a short grace period against
   //--- the brief moment a triggered pending is neither order nor position)
   if(posCount == 0 && ordCount == 0)
     {
      if(m_setups[index].emptySince == 0)
         m_setups[index].emptySince = in.now;
      else
         if((long)in.now - (long)m_setups[index].emptySince >= 2)
           {
            SMC_LogV(StringFormat("Setup %I64d finished.", id));
            DeleteSetupGV(id);
            RemoveSetup(index);
           }
      return;
     }
   m_setups[index].emptySince = 0;
   if(!in.marketOpen)
      return;

   ExpireOrders(id, in.now);

   //--- OCO for ENTRY_BOTH: once one group fills, cancel the other
   bool hasL = false, hasS = false;
   for(int i = 0; i < posCount; i++)
     {
      if(snaps[i].group == GROUP_LIMIT)
         hasL = true;
      if(snaps[i].group == GROUP_STOP)
         hasS = true;
     }
   if(hasL)
      DeleteSetupOrders(id, GROUP_STOP);
   if(hasS)
      DeleteSetupOrders(id, GROUP_LIMIT);

   if(posCount == 0 || !m_si.RefreshRates())
      return;

   SSetup s = m_setups[index];
   double point = m_si.Point();
   double vol = 0.0, sig = 0.0;
   for(int i = 0; i < posCount; i++)
     {
      vol += snaps[i].volume;
      sig += snaps[i].volume * snaps[i].price;
     }
   if(vol <= 0.0 || s.sl0 <= 0.0)
      return;
   if(!s.tp1Done)
     {
      s.refEntry = sig / vol;
      s.refR     = MathAbs(s.refEntry - s.sl0);
     }
   double R = s.refR;
   if(R < point)
      return;

   int    dir    = s.dir;
   double px     = (dir > 0) ? m_si.Bid() : m_si.Ask();   // price the position would close at
   double gainR  = (dir > 0) ? (px - s.refEntry) / R : (s.refEntry - px) / R;
   double finalR = (m_cfg.tpMode == TP_PARTIALS) ? 3.0 : (double)m_cfg.singleR;

   //--- keep the broker TP on the final target while layers are still filling
   if(!s.tp1Done && MathAbs(sig - s.lastSig) > 1e-9)
     {
      double tpFinal = s.refEntry + dir * finalR * R;
      for(int i = 0; i < posCount; i++)
         SetTP(snaps[i].ticket, dir, tpFinal);
      s.lastSig = sig;
     }
   m_setups[index] = s;

   //--- final target backup (broker TP normally closes it first)
   if(gainR >= finalR)
     {
      SMC_Log(StringFormat("Setup %I64d reached %.0fR - closing remaining positions", id, finalR));
      for(int i = 0; i < posCount; i++)
         ClosePosition(snaps[i].ticket, snaps[i].volume, snaps[i].volume);
      return;
     }

   //--- TP1 at 1R
   if(!s.tp1Done && gainR >= 1.0)
     {
      OnFirstTarget(index, snaps);
      return;
     }

   //--- TP2 at 2R (partials only)
   if(s.tp1Done && m_cfg.tpMode == TP_PARTIALS && !s.tp2Done && gainR >= 2.0)
     {
      if(s.split == SPLIT_VOLUME)
        {
         double done = CloseVolume(snaps, MathMin(s.tp2Vol, vol));
         SMC_Log(StringFormat("Setup %I64d TP2 (2R): closed %.2f lots", id, done));
        }
      else
         if(s.split == SPLIT_LAYER && s.tp2Layer > 0)
           {
            int c = CloseLayer(snaps, s.tp2Layer);
            SMC_Log(StringFormat("Setup %I64d TP2 (2R): closed layer %d (%d position(s))", id, s.tp2Layer, c));
           }
      s.tp2Done = true;
      m_setups[index] = s;
      SaveSetup(s);
      return;
     }

   //--- breakeven after TP1
   if(s.tp1Done && m_cfg.useBreakeven)
     {
      double be = s.refEntry + dir * m_cfg.beOffsetPoints * point;
      for(int i = 0; i < posCount; i++)
         TryImproveSL(snaps[i].ticket, dir, be, 0.0);
     }

   //--- trailing stop
   if(m_cfg.trailMode != TRAIL_NONE && gainR >= m_cfg.trailStartR)
     {
      double newSL = 0.0;
      switch(m_cfg.trailMode)
        {
         case TRAIL_FIXED_POINTS:
            newSL = px - dir * m_cfg.trailPoints * point;
            break;
         case TRAIL_ATR:
            if(in.atr > 0.0)
               newSL = px - dir * in.atr * m_cfg.trailATRMult;
            break;
         case TRAIL_SWING:
            if(dir > 0 && in.swingLowValid && in.swingLow < px)
               newSL = in.swingLow - m_cfg.trailSwingBufferPoints * point;
            if(dir < 0 && in.swingHighValid && in.swingHigh > px)
               newSL = in.swingHigh + m_cfg.trailSwingBufferPoints * point + (m_si.Ask() - m_si.Bid());
            break;
         default:
            break;
        }
      if(newSL > 0.0)
         for(int i = 0; i < posCount; i++)
            TryImproveSL(snaps[i].ticket, dir, newSL, m_cfg.trailStepPoints * point);
     }
  }

//+------------------------------------------------------------------+
//| Manage all setups. Runs every tick, 24/5.                         |
//+------------------------------------------------------------------+
void CTradeManager::Manage(const SManageInput &in)
  {
   SyncSetups();
   for(int i = ArraySize(m_setups) - 1; i >= 0; i--)
      ManageSetup(i, in);
  }

//+------------------------------------------------------------------+
int CTradeManager::CancelAllPendings(const string reason)
  {
   int deleted = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(!m_ord.SelectByIndex(i))
         continue;
      if(m_ord.Symbol() != m_symbol || m_ord.Magic() != (long)m_cfg.magic)
         continue;
      if(DeleteOrder(m_ord.Ticket()))
         deleted++;
     }
   if(deleted > 0)
      SMC_Log(StringFormat("Deleted %d pending order(s): %s", deleted, reason));
   return(deleted);
  }

int CTradeManager::CloseAllPositions(const string reason)
  {
   int closed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_pos.SelectByIndex(i))
         continue;
      if(m_pos.Symbol() != m_symbol || m_pos.Magic() != (long)m_cfg.magic)
         continue;
      if(ClosePosition(m_pos.Ticket(), m_pos.Volume(), m_pos.Volume()))
         closed++;
     }
   if(closed > 0)
      SMC_Log(StringFormat("Closed %d position(s): %s", closed, reason));
   return(closed);
  }

bool CTradeManager::HasActiveSetup(const int dir) const
  {
   for(int i = 0; i < ArraySize(m_setups); i++)
      if(m_setups[i].dir == dir)
         return(true);
   return(false);
  }

//--- Setups placed at or after 'from' (ids are placement minute numbers).
int CTradeManager::CountSetupsSince(const datetime from) const
  {
   int cnt = 0;
   for(int i = 0; i < ArraySize(m_placedIds); i++)
      if(m_placedIds[i] * 60 >= (long)from)
         cnt++;
   return(cnt);
  }

int CTradeManager::CountPositions()
  {
   int cnt = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(m_pos.SelectByIndex(i) && m_pos.Symbol() == m_symbol && m_pos.Magic() == (long)m_cfg.magic)
         cnt++;
   return(cnt);
  }

int CTradeManager::CountPendings()
  {
   int cnt = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
      if(m_ord.SelectByIndex(i) && m_ord.Symbol() == m_symbol && m_ord.Magic() == (long)m_cfg.magic)
         cnt++;
   return(cnt);
  }

double CTradeManager::FloatingPL()
  {
   double pl = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(m_pos.SelectByIndex(i) && m_pos.Symbol() == m_symbol && m_pos.Magic() == (long)m_cfg.magic)
         pl += m_pos.Profit() + m_pos.Swap();
   return(pl);
  }

#endif // SMCKZ_TRADEMANAGER_MQH
