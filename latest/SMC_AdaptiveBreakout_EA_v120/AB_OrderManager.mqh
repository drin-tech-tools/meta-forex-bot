//+------------------------------------------------------------------+
//|                                              AB_OrderManager.mqh |
//|  Low-level order layer: CTrade wrapper with filling-mode auto     |
//|  detection, broker expiry support, pending price validation       |
//|  (stops / freeze levels), retries and full retcode logging, and   |
//|  the "SMCAB|S0007|L3" comment encoding.                           |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_OrderManager.mqh          |
//+------------------------------------------------------------------+
#ifndef SMCAB_ORDERMANAGER_MQH
#define SMCAB_ORDERMANAGER_MQH

#include <Trade/Trade.mqh>
#include <Trade/SymbolInfo.mqh>
#include "AB_Utils.mqh"
#include "AB_RiskManager.mqh"

struct SABOrderConfig
  {
   ulong             magic;
   int               deviationPoints;   // max slippage for closes (points)
   int               maxRetries;        // retries on requote / price changed / off quotes / timeout
   int               retryDelayMs;
  };

//+------------------------------------------------------------------+
//| CABOrderManager                                                   |
//+------------------------------------------------------------------+
class CABOrderManager
  {
private:
   SABOrderConfig    m_cfg;
   string            m_symbol;
   CTrade            m_trade;
   CSymbolInfo       m_si;
   CABRiskManager   *m_risk;
   bool              m_brokerExpiry;     // broker accepts ORDER_TIME_SPECIFIED
   ENUM_ORDER_TYPE_FILLING m_filling;
   uint              m_lastRetcode;

   bool              IsSuccess(const uint rc) const;
   bool              IsRetryable(const uint rc) const;
   bool              NextFilling();
   void              LogResult(const string action, const bool ok);
   int               PriceDigits() const { return((int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)); }

public:
                     CABOrderManager();
   bool              Init(const string symbol, const SABOrderConfig &cfg, CABRiskManager *risk);

   //--- comments
   string            MakeComment(const long id, const int dir, const int layer) const;
   bool              ParseComment(const string comment, long &id, int &dir, int &layer) const;
   bool              IdsFromOrderTicket(const ulong orderTicket, long &id, int &dir, int &layer) const;

   //--- market info
   bool              Quote(double &bid, double &ask);
   double            PointSize() const { return(SymbolInfoDouble(m_symbol, SYMBOL_POINT)); }
   double            StopsDist() const;
   double            FreezeDist() const;
   bool              IsHedging() const;
   bool              BrokerExpiry() const { return(m_brokerExpiry); }
   string            FillingText() const;
   uint              LastRetcode() const { return(m_lastRetcode); }

   //--- trade operations
   bool              ValidatePending(const ENUM_ORDER_TYPE type, const double price, const double sl,
                                     const double tp, string &why);
   ulong             SendPending(const ENUM_ORDER_TYPE type, const double vol, const double price, const double sl,
                                 const double tp, const datetime expiry, const string comment);
   ulong             SendMarket(const int dir, const double vol, const double sl, const double tp, const string comment);
   bool              ClosePartial(const ulong ticket, const double volume);
   bool              ModifyPending(const ulong ticket, const double price, const double sl, const double tp, string &why);
   bool              DeleteOrder(const ulong ticket);
   bool              ModifyPosition(const ulong ticket, const double sl, const double tp);
   bool              ClosePosition(const ulong ticket);
   bool              ImproveSL(const ulong ticket, const int dir, const double newSL, const double minStep);
   bool              SetSLTP(const ulong ticket, const int dir, const double sl, const double tp);
   bool              SetTP(const ulong ticket, const int dir, const double tp);
  };

//+------------------------------------------------------------------+
CABOrderManager::CABOrderManager()
  {
   m_symbol       = _Symbol;
   m_risk         = NULL;
   m_brokerExpiry = false;
   m_filling      = ORDER_FILLING_FOK;
   m_lastRetcode  = 0;
  }

//+------------------------------------------------------------------+
//| Configure CTrade: magic, slippage, filling mode, expiry support.  |
//+------------------------------------------------------------------+
bool CABOrderManager::Init(const string symbol, const SABOrderConfig &cfg, CABRiskManager *risk)
  {
   m_symbol = symbol;
   m_cfg    = cfg;
   m_risk   = risk;
   if(!m_si.Name(symbol))
      return(false);

   //--- filling mode from SYMBOL_FILLING_MODE: FOK if allowed, else IOC, else RETURN
   long fillFlags = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      m_filling = ORDER_FILLING_FOK;
   else
      if((fillFlags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
         m_filling = ORDER_FILLING_IOC;
      else
         m_filling = ORDER_FILLING_RETURN;

   //--- broker-side expiry only when ORDER_TIME_SPECIFIED is allowed; otherwise the EA expires orders itself
   long expFlags  = SymbolInfoInteger(symbol, SYMBOL_EXPIRATION_MODE);
   m_brokerExpiry = ((expFlags & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED);

   m_trade.SetExpertMagicNumber(cfg.magic);
   m_trade.SetDeviationInPoints((ulong)MathMax(0, cfg.deviationPoints));
   m_trade.SetTypeFilling(m_filling);
   m_trade.SetMarginMode();
   m_trade.SetAsyncMode(false);
   m_trade.LogLevel(LOG_LEVEL_NO);       // every result is logged by LogResult
   return(true);
  }

string CABOrderManager::FillingText() const
  {
   if(m_filling == ORDER_FILLING_FOK)
      return("FOK");
   if(m_filling == ORDER_FILLING_IOC)
      return("IOC");
   return("RETURN");
  }

bool CABOrderManager::IsHedging() const
  {
   return((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
  }

//+------------------------------------------------------------------+
//| Comment "SMCAB|S0012|B|L3": signal id, side and layer.            |
//+------------------------------------------------------------------+
string CABOrderManager::MakeComment(const long id, const int dir, const int layer) const
  {
   return(SMCAB_COMMENT_TAG + "|S" + IntegerToString(id, 4, '0') + "|" + (dir > 0 ? "B" : "S") +
          "|L" + IntegerToString(layer));
  }

bool CABOrderManager::ParseComment(const string comment, long &id, int &dir, int &layer) const
  {
   id    = 0;
   dir   = 0;
   layer = 0;
   string parts[];
   if(StringSplit(comment, '|', parts) < 4)
      return(false);
   if(parts[0] != SMCAB_COMMENT_TAG || StringLen(parts[1]) < 2 || StringLen(parts[3]) < 2)
      return(false);
   if(StringGetCharacter(parts[1], 0) != 'S' || StringGetCharacter(parts[3], 0) != 'L')
      return(false);
   if(parts[2] == "B")
      dir = 1;
   else
      if(parts[2] == "S")
         dir = -1;
      else
         return(false);
   id    = StringToInteger(StringSubstr(parts[1], 1));
   layer = (int)StringToInteger(StringSubstr(parts[3], 1));
   return(id > 0 && layer >= 1 && layer <= AB_LAYERS);
  }

//+------------------------------------------------------------------+
//| Signal id / layer from an order ticket (live order or history).   |
//| A position's identifier is the ticket of the order that opened it,|
//| so this also maps positions whose comment the broker changed.     |
//+------------------------------------------------------------------+
bool CABOrderManager::IdsFromOrderTicket(const ulong orderTicket, long &id, int &dir, int &layer) const
  {
   id    = 0;
   dir   = 0;
   layer = 0;
   if(orderTicket == 0)
      return(false);
   if(OrderSelect(orderTicket))
     {
      if((ulong)OrderGetInteger(ORDER_MAGIC) != m_cfg.magic || OrderGetString(ORDER_SYMBOL) != m_symbol)
         return(false);
      return(ParseComment(OrderGetString(ORDER_COMMENT), id, dir, layer));
     }
   if(HistoryOrderSelect(orderTicket))
     {
      if((ulong)HistoryOrderGetInteger(orderTicket, ORDER_MAGIC) != m_cfg.magic ||
         HistoryOrderGetString(orderTicket, ORDER_SYMBOL) != m_symbol)
         return(false);
      return(ParseComment(HistoryOrderGetString(orderTicket, ORDER_COMMENT), id, dir, layer));
     }
   return(false);
  }

bool CABOrderManager::Quote(double &bid, double &ask)
  {
   if(!m_si.RefreshRates())
      return(false);
   bid = m_si.Bid();
   ask = m_si.Ask();
   return(bid > 0.0 && ask > 0.0);
  }

//--- Minimum stop distance (stops level + one point of safety).
double CABOrderManager::StopsDist() const
  {
   long lvl = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
   return((double)(lvl + 1) * PointSize());
  }

double CABOrderManager::FreezeDist() const
  {
   long lvl = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return((double)lvl * PointSize());
  }

//+------------------------------------------------------------------+
//| Retcode classification.                                           |
//+------------------------------------------------------------------+
bool CABOrderManager::IsSuccess(const uint rc) const
  {
   return(rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL ||
          rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_NO_CHANGES);
  }

bool CABOrderManager::IsRetryable(const uint rc) const
  {
   return(rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED ||
          rc == TRADE_RETCODE_PRICE_OFF || rc == TRADE_RETCODE_TIMEOUT ||
          rc == TRADE_RETCODE_CONNECTION || rc == TRADE_RETCODE_TOO_MANY_REQUESTS ||
          rc == TRADE_RETCODE_LOCKED);
  }

//+------------------------------------------------------------------+
//| A broker can reject the chosen filling type: try the next one.    |
//+------------------------------------------------------------------+
bool CABOrderManager::NextFilling()
  {
   if(m_filling == ORDER_FILLING_FOK)
      m_filling = ORDER_FILLING_IOC;
   else
      if(m_filling == ORDER_FILLING_IOC)
         m_filling = ORDER_FILLING_RETURN;
      else
         return(false);
   m_trade.SetTypeFilling(m_filling);
   AB_Log("Filling mode rejected by the broker - switching to " + FillingText());
   return(true);
  }

//--- Every trade request result goes to the Experts log.
void CABOrderManager::LogResult(const string action, const bool ok)
  {
   m_lastRetcode = m_trade.ResultRetcode();
   if(m_lastRetcode == TRADE_RETCODE_MARKET_CLOSED && m_risk != NULL)
      m_risk.NoteMarketClosed(TimeCurrent());
   AB_Log(StringFormat("%s %s: retcode=%u (%s) order=%I64u deal=%I64u price=%s",
                       action, ok ? "OK" : "FAILED", m_trade.ResultRetcode(),
                       m_trade.ResultRetcodeDescription(), m_trade.ResultOrder(), m_trade.ResultDeal(),
                       DoubleToString(m_trade.ResultPrice(), PriceDigits())));
  }

//+------------------------------------------------------------------+
//| Pending price / SL / TP validation against the live quote.        |
//| BUY STOP must be above Ask + max(stops, freeze), SELL STOP below  |
//| Bid - max(stops, freeze); SL/TP at least the stops level away.    |
//+------------------------------------------------------------------+
bool CABOrderManager::ValidatePending(const ENUM_ORDER_TYPE type, const double price, const double sl,
                                      const double tp, string &why)
  {
   why = "";
   double bid = 0.0, ask = 0.0;
   if(!Quote(bid, ask))
     {
      why = "no quote";
      return(false);
     }
   double stops = StopsDist();
   double dist  = MathMax(stops, FreezeDist());
   bool   isBuy = (type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP);

   if(type == ORDER_TYPE_BUY_STOP && price < ask + dist)
      why = "buy stop must be above Ask + stops/freeze level";
   if(type == ORDER_TYPE_SELL_STOP && price > bid - dist)
      why = "sell stop must be below Bid - stops/freeze level";
   if(type == ORDER_TYPE_BUY_LIMIT && price > ask - dist)
      why = "buy limit must be below Ask - stops/freeze level";
   if(type == ORDER_TYPE_SELL_LIMIT && price < bid + dist)
      why = "sell limit must be above Bid + stops/freeze level";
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
//| Pending order with retries. Returns the order ticket (0 = failed).|
//+------------------------------------------------------------------+
ulong CABOrderManager::SendPending(const ENUM_ORDER_TYPE type, const double vol, const double price, const double sl,
                                   const double tp, const datetime expiry, const string comment)
  {
   int    dir = (type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP) ? 1 : -1;
   string why = "";
   ENUM_ORDER_TYPE_TIME typeTime = ORDER_TIME_GTC;
   datetime expTime = 0;
   if(expiry > 0 && m_brokerExpiry)
     {
      typeTime = ORDER_TIME_SPECIFIED;
      expTime  = expiry;
     }
   m_lastRetcode = 0;
   if(m_risk != NULL && !m_risk.IsMarketOpen(TimeCurrent()))
     {
      m_lastRetcode = TRADE_RETCODE_MARKET_CLOSED;
      return(0);
     }
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      if(!ValidatePending(type, price, sl, tp, why))
        {
         AB_Log(StringFormat("%s %.2f @ %s skipped: %s", EnumToString(type), vol, DoubleToString(price, PriceDigits()), why));
         return(0);
        }
      if(m_risk != NULL && !m_risk.CheckMargin(dir, vol, price, why))
        {
         AB_Log("Pending order skipped: " + why);
         m_lastRetcode = TRADE_RETCODE_NO_MONEY;
         return(0);
        }
      bool ok = false;
      switch(type)
        {
         case ORDER_TYPE_BUY_STOP:
            ok = m_trade.BuyStop(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         case ORDER_TYPE_SELL_STOP:
            ok = m_trade.SellStop(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         case ORDER_TYPE_BUY_LIMIT:
            ok = m_trade.BuyLimit(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         case ORDER_TYPE_SELL_LIMIT:
            ok = m_trade.SellLimit(vol, price, m_symbol, sl, tp, typeTime, expTime, comment);
            break;
         default:
            return(0);
        }
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("%s %.2f @ %s SL=%s TP=%s [%s] try %d", EnumToString(type), vol,
                             DoubleToString(price, PriceDigits()), DoubleToString(sl, PriceDigits()),
                             DoubleToString(tp, PriceDigits()), comment, attempt + 1), ok);
      if(ok)
         return(m_trade.ResultOrder());
      //--- some brokers reject a specified expiry despite advertising it: fall back to GTC (EA-managed expiry)
      if(rc == TRADE_RETCODE_INVALID_EXPIRATION && typeTime != ORDER_TIME_GTC)
        {
         typeTime       = ORDER_TIME_GTC;
         expTime        = 0;
         m_brokerExpiry = false;
         continue;
        }
      if(rc == TRADE_RETCODE_INVALID_FILL && NextFilling())
         continue;
      if(!IsRetryable(rc))
         return(0);
      Sleep(m_cfg.retryDelayMs);
     }
   return(0);
  }

//+------------------------------------------------------------------+
//| Move a pending order (price/SL/TP) and keep its expiry settings.  |
//+------------------------------------------------------------------+
bool CABOrderManager::ModifyPending(const ulong ticket, const double price, const double sl, const double tp, string &why)
  {
   why = "";
   if(!OrderSelect(ticket))
     {
      why = "order not found";
      return(false);
     }
   ENUM_ORDER_TYPE      type     = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   ENUM_ORDER_TYPE_TIME typeTime = (ENUM_ORDER_TYPE_TIME)OrderGetInteger(ORDER_TYPE_TIME);
   datetime             expTime  = (datetime)OrderGetInteger(ORDER_TIME_EXPIRATION);
   double               curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   double               curSL    = OrderGetDouble(ORDER_SL);
   double               curTP    = OrderGetDouble(ORDER_TP);
   double               pt       = PointSize();
   if(MathAbs(curPrice - price) < pt * 0.5 && MathAbs(curSL - sl) < pt * 0.5 && MathAbs(curTP - tp) < pt * 0.5)
      return(true);                                        // nothing to change

   //--- an order inside the freeze distance of the market cannot be modified
   double bid = 0.0, ask = 0.0;
   if(!Quote(bid, ask))
     {
      why = "no quote";
      return(false);
     }
   double freeze = FreezeDist();
   bool   isBuy  = (type == ORDER_TYPE_BUY_STOP || type == ORDER_TYPE_BUY_LIMIT);
   double gap    = isBuy ? MathAbs(curPrice - ask) : MathAbs(bid - curPrice);
   if(freeze > 0.0 && gap <= freeze)
     {
      why = "order is inside the freeze level";
      return(false);
     }
   if(!ValidatePending(type, price, sl, tp, why))
      return(false);

   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = m_trade.OrderModify(ticket, price, sl, tp, typeTime, expTime, 0.0);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("MODIFY order #%I64u -> %s SL=%s TP=%s", ticket, DoubleToString(price, PriceDigits()),
                             DoubleToString(sl, PriceDigits()), DoubleToString(tp, PriceDigits())), ok);
      if(ok)
         return(true);
      if(!IsRetryable(rc))
        {
         why = m_trade.ResultRetcodeDescription();
         return(false);
        }
      Sleep(m_cfg.retryDelayMs);
     }
   why = "retries exhausted";
   return(false);
  }

//+------------------------------------------------------------------+
//| Market buy or sell. Price 0 lets the broker fill at the market.   |
//| Returns the position ticket, or 0. An SL/TP inside the stops      |
//| level is omitted here and applied by the caller after the fill.   |
//+------------------------------------------------------------------+
ulong CABOrderManager::SendMarket(const int dir, const double vol, const double sl, const double tp, const string comment)
  {
   m_lastRetcode = 0;
   if(vol <= 0.0 || (dir != 1 && dir != -1))
      return(0);
   if(m_risk != NULL && !m_risk.IsMarketOpen(TimeCurrent()))
     {
      m_lastRetcode = TRADE_RETCODE_MARKET_CLOSED;
      return(0);
     }
   double bid = 0.0, ask = 0.0;
   if(!Quote(bid, ask))
      return(0);
   double price = (dir > 0) ? ask : bid;
   string why = "";
   if(m_risk != NULL && !m_risk.CheckMargin(dir, vol, price, why))
     {
      AB_Log("Market order skipped: " + why);
      m_lastRetcode = TRADE_RETCODE_NO_MONEY;
      return(0);
     }
   double stops = StopsDist();
   double useSL = sl;
   double useTP = tp;
   if(dir > 0)
     {
      if(useSL <= 0.0 || useSL > bid - stops)
         useSL = 0.0;
      if(useTP <= 0.0 || useTP < ask + stops)
         useTP = 0.0;
     }
   else
     {
      if(useSL <= 0.0 || useSL < ask + stops)
         useSL = 0.0;
      if(useTP <= 0.0 || useTP > bid - stops)
         useTP = 0.0;
     }
   if(useSL > 0.0)
      useSL = AB_NormalizePrice(m_symbol, useSL);
   if(useTP > 0.0)
      useTP = AB_NormalizePrice(m_symbol, useTP);

   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = (dir > 0) ? m_trade.Buy(vol, m_symbol, 0.0, useSL, useTP, comment)
                          : m_trade.Sell(vol, m_symbol, 0.0, useSL, useTP, comment);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("MARKET %s %.2f SL=%s TP=%s [%s] try %d", (dir > 0 ? "BUY" : "SELL"), vol,
                             DoubleToString(useSL, PriceDigits()), DoubleToString(useTP, PriceDigits()),
                             comment, attempt + 1), ok);
      if(ok)
        {
         ulong deal = m_trade.ResultDeal();
         if(deal > 0 && HistoryDealSelect(deal))
           {
            ulong pos = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
            if(pos > 0)
               return(pos);
           }
         return(m_trade.ResultOrder());
        }
      if(rc == TRADE_RETCODE_INVALID_FILL && NextFilling())
         continue;
      if(!IsRetryable(rc))
         return(0);
      Sleep(m_cfg.retryDelayMs);
     }
   return(0);
  }

bool CABOrderManager::ClosePartial(const ulong ticket, const double volume)
  {
   if(!PositionSelectByTicket(ticket))
      return(true);
   double have = PositionGetDouble(POSITION_VOLUME);
   if(volume >= have - 1e-8)
      return(ClosePosition(ticket));
   SABVolRules vol;
   vol.vmin = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   vol.vmax = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
   vol.vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
   double v = AB_FloorVolume(volume, vol);
   if(v <= 0.0 || v >= have)
      return(ClosePosition(ticket));
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = m_trade.PositionClosePartial(ticket, v, (ulong)MathMax(0, m_cfg.deviationPoints));
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("PARTIAL close #%I64u %.2f", ticket, v), ok);
      if(ok)
         return(true);
      if(rc == TRADE_RETCODE_INVALID_FILL && NextFilling())
         continue;
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

bool CABOrderManager::DeleteOrder(const ulong ticket)
  {
   if(!OrderSelect(ticket))
      return(true);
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

bool CABOrderManager::ModifyPosition(const ulong ticket, const double sl, const double tp)
  {
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = m_trade.PositionModify(ticket, sl, tp);
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("MODIFY position #%I64u SL=%s TP=%s", ticket, DoubleToString(sl, PriceDigits()),
                             DoubleToString(tp, PriceDigits())), ok);
      if(ok)
         return(true);
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

bool CABOrderManager::ClosePosition(const ulong ticket)
  {
   if(!PositionSelectByTicket(ticket))
      return(true);
   for(int attempt = 0; attempt <= m_cfg.maxRetries; attempt++)
     {
      bool ok = m_trade.PositionClose(ticket, (ulong)MathMax(0, m_cfg.deviationPoints));
      uint rc = m_trade.ResultRetcode();
      ok = ok && IsSuccess(rc);
      LogResult(StringFormat("CLOSE position #%I64u", ticket), ok);
      if(ok)
         return(true);
      if(rc == TRADE_RETCODE_INVALID_FILL && NextFilling())
         continue;
      if(!IsRetryable(rc))
         return(false);
      Sleep(m_cfg.retryDelayMs);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Move a position's SL only in the profitable direction, respecting |
//| the stops and freeze levels. minStep avoids tiny modifications.   |
//| Returns true when the SL was actually changed.                    |
//+------------------------------------------------------------------+
bool CABOrderManager::ImproveSL(const ulong ticket, const int dir, const double newSL, const double minStep)
  {
   if(!PositionSelectByTicket(ticket))
      return(false);
   double bid = 0.0, ask = 0.0;
   if(!Quote(bid, ask))
      return(false);
   double curSL  = PositionGetDouble(POSITION_SL);
   double curTP  = PositionGetDouble(POSITION_TP);
   double target = AB_NormalizePrice(m_symbol, newSL);
   double stops  = StopsDist();
   double freeze = FreezeDist();
   double step   = MathMax(minStep, PointSize() * 0.5);

   if(dir > 0)
     {
      if(curSL > 0.0 && target < curSL + step)
         return(false);                 // not better (or not better by enough)
      if(target >= bid - stops)
         return(false);                 // too close to the market
      if(curSL > 0.0 && bid - curSL <= freeze)
         return(false);                 // current SL is frozen
      if(curTP > 0.0 && curTP - bid <= freeze)
         return(false);                 // current TP is frozen
     }
   else
     {
      if(curSL > 0.0 && target > curSL - step)
         return(false);
      if(target <= ask + stops)
         return(false);
      if(curSL > 0.0 && curSL - ask <= freeze)
         return(false);
      if(curTP > 0.0 && ask - curTP <= freeze)
         return(false);
     }
   return(ModifyPosition(ticket, target, curTP));
  }

//+------------------------------------------------------------------+
//| Replace SL and TP even when the stop moves further away. Used by  |
//| the RSI basket when a new layer changes the shared stop. Stops    |
//| and freeze levels still apply. Break-even and the trail use       |
//| ImproveSL, which only tightens.                                   |
//+------------------------------------------------------------------+
bool CABOrderManager::SetSLTP(const ulong ticket, const int dir, const double sl, const double tp)
  {
   if(!PositionSelectByTicket(ticket))
      return(false);
   double bid = 0.0, ask = 0.0;
   if(!Quote(bid, ask))
      return(false);
   double curSL = PositionGetDouble(POSITION_SL);
   double curTP = PositionGetDouble(POSITION_TP);
   double targetSL = AB_NormalizePrice(m_symbol, sl);
   // tp < 0 keeps the current target. 0 removes it. A positive price replaces it.
   double targetTP = curTP;
   if(tp == 0.0)
      targetTP = 0.0;
   else
      if(tp > 0.0)
         targetTP = AB_NormalizePrice(m_symbol, tp);
   double stops = StopsDist();
   double freeze = FreezeDist();
   double pt = PointSize();
   if(dir > 0)
     {
      if(targetSL >= bid - stops)
         return(false);
      if(targetTP > 0.0 && targetTP <= bid + stops)
         return(false);
      if((curSL > 0.0 && bid - curSL <= freeze) || (curTP > 0.0 && curTP - bid <= freeze))
         return(false);
     }
   else
     {
      if(targetSL <= ask + stops)
         return(false);
      if(targetTP > 0.0 && targetTP >= ask - stops)
         return(false);
      if((curSL > 0.0 && curSL - ask <= freeze) || (curTP > 0.0 && ask - curTP <= freeze))
         return(false);
     }
   if(MathAbs(curSL - targetSL) < pt * 0.5 && MathAbs(curTP - targetTP) < pt * 0.5)
      return(true);
   return(ModifyPosition(ticket, targetSL, targetTP));
  }

//+------------------------------------------------------------------+
//| Set a position's take-profit (only when it really changes).       |
//+------------------------------------------------------------------+
bool CABOrderManager::SetTP(const ulong ticket, const int dir, const double tp)
  {
   if(!PositionSelectByTicket(ticket))
      return(false);
   double bid = 0.0, ask = 0.0;
   if(!Quote(bid, ask))
      return(false);
   double curSL  = PositionGetDouble(POSITION_SL);
   double curTP  = PositionGetDouble(POSITION_TP);
   double target = AB_NormalizePrice(m_symbol, tp);
   double stops  = StopsDist();
   double freeze = FreezeDist();
   if(MathAbs(curTP - target) < PointSize() * 0.5)
      return(true);
   if(dir > 0)
     {
      if(target <= bid + stops)
         return(false);
      if((curTP > 0.0 && curTP - bid <= freeze) || (curSL > 0.0 && bid - curSL <= freeze))
         return(false);
     }
   else
     {
      if(target >= ask - stops)
         return(false);
      if((curTP > 0.0 && ask - curTP <= freeze) || (curSL > 0.0 && curSL - ask <= freeze))
         return(false);
     }
   return(ModifyPosition(ticket, curSL, target));
  }

#endif // SMCAB_ORDERMANAGER_MQH
