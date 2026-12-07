//+------------------------------------------------------------------+
//|                                              SL_TradeManager.mqh |
//|  Signal / leg state machine for the layered stop orders:          |
//|    IDLE -> PENDING -> PARTIALLY_FILLED -> ACTIVE -> BE ->          |
//|    TRAILING -> CLOSED   (or EXPIRED / CANCELLED before any fill)  |
//|  A "signal" has an id (S0007) and one leg per side (BUY / SELL).  |
//|  With OCO both legs share the id; the first fill cancels the      |
//|  other leg. Handles fills (OnTradeTransaction), expiry, level     |
//|  re-pricing, break-even, trailing, restart recovery and the       |
//|  plan drawings.                                                   |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_TradeManager.mqh          |
//+------------------------------------------------------------------+
#ifndef SMCSL_TRADEMANAGER_MQH
#define SMCSL_TRADEMANAGER_MQH

#include <Trade/DealInfo.mqh>
#include "SL_Utils.mqh"
#include "SL_OrderManager.mqh"
#include "SL_RiskManager.mqh"
#include "SL_Signal.mqh"

struct SSLTradeConfig
  {
   ulong             magic;
   ENUM_TIMEFRAMES   tf;
   bool              useOCO;
   int               maxOpenPositions;
   int               pendingExpiryBars;     // 0 = no bar-based expiry
   bool              useBE;
   double            beTriggerR;
   int               beOffsetPoints;
   ENUM_SL_BE_REF    beRef;
   ENUM_SL_TRAIL     trailMode;
   double            trailStartR;
   int               trailFixedPoints;
   double            trailATRMult;
   int               trailSwingBufferPoints;
   int               trailStepPoints;
   bool              trailOncePerBar;
   bool              drawPlan;
   color             clrBuy;
   color             clrSell;
   color             clrSL;
   color             clrTP;
  };

//--- One side of a signal. No strings / dynamic arrays: copies with '='.
struct SSLLeg
  {
   long              id;
   int               dir;
   ENUM_SL_LEG_STATE state;
   datetime          created;
   datetime          expiry;               // 0 = none
   double            level;
   double            l1Entry;              // R reference: Layer 1 entry
   double            sl0;                  // initial shared stop
   double            curSL;                // current shared stop (after BE / trailing)
   double            R;                    // |l1Entry - sl0|
   double            entry[SL_LAYERS];
   double            lots[SL_LAYERS];
   double            tp[SL_LAYERS];
   bool              placed[SL_LAYERS];
   bool              filled[SL_LAYERS];
   bool              counted;              // counted toward MaxSignalsPerDay
   bool              beDone;
   bool              trailOn;
   datetime          lastTrailBar;
   datetime          emptySince;           // grace timer before declaring the leg finished
   datetime          fillTime;
   void              Reset()
     {
      id = 0;
      dir = 0;
      state = LEG_IDLE;
      created = 0;
      expiry = 0;
      level = 0.0;
      l1Entry = 0.0;
      sl0 = 0.0;
      curSL = 0.0;
      R = 0.0;
      counted = false;
      beDone = false;
      trailOn = false;
      lastTrailBar = 0;
      emptySince = 0;
      fillTime = 0;
      for(int i = 0; i < SL_LAYERS; i++)
        {
         entry[i]  = 0.0;
         lots[i]   = 0.0;
         tp[i]     = 0.0;
         placed[i] = false;
         filled[i] = false;
        }
     }
  };

//--- A live order or position of this EA (snapshot taken every tick).
struct SSLItem
  {
   ulong             ticket;
   long              id;
   int               dir;
   int               layer;                // 1..5
   double            price;                // order price / position open price
   double            sl;
   double            tp;
   double            volume;
   double            profit;               // positions: profit + swap
   datetime          expiration;           // orders only
  };

//+------------------------------------------------------------------+
//| CSLTradeManager                                                   |
//+------------------------------------------------------------------+
class CSLTradeManager
  {
private:
   SSLTradeConfig    m_cfg;
   string            m_symbol;
   string            m_gv;
   bool              m_persist;
   CSLOrderManager  *m_om;
   CSLRiskManager   *m_risk;
   CSLPlanner       *m_planner;
   CDealInfo         m_deal;

   SSLLeg            m_legs[];
   SSLItem           m_ord[];
   SSLItem           m_pos[];
   long              m_nextId;

   long              m_fillIds[];          // signals with a fill (for MaxSignalsPerDay)
   datetime          m_fillTimes[];

   ulong             m_mapTicket[];        // position ticket -> signal id / layer cache
   long              m_mapId[];
   int               m_mapLayer[];

   double            m_swingLow;           // latest confirmed swing (SWING trailing)
   double            m_swingHigh;

   //--- helpers
   string            LegKey(const SSLLeg &leg) const;
   string            LegObj(const SSLLeg &leg) const;
   void              SaveLeg(const SSLLeg &leg) const;
   bool              LoadLeg(SSLLeg &leg) const;
   void              DeleteLegVars(const SSLLeg &leg) const;
   void              SaveNextId() const;
   long              TakeNewId();
   bool              IsFinal(const ENUM_SL_LEG_STATE s) const;
   bool              AnyFilled(const SSLLeg &leg) const;
   int               FindLeg(const long id, const int dir) const;
   int               OrderTypeDir(const ENUM_ORDER_TYPE t) const;
   bool              PositionIds(const ulong ticket, const ulong identifier, const string comment, long &id, int &layer);
   void              Snapshot();
   void              AdoptOrphans();
   int               CountItems(const SSLItem &items[], const long id, const int dir) const;
   void              RegisterFill(const long id, const datetime t);
   void              OnFirstFill(const int idx);
   int               DeleteLegOrders(const int idx);
   void              Finalize(const int idx, const ENUM_SL_LEG_STATE st, const string reason);
   void              PurgeFinished();
   int               PlaceLayers(SSLLeg &leg, const SSLLegPlan &plan);
   bool              SizePlan(SSLLegPlan &plan, const double fraction, string &why, ENUM_SL_SKIP &cat);
   void              ManageFilled(const int idx, const double atr, const datetime barTime,
                                  const double bid, const double ask, const int nOrd);
   void              SyncPendingStops(const int idx);
   void              DrawLeg(const SSLLeg &leg) const;
   void              DeleteLegObjects(const SSLLeg &leg) const;
   double            MaxTPR(const SSLLeg &leg) const;

public:
                     CSLTradeManager();
                    ~CSLTradeManager() {}
   bool              Init(const string symbol, const SSLTradeConfig &cfg, CSLOrderManager *om,
                          CSLRiskManager *risk, CSLPlanner *planner);
   void              Recover();
   void              SetSwings(const double swingLow, const double swingHigh) { m_swingLow = swingLow; m_swingHigh = swingHigh; }

   //--- per tick / per event
   void              Manage(const double atr, const datetime barTime);
   void              OnDeal(const ulong dealTicket);

   //--- per bar
   bool              TryArm(const int dir, const SSLLevelSet &lv, const double lastClose, const double atr,
                            const double fraction, string &why, ENUM_SL_SKIP &cat);
   void              UpdatePendingLegs(const SSLLevelSet &lv, const double lastClose, const double atr, const double fraction);
   bool              SignalBudgetAllows(const int dir, const int maxPerDay, const datetime dayStart) const;

   //--- bulk actions
   int               CancelUnfilled(const int dir, const string reason);     // dir 0 = both sides
   int               DeleteAllPendings(const string reason);
   int               CloseAllPositions(const string reason);

   //--- queries (from the latest snapshot)
   bool              HasLiveLeg(const int dir) const;
   bool              HasUnfilledLeg(const int dir) const;
   int               LegCount() const { return(ArraySize(m_legs)); }
   string            LegLine(const int i) const;
   int               PendingLayers() const { return(ArraySize(m_ord)); }
   int               OpenLayers() const { return(ArraySize(m_pos)); }
   double            PendingLots() const;
   double            OpenLots() const;
   double            FloatingPL() const;
   int               SignalsFilledSince(const datetime from) const;
   int               AllowedLayers(const int excludeIdx) const;
  };

//+------------------------------------------------------------------+
CSLTradeManager::CSLTradeManager()
  {
   m_symbol    = _Symbol;
   m_gv        = "";
   m_persist   = false;
   m_om        = NULL;
   m_risk      = NULL;
   m_planner   = NULL;
   m_nextId    = 1;
   m_swingLow  = 0.0;
   m_swingHigh = 0.0;
  }

bool CSLTradeManager::Init(const string symbol, const SSLTradeConfig &cfg, CSLOrderManager *om,
                           CSLRiskManager *risk, CSLPlanner *planner)
  {
   m_symbol  = symbol;
   m_cfg     = cfg;
   m_om      = om;
   m_risk    = risk;
   m_planner = planner;
   m_persist = !SL_IsTester();
   m_gv      = SMCSL_PREFIX + IntegerToString((long)cfg.magic) + "_" + symbol + "_";
   ArrayResize(m_legs, 0);
   ArrayResize(m_ord, 0);
   ArrayResize(m_pos, 0);
   ArrayResize(m_fillIds, 0);
   ArrayResize(m_fillTimes, 0);
   ArrayResize(m_mapTicket, 0);
   ArrayResize(m_mapId, 0);
   ArrayResize(m_mapLayer, 0);
   m_nextId = 1;
   if(m_persist && GlobalVariableCheck(m_gv + "NEXTID"))
     {
      long saved = (long)GlobalVariableGet(m_gv + "NEXTID");
      m_nextId = (saved > 1) ? saved : 1;
     }
   return(om != NULL && risk != NULL && planner != NULL);
  }

//+------------------------------------------------------------------+
//| Persistence: one set of terminal global variables per leg, so a   |
//| restart keeps R, the initial SL and the BE / trailing state.      |
//+------------------------------------------------------------------+
string CSLTradeManager::LegKey(const SSLLeg &leg) const
  {
   return(m_gv + "S" + IntegerToString(leg.id, 4, '0') + (leg.dir > 0 ? "B" : "S") + "_");
  }

string CSLTradeManager::LegObj(const SSLLeg &leg) const
  {
   return(SMCSL_PREFIX + "LEG_S" + IntegerToString(leg.id, 4, '0') + (leg.dir > 0 ? "B" : "S") + "_");
  }

void CSLTradeManager::SaveLeg(const SSLLeg &leg) const
  {
   if(!m_persist)
      return;
   string k = LegKey(leg);
   GlobalVariableSet(k + "L1E", leg.l1Entry);
   GlobalVariableSet(k + "SL0", leg.sl0);
   GlobalVariableSet(k + "CSL", leg.curSL);
   GlobalVariableSet(k + "R", leg.R);
   GlobalVariableSet(k + "LVL", leg.level);
   GlobalVariableSet(k + "CRT", (double)leg.created);
   GlobalVariableSet(k + "EXP", (double)leg.expiry);
   GlobalVariableSet(k + "BE", leg.beDone ? 1.0 : 0.0);
   GlobalVariableSet(k + "TRL", leg.trailOn ? 1.0 : 0.0);
   GlobalVariableSet(k + "CNT", leg.counted ? 1.0 : 0.0);
  }

bool CSLTradeManager::LoadLeg(SSLLeg &leg) const
  {
   if(!m_persist)
      return(false);
   string k = LegKey(leg);
   if(!GlobalVariableCheck(k + "L1E") || !GlobalVariableCheck(k + "R"))
      return(false);
   leg.l1Entry = GlobalVariableGet(k + "L1E");
   leg.sl0     = GlobalVariableGet(k + "SL0");
   leg.curSL   = GlobalVariableGet(k + "CSL");
   leg.R       = GlobalVariableGet(k + "R");
   leg.level   = GlobalVariableGet(k + "LVL");
   leg.created = (datetime)(long)GlobalVariableGet(k + "CRT");
   leg.expiry  = (datetime)(long)GlobalVariableGet(k + "EXP");
   leg.beDone  = GlobalVariableGet(k + "BE") > 0.5;
   leg.trailOn = GlobalVariableGet(k + "TRL") > 0.5;
   leg.counted = GlobalVariableGet(k + "CNT") > 0.5;
   return(leg.R > 0.0);
  }

void CSLTradeManager::DeleteLegVars(const SSLLeg &leg) const
  {
   if(m_persist)
      GlobalVariablesDeleteAll(LegKey(leg));
  }

void CSLTradeManager::SaveNextId() const
  {
   if(m_persist)
      GlobalVariableSet(m_gv + "NEXTID", (double)m_nextId);
  }

long CSLTradeManager::TakeNewId()
  {
   long id = m_nextId;
   m_nextId++;
   SaveNextId();
   return(id);
  }

//+------------------------------------------------------------------+
//| Small helpers                                                     |
//+------------------------------------------------------------------+
bool CSLTradeManager::IsFinal(const ENUM_SL_LEG_STATE s) const
  {
   return(s == LEG_CLOSED || s == LEG_EXPIRED || s == LEG_CANCELLED);
  }

bool CSLTradeManager::AnyFilled(const SSLLeg &leg) const
  {
   for(int i = 0; i < SL_LAYERS; i++)
      if(leg.filled[i])
         return(true);
   return(false);
  }

int CSLTradeManager::FindLeg(const long id, const int dir) const
  {
   for(int i = 0; i < ArraySize(m_legs); i++)
      if(m_legs[i].id == id && m_legs[i].dir == dir && !IsFinal(m_legs[i].state))
         return(i);
   return(-1);
  }

int CSLTradeManager::OrderTypeDir(const ENUM_ORDER_TYPE t) const
  {
   if(t == ORDER_TYPE_BUY_STOP || t == ORDER_TYPE_BUY_LIMIT)
      return(1);
   if(t == ORDER_TYPE_SELL_STOP || t == ORDER_TYPE_SELL_LIMIT)
      return(-1);
   return(0);
  }

double CSLTradeManager::MaxTPR(const SSLLeg &leg) const
  {
   double m = 0.0;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(!leg.placed[i] && !leg.filled[i])
         continue;
      double r = SL_SafeDiv(MathAbs(leg.tp[i] - leg.l1Entry), leg.R, 0.0);
      if(r > m)
         m = r;
     }
   return(m);
  }

//+------------------------------------------------------------------+
//| Signal id / layer of a position: its comment first; if the broker |
//| replaced the comment, the opening order (= position identifier).  |
//+------------------------------------------------------------------+
bool CSLTradeManager::PositionIds(const ulong ticket, const ulong identifier, const string comment, long &id, int &layer)
  {
   if(m_om.ParseComment(comment, id, layer))
      return(true);
   for(int i = 0; i < ArraySize(m_mapTicket); i++)
      if(m_mapTicket[i] == ticket)
        {
         id    = m_mapId[i];
         layer = m_mapLayer[i];
         return(id > 0);
        }
   bool ok = m_om.IdsFromOrderTicket(identifier, id, layer);
   int n = ArraySize(m_mapTicket);
   if(n >= 200)
     {
      ArrayResize(m_mapTicket, 0);
      ArrayResize(m_mapId, 0);
      ArrayResize(m_mapLayer, 0);
      n = 0;
     }
   ArrayResize(m_mapTicket, n + 1);
   ArrayResize(m_mapId, n + 1);
   ArrayResize(m_mapLayer, n + 1);
   m_mapTicket[n] = ticket;
   m_mapId[n]     = ok ? id : 0;
   m_mapLayer[n]  = ok ? layer : 0;
   return(ok);
  }

//+------------------------------------------------------------------+
//| Snapshot of this EA's orders and positions (magic AND symbol).    |
//+------------------------------------------------------------------+
void CSLTradeManager::Snapshot()
  {
   ArrayResize(m_ord, 0);
   ArrayResize(m_pos, 0);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != m_cfg.magic || OrderGetString(ORDER_SYMBOL) != m_symbol)
         continue;
      int dir = OrderTypeDir((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE));
      long id = 0;
      int  layer = 0;
      if(dir == 0 || !m_om.ParseComment(OrderGetString(ORDER_COMMENT), id, layer))
         continue;
      SSLItem it;
      it.ticket     = t;
      it.id         = id;
      it.dir        = dir;
      it.layer      = layer;
      it.price      = OrderGetDouble(ORDER_PRICE_OPEN);
      it.sl         = OrderGetDouble(ORDER_SL);
      it.tp         = OrderGetDouble(ORDER_TP);
      it.volume     = OrderGetDouble(ORDER_VOLUME_CURRENT);
      it.profit     = 0.0;
      it.expiration = (datetime)OrderGetInteger(ORDER_TIME_EXPIRATION);
      int n = ArraySize(m_ord);
      ArrayResize(m_ord, n + 1);
      m_ord[n] = it;
     }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic || PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      int    dir     = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      ulong  ident   = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      string comment = PositionGetString(POSITION_COMMENT);
      SSLItem it;
      it.ticket     = t;
      it.dir        = dir;
      it.price      = PositionGetDouble(POSITION_PRICE_OPEN);
      it.sl         = PositionGetDouble(POSITION_SL);
      it.tp         = PositionGetDouble(POSITION_TP);
      it.volume     = PositionGetDouble(POSITION_VOLUME);
      it.profit     = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      it.expiration = 0;
      long id = 0;
      int  layer = 0;
      if(!PositionIds(t, ident, comment, id, layer))
        {
         //--- our magic but no readable id (rare): still counted for limits, never managed
         id    = 0;
         layer = 0;
        }
      it.id    = id;
      it.layer = layer;
      int n = ArraySize(m_pos);
      ArrayResize(m_pos, n + 1);
      m_pos[n] = it;
     }
  }

int CSLTradeManager::CountItems(const SSLItem &items[], const long id, const int dir) const
  {
   int c = 0;
   for(int i = 0; i < ArraySize(items); i++)
      if(items[i].id == id && items[i].dir == dir)
         c++;
   return(c);
  }

//+------------------------------------------------------------------+
//| Rebuild legs for orders / positions not known yet (EA restart,    |
//| chart change, terminal crash).                                    |
//+------------------------------------------------------------------+
void CSLTradeManager::AdoptOrphans()
  {
   for(int pass = 0; pass < 2; pass++)
     {
      int n = (pass == 0) ? ArraySize(m_pos) : ArraySize(m_ord);
      for(int i = 0; i < n; i++)
        {
         SSLItem it;
         if(pass == 0)
            it = m_pos[i];
         else
            it = m_ord[i];
         if(it.id <= 0 || it.layer < 1 || it.layer > SL_LAYERS || FindLeg(it.id, it.dir) >= 0)
            continue;
         SSLLeg leg;
         leg.Reset();
         leg.id  = it.id;
         leg.dir = it.dir;
         //--- collect every item of this leg
         double lowestLayerPrice = 0.0;
         int    lowestLayer      = SL_LAYERS + 1;
         double bestSL           = 0.0;
         datetime orderExp       = 0;
         for(int p = 0; p < 2; p++)
           {
            int m = (p == 0) ? ArraySize(m_pos) : ArraySize(m_ord);
            for(int j = 0; j < m; j++)
              {
               SSLItem x;
               if(p == 0)
                  x = m_pos[j];
               else
                  x = m_ord[j];
               if(x.id != it.id || x.dir != it.dir || x.layer < 1 || x.layer > SL_LAYERS)
                  continue;
               int L = x.layer - 1;
               leg.entry[L] = x.price;
               leg.lots[L]  = x.volume;
               leg.tp[L]    = x.tp;
               if(p == 0)
                  leg.filled[L] = true;
               leg.placed[L] = true;
               if(x.layer < lowestLayer)
                 {
                  lowestLayer      = x.layer;
                  lowestLayerPrice = x.price;
                 }
               if(x.sl > 0.0 && (bestSL == 0.0 || (x.sl - bestSL) * it.dir > 0.0))
                  bestSL = x.sl;
               if(p == 1 && x.expiration > 0)
                  orderExp = x.expiration;
              }
           }
         if(!LoadLeg(leg))
           {
            //--- no saved state: approximate from the orders themselves
            leg.l1Entry = lowestLayerPrice;
            leg.sl0     = bestSL;
            leg.curSL   = bestSL;
            leg.R       = MathAbs(leg.l1Entry - leg.sl0);
            leg.level   = leg.l1Entry;
            leg.created = TimeCurrent();
            leg.expiry  = orderExp;
            if(leg.expiry == 0 && m_cfg.pendingExpiryBars > 0)
               leg.expiry = leg.created + m_cfg.pendingExpiryBars * PeriodSeconds(m_cfg.tf);
            leg.beDone  = (leg.sl0 > 0.0 && (leg.sl0 - leg.l1Entry) * leg.dir >= 0.0);
            leg.counted = AnyFilled(leg);
            SL_Log(StringFormat("Recovered S%s %s without saved state: R approximated from the orders (%s)",
                                IntegerToString(leg.id, 4, '0'), SL_DirText(leg.dir),
                                DoubleToString(leg.R, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
           }
         else
           {
            if(bestSL > 0.0 && (leg.curSL == 0.0 || (bestSL - leg.curSL) * leg.dir > 0.0))
               leg.curSL = bestSL;
            SL_Log(StringFormat("Recovered S%s %s from saved state", IntegerToString(leg.id, 4, '0'), SL_DirText(leg.dir)));
           }
         if(leg.R <= 0.0)
            leg.R = MathMax(MathAbs(leg.l1Entry - leg.sl0), SymbolInfoDouble(m_symbol, SYMBOL_POINT));
         leg.state = AnyFilled(leg) ? LEG_ACTIVE : LEG_PENDING;
         if(leg.counted || AnyFilled(leg))
           {
            leg.counted = true;
            RegisterFill(leg.id, TimeCurrent());
           }
         if(leg.id >= m_nextId)
           {
            m_nextId = leg.id + 1;
            SaveNextId();
           }
         int k = ArraySize(m_legs);
         ArrayResize(m_legs, k + 1);
         m_legs[k] = leg;
         SaveLeg(leg);
         DrawLeg(leg);
        }
     }
  }

//+------------------------------------------------------------------+
//| Restart recovery: legs from live orders / positions, today's      |
//| filled signals from the deal history, stale variables removed.    |
//+------------------------------------------------------------------+
void CSLTradeManager::Recover()
  {
   datetime now      = TimeCurrent();
   datetime dayStart = SL_DayStart(now);
   if(HistorySelect(dayStart, now + 3600))
     {
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != m_cfg.magic || HistoryDealGetString(d, DEAL_SYMBOL) != m_symbol)
            continue;
         if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN)
            continue;
         long id = 0;
         int  layer = 0;
         if(!m_om.IdsFromOrderTicket((ulong)HistoryDealGetInteger(d, DEAL_ORDER), id, layer) &&
            !m_om.ParseComment(HistoryDealGetString(d, DEAL_COMMENT), id, layer))
            continue;
         RegisterFill(id, (datetime)HistoryDealGetInteger(d, DEAL_TIME));
         if(id >= m_nextId)
            m_nextId = id + 1;
        }
     }
   Snapshot();
   AdoptOrphans();
   SaveNextId();

   //--- drop saved leg variables whose orders / positions no longer exist
   if(m_persist)
     {
      for(int i = GlobalVariablesTotal() - 1; i >= 0; i--)
        {
         string name = GlobalVariableName(i);
         if(StringFind(name, m_gv + "S") != 0 || StringFind(name, "_L1E") < 0)
            continue;
         bool used = false;
         for(int j = 0; j < ArraySize(m_legs) && !used; j++)
            if(StringFind(name, LegKey(m_legs[j])) == 0)
               used = true;
         if(!used)
            GlobalVariablesDeleteAll(StringSubstr(name, 0, StringLen(name) - 3));
        }
     }
   SL_Log(StringFormat("Recovery: %d live leg(s), %d pending layer(s), %d open layer(s), %d signal(s) filled today, next id S%s",
                       ArraySize(m_legs), ArraySize(m_ord), ArraySize(m_pos), SignalsFilledSince(dayStart),
                       IntegerToString(m_nextId, 4, '0')));
  }

//+------------------------------------------------------------------+
//| Filled-signal bookkeeping (each signal id counted once).          |
//+------------------------------------------------------------------+
void CSLTradeManager::RegisterFill(const long id, const datetime t)
  {
   for(int i = 0; i < ArraySize(m_fillIds); i++)
      if(m_fillIds[i] == id)
         return;
   //--- keep the list short: forget fills older than two days
   datetime cutoff = t - 2 * 86400;
   int w = 0;
   for(int i = 0; i < ArraySize(m_fillIds); i++)
      if(m_fillTimes[i] >= cutoff)
        {
         m_fillIds[w]   = m_fillIds[i];
         m_fillTimes[w] = m_fillTimes[i];
         w++;
        }
   ArrayResize(m_fillIds, w + 1);
   ArrayResize(m_fillTimes, w + 1);
   m_fillIds[w]   = id;
   m_fillTimes[w] = t;
  }

int CSLTradeManager::SignalsFilledSince(const datetime from) const
  {
   int c = 0;
   for(int i = 0; i < ArraySize(m_fillTimes); i++)
      if(m_fillTimes[i] >= from)
         c++;
   return(c);
  }

//+------------------------------------------------------------------+
//| A new signal may start if filled-today plus armed-but-unfilled    |
//| signals stay below MaxSignalsPerDay. A leg joining an armed OCO   |
//| signal shares its id and does not count again.                    |
//+------------------------------------------------------------------+
bool CSLTradeManager::SignalBudgetAllows(const int dir, const int maxPerDay, const datetime dayStart) const
  {
   if(maxPerDay <= 0)
      return(true);
   int  filled = SignalsFilledSince(dayStart);
   int  armed  = 0;
   bool canJoin = false;
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(IsFinal(m_legs[i].state) || AnyFilled(m_legs[i]))
         continue;
      if(m_cfg.useOCO && m_legs[i].dir == -dir)
         canJoin = true;
      bool seen = false;
      for(int j = 0; j < i; j++)
         if(m_legs[j].id == m_legs[i].id && !IsFinal(m_legs[j].state) && !AnyFilled(m_legs[j]))
            seen = true;
      if(!seen)
         armed++;
     }
   if(canJoin)
      return(filled < maxPerDay);
   return(filled + armed < maxPerDay);
  }

//+------------------------------------------------------------------+
//| Free position slots: MaxOpenPositions - open layers (and, without |
//| OCO, minus layers already pending on the other side).             |
//+------------------------------------------------------------------+
int CSLTradeManager::AllowedLayers(const int excludeIdx) const
  {
   if(m_cfg.maxOpenPositions <= 0)
      return(SL_LAYERS);
   int used = ArraySize(m_pos);
   if(!m_cfg.useOCO)
     {
      for(int i = 0; i < ArraySize(m_ord); i++)
        {
         if(excludeIdx >= 0 && excludeIdx < ArraySize(m_legs) &&
            m_ord[i].id == m_legs[excludeIdx].id && m_ord[i].dir == m_legs[excludeIdx].dir)
            continue;
         used++;
        }
     }
   else
     {
      //--- with OCO the other side is cancelled on fill, but pendings of partially filled legs still count
      for(int i = 0; i < ArraySize(m_ord); i++)
        {
         int li = FindLeg(m_ord[i].id, m_ord[i].dir);
         if(li >= 0 && li != excludeIdx && AnyFilled(m_legs[li]))
            used++;
        }
     }
   return(MathMax(0, MathMin(SL_LAYERS, m_cfg.maxOpenPositions - used)));
  }

//+------------------------------------------------------------------+
//| Leg lifecycle                                                     |
//+------------------------------------------------------------------+
int CSLTradeManager::DeleteLegOrders(const int idx)
  {
   if(idx < 0 || idx >= ArraySize(m_legs))
      return(0);
   long id  = m_legs[idx].id;
   int  dir = m_legs[idx].dir;
   int  deleted = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != m_cfg.magic || OrderGetString(ORDER_SYMBOL) != m_symbol)
         continue;
      long oid = 0;
      int  layer = 0;
      if(OrderTypeDir((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE)) != dir ||
         !m_om.ParseComment(OrderGetString(ORDER_COMMENT), oid, layer) || oid != id)
         continue;
      if(m_om.DeleteOrder(t))
        {
         deleted++;
         if(layer >= 1 && layer <= SL_LAYERS)
            m_legs[idx].placed[layer - 1] = false;
        }
     }
   return(deleted);
  }

void CSLTradeManager::Finalize(const int idx, const ENUM_SL_LEG_STATE st, const string reason)
  {
   if(idx < 0 || idx >= ArraySize(m_legs) || IsFinal(m_legs[idx].state))
      return;
   m_legs[idx].state = st;
   SL_Log(StringFormat("S%s %s -> %s: %s", IntegerToString(m_legs[idx].id, 4, '0'), SL_DirText(m_legs[idx].dir),
                       SL_LegStateText(st), reason));
   DeleteLegVars(m_legs[idx]);
   DeleteLegObjects(m_legs[idx]);
  }

void CSLTradeManager::PurgeFinished()
  {
   int w = 0;
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(IsFinal(m_legs[i].state))
         continue;
      if(w != i)
         m_legs[w] = m_legs[i];
      w++;
     }
   ArrayResize(m_legs, w);
  }

//+------------------------------------------------------------------+
//| First fill of a leg: count the signal, OCO-cancel the other side. |
//+------------------------------------------------------------------+
void CSLTradeManager::OnFirstFill(const int idx)
  {
   if(m_legs[idx].counted)
      return;
   m_legs[idx].counted  = true;
   m_legs[idx].fillTime = TimeCurrent();
   RegisterFill(m_legs[idx].id, TimeCurrent());
   SaveLeg(m_legs[idx]);
   SL_Log(StringFormat("S%s %s filled - signal counted", IntegerToString(m_legs[idx].id, 4, '0'), SL_DirText(m_legs[idx].dir)));
   if(!m_cfg.useOCO)
      return;
   for(int j = 0; j < ArraySize(m_legs); j++)
     {
      if(j == idx || IsFinal(m_legs[j].state) || m_legs[j].id != m_legs[idx].id || m_legs[j].dir != -m_legs[idx].dir)
         continue;
      if(AnyFilled(m_legs[j]))
         continue;                         // both sides filled on one gap: keep and manage both
      DeleteLegOrders(j);
      Finalize(j, LEG_CANCELLED, "OCO - the opposite side triggered");
     }
  }

//+------------------------------------------------------------------+
//| Size the plan with the risk manager (fixed or risk-scaled ladder).|
//+------------------------------------------------------------------+
bool CSLTradeManager::SizePlan(SSLLegPlan &plan, const double fraction, string &why, ENUM_SL_SKIP &cat)
  {
   double entries[SL_LAYERS];
   bool   usable[SL_LAYERS];
   double lots[SL_LAYERS];
   for(int i = 0; i < SL_LAYERS; i++)
     {
      entries[i] = plan.entry[i];
      usable[i]  = plan.usable[i];
      lots[i]    = 0.0;
     }
   double riskMoney = 0.0, margin = 0.0;
   if(!m_risk.SizeLadder(plan.dir, entries, usable, plan.sl, fraction, lots, riskMoney, margin, why, cat))
      return(false);
   for(int i = 0; i < SL_LAYERS; i++)
      plan.lots[i] = lots[i];
   plan.riskMoney = riskMoney;
   plan.margin    = margin;
   return(true);
  }

int CSLTradeManager::PlaceLayers(SSLLeg &leg, const SSLLegPlan &plan)
  {
   ENUM_ORDER_TYPE type = (leg.dir > 0) ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   int placed = 0;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      leg.entry[i]  = plan.entry[i];
      leg.tp[i]     = plan.tp[i];
      leg.lots[i]   = plan.usable[i] ? plan.lots[i] : 0.0;
      leg.placed[i] = false;
      if(!plan.usable[i] || plan.lots[i] <= 0.0)
         continue;
      ulong t = m_om.SendPending(type, plan.lots[i], plan.entry[i], plan.sl, plan.tp[i], leg.expiry,
                                 m_om.MakeComment(leg.id, i + 1));
      if(t > 0)
        {
         leg.placed[i] = true;
         placed++;
        }
     }
   return(placed);
  }

//+------------------------------------------------------------------+
//| Arm a new leg (once per bar, after all global checks passed).     |
//+------------------------------------------------------------------+
bool CSLTradeManager::TryArm(const int dir, const SSLLevelSet &lv, const double lastClose, const double atr,
                             const double fraction, string &why, ENUM_SL_SKIP &cat)
  {
   why = "";
   cat = SKIP_LIMITS;
   if(HasLiveLeg(dir))
     {
      why = "a " + SL_DirText(dir) + " signal is already live";
      return(false);
     }
   SSLLegPlan plan;
   if(!m_planner.Build(dir, lv, lastClose, atr, AllowedLayers(-1), plan, why, cat))
      return(false);
   if(!SizePlan(plan, fraction, why, cat))
      return(false);

   //--- with OCO, join the armed (unfilled) opposite leg so one fill cancels the other
   long id = 0;
   bool newId = true;
   if(m_cfg.useOCO)
      for(int i = 0; i < ArraySize(m_legs) && id == 0; i++)
         if(!IsFinal(m_legs[i].state) && m_legs[i].dir == -dir && !AnyFilled(m_legs[i]))
           {
            id    = m_legs[i].id;
            newId = false;
           }
   if(id == 0)
      id = TakeNewId();

   SSLLeg leg;
   leg.Reset();
   leg.id      = id;
   leg.dir     = dir;
   leg.state   = LEG_PENDING;
   leg.created = TimeCurrent();
   leg.expiry  = 0;
   if(m_cfg.pendingExpiryBars > 0)
      leg.expiry = leg.created + m_cfg.pendingExpiryBars * PeriodSeconds(m_cfg.tf);
   leg.level   = plan.level;
   leg.l1Entry = plan.l1Entry;
   leg.sl0     = plan.sl;
   leg.curSL   = plan.sl;
   leg.R       = plan.R;
   int placed = PlaceLayers(leg, plan);
   if(placed == 0)
     {
      if(newId && m_nextId == id + 1)
        {
         m_nextId = id;
         SaveNextId();
        }
      why = StringFormat("broker rejected every layer (last retcode %u)", m_om.LastRetcode());
      cat = SKIP_BROKER;
      return(false);
     }
   int k = ArraySize(m_legs);
   ArrayResize(m_legs, k + 1);
   m_legs[k] = leg;
   SaveLeg(leg);
   DrawLeg(leg);
   Snapshot();

   int    digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
   double totalLots = 0.0;
   for(int i = 0; i < SL_LAYERS; i++)
      if(leg.placed[i])
         totalLots += leg.lots[i];
   SL_Log(StringFormat("ARMED S%s %s STOP x%d: level %s, L1 %s, SL %s, R %s, lots %.2f, risk %.2f %s, margin %.2f",
                       IntegerToString(id, 4, '0'), SL_DirText(dir), placed, DoubleToString(plan.level, digits),
                       DoubleToString(plan.l1Entry, digits), DoubleToString(plan.sl, digits),
                       DoubleToString(plan.R, digits), totalLots, plan.riskMoney,
                       AccountInfoString(ACCOUNT_CURRENCY), plan.margin));
   return(true);
  }

//+------------------------------------------------------------------+
//| Re-price unfilled legs when the level changed: modify in place    |
//| when the lots are unchanged, otherwise delete and re-place under  |
//| the same signal id. Never creates duplicates.                     |
//+------------------------------------------------------------------+
void CSLTradeManager::UpdatePendingLegs(const SSLLevelSet &lv, const double lastClose, const double atr, const double fraction)
  {
   double pt      = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   double minMove = MathMax(pt * 0.5, SL_REPRICE_MIN_ATR * atr);
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(IsFinal(m_legs[i].state) || AnyFilled(m_legs[i]))
         continue;
      double newLevel = (m_legs[i].dir > 0) ? lv.buyLevel : lv.sellLevel;
      bool   newValid = (m_legs[i].dir > 0) ? lv.buyValid : lv.sellValid;
      if(!newValid || MathAbs(newLevel - m_legs[i].level) < minMove)
         continue;                                  // no new level: keep the orders until they expire
      SSLLegPlan   plan;
      string       why = "";
      ENUM_SL_SKIP cat = SKIP_LEVEL;
      if(!m_planner.Build(m_legs[i].dir, lv, lastClose, atr, AllowedLayers(i), plan, why, cat))
         continue;                                  // keep the existing orders until they expire
      if(MathAbs(plan.level - m_legs[i].level) < pt * 0.5)
         continue;                                  // level unchanged (ATR drift alone never moves orders)
      if(!SizePlan(plan, fraction, why, cat))
         continue;

      //--- same layer set and lots -> modify each order in place
      bool sameShape = true;
      for(int L = 0; L < SL_LAYERS; L++)
        {
         bool want = plan.usable[L] && plan.lots[L] > 0.0;
         if(want != m_legs[i].placed[L] || (want && MathAbs(plan.lots[L] - m_legs[i].lots[L]) > 1e-8))
            sameShape = false;
        }
      bool modified = false;
      if(sameShape)
        {
         modified = true;
         for(int o = 0; o < ArraySize(m_ord); o++)
           {
            if(m_ord[o].id != m_legs[i].id || m_ord[o].dir != m_legs[i].dir)
               continue;
            int    L    = m_ord[o].layer - 1;
            string mwhy = "";
            if(L < 0 || L >= SL_LAYERS || !m_om.ModifyPending(m_ord[o].ticket, plan.entry[L], plan.sl, plan.tp[L], mwhy))
              {
               SL_LogV("Modify failed (" + mwhy + ") - re-placing the leg instead");
               modified = false;
               break;
              }
           }
        }
      if(!modified)
        {
         DeleteLegOrders(i);
         //--- abort if anything filled in the meantime (the fill is handled by Manage / OnDeal)
         bool filledNow = false;
         for(int p = PositionsTotal() - 1; p >= 0 && !filledNow; p--)
           {
            ulong t = PositionGetTicket(p);
            if(t == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic || PositionGetString(POSITION_SYMBOL) != m_symbol)
               continue;
            long pid = 0;
            int  pl  = 0;
            int  pdir = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
            if(PositionIds(t, (ulong)PositionGetInteger(POSITION_IDENTIFIER), PositionGetString(POSITION_COMMENT), pid, pl) &&
               pid == m_legs[i].id && pdir == m_legs[i].dir)
               filledNow = true;
           }
         if(filledNow)
            continue;
         if(PlaceLayers(m_legs[i], plan) == 0)
           {
            Finalize(i, LEG_CANCELLED, "re-pricing failed - broker rejected the new layers");
            continue;
           }
        }
      else
        {
         for(int L = 0; L < SL_LAYERS; L++)
           {
            m_legs[i].entry[L] = plan.entry[L];
            m_legs[i].tp[L]    = plan.tp[L];
           }
        }
      m_legs[i].level   = plan.level;
      m_legs[i].l1Entry = plan.l1Entry;
      m_legs[i].sl0     = plan.sl;
      m_legs[i].curSL   = plan.sl;
      m_legs[i].R       = plan.R;
      SaveLeg(m_legs[i]);
      DrawLeg(m_legs[i]);
      SL_Log(StringFormat("S%s %s re-priced to the new level %s (%s)", IntegerToString(m_legs[i].id, 4, '0'),
                          SL_DirText(m_legs[i].dir), DoubleToString(plan.level, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                          modified ? "modified" : "re-placed"));
     }
   PurgeFinished();
   Snapshot();
  }

//+------------------------------------------------------------------+
//| Per-tick management of every live leg.                            |
//+------------------------------------------------------------------+
void CSLTradeManager::Manage(const double atr, const datetime barTime)
  {
   Snapshot();
   AdoptOrphans();
   double bid = 0.0, ask = 0.0;
   if(!m_om.Quote(bid, ask))
      return;
   datetime now = TimeCurrent();

   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(IsFinal(m_legs[i].state))
         continue;
      //--- fills missed by OnTradeTransaction (restart, burst of events)
      int nPos = 0;
      for(int p = 0; p < ArraySize(m_pos); p++)
         if(m_pos[p].id == m_legs[i].id && m_pos[p].dir == m_legs[i].dir)
           {
            nPos++;
            if(m_pos[p].layer >= 1 && m_pos[p].layer <= SL_LAYERS)
               m_legs[i].filled[m_pos[p].layer - 1] = true;
           }
      int nOrd = CountItems(m_ord, m_legs[i].id, m_legs[i].dir);
      if(nPos > 0 && !m_legs[i].counted)
         OnFirstFill(i);
      bool anyFill = AnyFilled(m_legs[i]);

      if(!anyFill)
        {
         if(nOrd == 0)
           {
            if(m_legs[i].emptySince == 0)
               m_legs[i].emptySince = now;
            else
               if((long)now - (long)m_legs[i].emptySince >= 3)
                  Finalize(i, LEG_EXPIRED, "pending orders are gone (broker expiry or removed manually)");
            continue;
           }
         m_legs[i].emptySince = 0;
         if(m_legs[i].expiry > 0 && now >= m_legs[i].expiry)
           {
            DeleteLegOrders(i);
            Finalize(i, LEG_EXPIRED, StringFormat("not triggered within %d bars", m_cfg.pendingExpiryBars));
            continue;
           }
         m_legs[i].state = LEG_PENDING;
         continue;
        }

      //--- filled leg: unfilled layers expire like the rest of the signal
      if(nOrd > 0 && m_legs[i].expiry > 0 && now >= m_legs[i].expiry)
        {
         DeleteLegOrders(i);
         nOrd = 0;
         SL_Log(StringFormat("S%s %s: unfilled layers expired", IntegerToString(m_legs[i].id, 4, '0'), SL_DirText(m_legs[i].dir)));
        }
      if(nPos == 0)
        {
         if(nOrd == 0)
           {
            if(m_legs[i].emptySince == 0)
               m_legs[i].emptySince = now;
            else
               if((long)now - (long)m_legs[i].emptySince >= 2)
                  Finalize(i, LEG_CLOSED, "all layers closed");
           }
         else
            m_legs[i].state = LEG_PARTIAL;          // earlier layers took profit, later layers still pending
         continue;
        }
      m_legs[i].emptySince = 0;
      ManageFilled(i, atr, barTime, bid, ask, nOrd);
     }
   PurgeFinished();
  }

//+------------------------------------------------------------------+
//| BE, trailing, TP / SL sync and state for a leg with positions.    |
//+------------------------------------------------------------------+
void CSLTradeManager::ManageFilled(const int idx, const double atr, const datetime barTime,
                                   const double bid, const double ask, const int nOrd)
  {
   int    dir    = m_legs[idx].dir;
   double pt     = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   double px     = (dir > 0) ? bid : ask;               // price that closes the position
   double R      = m_legs[idx].R;
   double moved  = (px - m_legs[idx].l1Entry) * dir;    // progress from Layer 1 entry
   double stops  = m_om.StopsDist();
   bool   slMove = false;

   //--- 3R (TP3) reached: unfilled layers would only chase an exhausted move
   double maxR = MaxTPR(m_legs[idx]);
   if(nOrd > 0 && maxR > 0.0 && moved >= maxR * R)
     {
      DeleteLegOrders(idx);
      SL_Log(StringFormat("S%s %s reached %.0fR - unfilled layers deleted", IntegerToString(m_legs[idx].id, 4, '0'), SL_DirText(dir), maxR));
     }

   //--- break-even
   if(m_cfg.useBE && R > 0.0)
     {
      if(m_cfg.beRef == BER_EACH)
        {
         for(int p = 0; p < ArraySize(m_pos); p++)
           {
            if(m_pos[p].id != m_legs[idx].id || m_pos[p].dir != dir)
               continue;
            if((px - m_pos[p].price) * dir < m_cfg.beTriggerR * R)
               continue;
            double target = SL_NormalizePrice(m_symbol, m_pos[p].price + dir * m_cfg.beOffsetPoints * pt);
            if(m_pos[p].sl == 0.0 || (target - m_pos[p].sl) * dir > pt * 0.5)
               if(m_om.ImproveSL(m_pos[p].ticket, dir, target, 0.0))
                 {
                  m_pos[p].sl = target;
                  m_legs[idx].beDone = true;
                  SaveLeg(m_legs[idx]);
                  SL_Log(StringFormat("S%s %s break-even (each): #%I64u SL -> %s", IntegerToString(m_legs[idx].id, 4, '0'),
                                      SL_DirText(dir), m_pos[p].ticket,
                                      DoubleToString(target, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
                 }
           }
        }
      else
         if(!m_legs[idx].beDone)
           {
            double ref = m_legs[idx].l1Entry;
            if(m_cfg.beRef == BER_AVERAGE)
              {
               double vol = 0.0, sum = 0.0;
               for(int p = 0; p < ArraySize(m_pos); p++)
                  if(m_pos[p].id == m_legs[idx].id && m_pos[p].dir == dir)
                    {
                     vol += m_pos[p].volume;
                     sum += m_pos[p].volume * m_pos[p].price;
                    }
               ref = SL_SafeDiv(sum, vol, ref);
              }
            if((px - ref) * dir >= m_cfg.beTriggerR * R)
              {
               double beSL = SL_NormalizePrice(m_symbol, ref + dir * m_cfg.beOffsetPoints * pt);
               if(m_legs[idx].curSL == 0.0 || (beSL - m_legs[idx].curSL) * dir > 0.0)
                 {
                  m_legs[idx].curSL = beSL;
                  slMove = true;
                 }
               m_legs[idx].beDone = true;
               SaveLeg(m_legs[idx]);
               SL_Log(StringFormat("S%s %s break-even: SL -> %s", IntegerToString(m_legs[idx].id, 4, '0'), SL_DirText(dir),
                                   DoubleToString(m_legs[idx].curSL, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
              }
           }
     }

   //--- trailing stop (only in the profitable direction, throttled)
   if(m_cfg.trailMode != TRM_NONE && R > 0.0 && moved >= m_cfg.trailStartR * R)
     {
      double cand = 0.0;
      if(m_cfg.trailMode == TRM_FIXED_POINTS)
         cand = px - dir * m_cfg.trailFixedPoints * pt;
      else
         if(m_cfg.trailMode == TRM_ATR)
           {
            if(atr > 0.0)
               cand = px - dir * m_cfg.trailATRMult * atr;
           }
         else
            if(m_cfg.trailMode == TRM_SWING)
              {
               if(dir > 0 && m_swingLow > 0.0)
                  cand = m_swingLow - m_cfg.trailSwingBufferPoints * pt;
               if(dir < 0 && m_swingHigh > 0.0)
                  cand = m_swingHigh + m_cfg.trailSwingBufferPoints * pt + (ask - bid);
              }
      if(cand > 0.0)
        {
         cand = SL_NormalizePrice(m_symbol, cand);
         double step    = MathMax(m_cfg.trailStepPoints * pt, pt);
         bool   better  = (m_legs[idx].curSL == 0.0) || ((cand - m_legs[idx].curSL) * dir >= step);
         bool   barOk   = !m_cfg.trailOncePerBar || m_legs[idx].lastTrailBar != barTime;
         bool   roomOk  = (px - cand) * dir > stops;
         if(better && barOk && roomOk)
           {
            m_legs[idx].curSL        = cand;
            m_legs[idx].trailOn      = true;
            m_legs[idx].lastTrailBar = barTime;
            slMove = true;
            SaveLeg(m_legs[idx]);
            SL_LogV(StringFormat("S%s %s trailing: SL -> %s", IntegerToString(m_legs[idx].id, 4, '0'), SL_DirText(dir),
                                 DoubleToString(cand, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
           }
        }
     }

   //--- push the shared SL (and any missing TP) to every open layer
   for(int p = 0; p < ArraySize(m_pos); p++)
     {
      if(m_pos[p].id != m_legs[idx].id || m_pos[p].dir != dir)
         continue;
      if(m_legs[idx].curSL > 0.0 && (m_pos[p].sl == 0.0 || (m_legs[idx].curSL - m_pos[p].sl) * dir > pt * 0.5))
         m_om.ImproveSL(m_pos[p].ticket, dir, m_legs[idx].curSL, 0.0);
      int L = m_pos[p].layer - 1;
      if(m_pos[p].tp == 0.0 && L >= 0 && L < SL_LAYERS && m_legs[idx].tp[L] > 0.0)
         m_om.SetTP(m_pos[p].ticket, dir, m_legs[idx].tp[L]);
     }
   if(slMove)
      SyncPendingStops(idx);

   //--- state
   int ordersLeft = 0;
   for(int o = 0; o < ArraySize(m_ord); o++)
      if(m_ord[o].id == m_legs[idx].id && m_ord[o].dir == dir && OrderSelect(m_ord[o].ticket))
         ordersLeft++;
   if(m_legs[idx].trailOn)
      m_legs[idx].state = LEG_TRAILING;
   else
      if(m_legs[idx].beDone)
         m_legs[idx].state = LEG_BE;
      else
         m_legs[idx].state = (ordersLeft > 0) ? LEG_PARTIAL : LEG_ACTIVE;
  }

//+------------------------------------------------------------------+
//| After BE / trailing moved the shared stop: tighten the SL of the  |
//| still-pending layers, or delete layers whose entry is no longer   |
//| beyond the protected stop (they could only open into a loss).     |
//+------------------------------------------------------------------+
void CSLTradeManager::SyncPendingStops(const int idx)
  {
   int    dir   = m_legs[idx].dir;
   double sl    = m_legs[idx].curSL;
   double stops = m_om.StopsDist();
   double pt    = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   for(int o = 0; o < ArraySize(m_ord); o++)
     {
      if(m_ord[o].id != m_legs[idx].id || m_ord[o].dir != dir || !OrderSelect(m_ord[o].ticket))
         continue;
      int L = m_ord[o].layer - 1;
      if((m_ord[o].price - sl) * dir < stops)
        {
         if(m_om.DeleteOrder(m_ord[o].ticket))
           {
            if(L >= 0 && L < SL_LAYERS)
               m_legs[idx].placed[L] = false;
            SL_Log(StringFormat("S%s %s layer %d removed: the protected stop is already past its entry",
                                IntegerToString(m_legs[idx].id, 4, '0'), SL_DirText(dir), m_ord[o].layer));
           }
         continue;
        }
      if(m_ord[o].sl == 0.0 || (sl - m_ord[o].sl) * dir > pt * 0.5)
        {
         string why = "";
         if(!m_om.ModifyPending(m_ord[o].ticket, m_ord[o].price, sl, m_ord[o].tp, why))
            SL_LogV(StringFormat("Layer %d pending SL not tightened: %s", m_ord[o].layer, why));
        }
     }
  }

//+------------------------------------------------------------------+
//| Instant fill / close handling from OnTradeTransaction.            |
//+------------------------------------------------------------------+
void CSLTradeManager::OnDeal(const ulong dealTicket)
  {
   if(dealTicket == 0 || !HistoryDealSelect(dealTicket))
      return;
   m_deal.Ticket(dealTicket);
   if(m_deal.Symbol() != m_symbol)
      return;
   ENUM_DEAL_TYPE type = m_deal.DealType();
   if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL)
      return;
   ENUM_DEAL_ENTRY entry = m_deal.Entry();
   long id = 0;
   int  layer = 0;

   if(entry == DEAL_ENTRY_IN)
     {
      if((ulong)m_deal.Magic() != m_cfg.magic)
         return;
      if(!m_om.IdsFromOrderTicket((ulong)m_deal.Order(), id, layer) && !m_om.ParseComment(m_deal.Comment(), id, layer))
         return;
      int dir = (type == DEAL_TYPE_BUY) ? 1 : -1;
      int idx = FindLeg(id, dir);
      if(idx < 0)
         return;                                    // adopted by the next Manage() pass
      m_legs[idx].filled[layer - 1] = true;
      SL_Log(StringFormat("FILL S%s %s layer %d: %.2f lots @ %s", IntegerToString(id, 4, '0'), SL_DirText(dir), layer,
                          m_deal.Volume(), DoubleToString(m_deal.Price(), (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
      OnFirstFill(idx);
      //--- make sure the new position carries the leg's TP and the current shared SL
      ulong posTicket = (ulong)m_deal.PositionId();
      if(PositionSelectByTicket(posTicket))
        {
         double pt = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
         double sl = PositionGetDouble(POSITION_SL);
         double tp = PositionGetDouble(POSITION_TP);
         if(tp == 0.0 && m_legs[idx].tp[layer - 1] > 0.0)
            m_om.SetTP(posTicket, dir, m_legs[idx].tp[layer - 1]);
         if(m_legs[idx].curSL > 0.0 && (sl == 0.0 || (m_legs[idx].curSL - sl) * dir > pt * 0.5))
            m_om.ImproveSL(posTicket, dir, m_legs[idx].curSL, 0.0);
        }
      PurgeFinished();
      return;
     }

   if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
     {
      //--- the exit deal's direction is opposite to the position
      if(!m_om.IdsFromOrderTicket((ulong)m_deal.PositionId(), id, layer))
         return;
      int dir = (type == DEAL_TYPE_SELL) ? 1 : -1;
      int idx = FindLeg(id, dir);
      if(idx < 0)
         return;
      ENUM_DEAL_REASON reason = (ENUM_DEAL_REASON)HistoryDealGetInteger(dealTicket, DEAL_REASON);
      SL_Log(StringFormat("EXIT S%s %s layer %d: %.2f lots @ %s, profit %.2f (%s)", IntegerToString(id, 4, '0'), SL_DirText(dir),
                          layer, m_deal.Volume(), DoubleToString(m_deal.Price(), (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                          m_deal.Profit(), EnumToString(reason)));
      //--- stopped out (shared SL / stop-out): the remaining unfilled layers are deleted
      if(reason == DEAL_REASON_SL || reason == DEAL_REASON_SO)
        {
         int n = DeleteLegOrders(idx);
         if(n > 0)
            SL_Log(StringFormat("S%s %s stop loss hit - %d unfilled layer(s) deleted", IntegerToString(id, 4, '0'), SL_DirText(dir), n));
        }
     }
  }

//+------------------------------------------------------------------+
//| Bulk actions                                                      |
//+------------------------------------------------------------------+
int CSLTradeManager::CancelUnfilled(const int dir, const string reason)
  {
   int n = 0;
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(IsFinal(m_legs[i].state) || AnyFilled(m_legs[i]) || (dir != 0 && m_legs[i].dir != dir))
         continue;
      DeleteLegOrders(i);
      Finalize(i, LEG_CANCELLED, reason);
      n++;
     }
   PurgeFinished();
   if(n > 0)
      Snapshot();
   return(n);
  }

int CSLTradeManager::DeleteAllPendings(const string reason)
  {
   int n = 0;
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(IsFinal(m_legs[i].state))
         continue;
      int d = DeleteLegOrders(i);
      n += d;
      if(!AnyFilled(m_legs[i]))
         Finalize(i, LEG_CANCELLED, reason);
     }
   //--- orphans with our magic (e.g. unreadable comment)
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || (ulong)OrderGetInteger(ORDER_MAGIC) != m_cfg.magic || OrderGetString(ORDER_SYMBOL) != m_symbol)
         continue;
      if(m_om.DeleteOrder(t))
         n++;
     }
   if(n > 0)
      SL_Log(StringFormat("%d pending layer(s) deleted: %s", n, reason));
   PurgeFinished();
   Snapshot();
   return(n);
  }

int CSLTradeManager::CloseAllPositions(const string reason)
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic || PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      if(m_om.ClosePosition(t))
         n++;
     }
   if(n > 0)
      SL_Log(StringFormat("%d position(s) closed: %s", n, reason));
   Snapshot();
   return(n);
  }

//+------------------------------------------------------------------+
//| Queries                                                           |
//+------------------------------------------------------------------+
bool CSLTradeManager::HasLiveLeg(const int dir) const
  {
   for(int i = 0; i < ArraySize(m_legs); i++)
      if(!IsFinal(m_legs[i].state) && m_legs[i].dir == dir)
         return(true);
   return(false);
  }

bool CSLTradeManager::HasUnfilledLeg(const int dir) const
  {
   for(int i = 0; i < ArraySize(m_legs); i++)
      if(!IsFinal(m_legs[i].state) && m_legs[i].dir == dir && !AnyFilled(m_legs[i]))
         return(true);
   return(false);
  }

double CSLTradeManager::PendingLots() const
  {
   double v = 0.0;
   for(int i = 0; i < ArraySize(m_ord); i++)
      v += m_ord[i].volume;
   return(v);
  }

double CSLTradeManager::OpenLots() const
  {
   double v = 0.0;
   for(int i = 0; i < ArraySize(m_pos); i++)
      v += m_pos[i].volume;
   return(v);
  }

double CSLTradeManager::FloatingPL() const
  {
   double v = 0.0;
   for(int i = 0; i < ArraySize(m_pos); i++)
      v += m_pos[i].profit;
   return(v);
  }

//--- One dashboard line per leg, e.g. "S0007 BUY  PARTIALLY_FILLED  2 open / 3 pend  R 4.50"
string CSLTradeManager::LegLine(const int i) const
  {
   if(i < 0 || i >= ArraySize(m_legs))
      return("");
   int nPos = CountItems(m_pos, m_legs[i].id, m_legs[i].dir);
   int nOrd = CountItems(m_ord, m_legs[i].id, m_legs[i].dir);
   return(StringFormat("S%s %s %s  %d open / %d pend  R %s", IntegerToString(m_legs[i].id, 4, '0'),
                       SL_DirText(m_legs[i].dir), SL_LegStateText(m_legs[i].state), nPos, nOrd,
                       DoubleToString(m_legs[i].R, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
  }

//+------------------------------------------------------------------+
//| Plan drawing: level, layer entries, shared SL and 1R/2R/3R lines. |
//+------------------------------------------------------------------+
void CSLTradeManager::DrawLeg(const SSLLeg &leg) const
  {
   if(!g_SL_Draw || !m_cfg.drawPlan)
      return;
   string   p   = LegObj(leg);
   color    c   = (leg.dir > 0) ? m_cfg.clrBuy : m_cfg.clrSell;
   datetime t1  = leg.created;
   datetime t2  = leg.created + 12 * PeriodSeconds(m_cfg.tf);
   if(leg.expiry > leg.created)
      t2 = leg.expiry;
   string   sid = "S" + IntegerToString(leg.id, 4, '0');
   SL_DrawLevel(p + "LVL", t1, t2, leg.level, sid + " level", c, STYLE_DOT);
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(leg.placed[i] || leg.filled[i])
         SL_DrawLevel(p + "E" + IntegerToString(i + 1), t1, t2, leg.entry[i],
                      StringFormat("%s L%d %.2f", leg.dir > 0 ? "BUY STOP" : "SELL STOP", i + 1, leg.lots[i]), c, STYLE_SOLID);
      else
         SL_DeleteLevel(p + "E" + IntegerToString(i + 1));
     }
   SL_DrawLevel(p + "SL", t1, t2, leg.sl0, sid + " SL", m_cfg.clrSL, STYLE_SOLID);
   for(int k = 1; k <= 3; k++)
      SL_DrawLevel(p + "TP" + IntegerToString(k), t1, t2, leg.l1Entry + leg.dir * k * leg.R,
                   sid + " TP " + IntegerToString(k) + "R", m_cfg.clrTP, STYLE_DASH);
  }

void CSLTradeManager::DeleteLegObjects(const SSLLeg &leg) const
  {
   ObjectsDeleteAll(0, LegObj(leg));
  }

#endif // SMCSL_TRADEMANAGER_MQH
