//+------------------------------------------------------------------+
//|                                              AB_TradeManager.mqh |
//|  Signal life cycle: arm, trailing entry, re-arm, OCO, fills,      |
//|  break-even, trailing stop, time stop, expiry and restart recover.|
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_TradeManager.mqh   |
//+------------------------------------------------------------------+
#ifndef SMCAB_TRADEMANAGER_MQH
#define SMCAB_TRADEMANAGER_MQH

#include "AB_OrderManager.mqh"
#include "AB_Signals.mqh"
#include "AB_State.mqh"

struct SABTradeConfig
  {
   ulong             magic;
   ENUM_TIMEFRAMES   tf;
   bool              useOCO;
   bool              useTrailEntry;
   double            trailEntryATR;
   double            tightATR;
   double            maxDistanceATR;
   int               maxRearms;
   double            modifyMinATR;
   int               modifyCooldownSec;
   int               expiryBars;
   int               maxOpenPositions;
   int               maxSignalsPerDay;
   bool              useBE;
   double            beTriggerR;
   int               beOffsetPoints;
   ENUM_AB_TRAIL     trailMode;
   double            trailStartR;
   double            trailAtrMult;
   int               trailSwingBufferPts;
   int               chandelierBars;
   int               trailStepPoints;
   bool              trailOncePerBar;
   bool              useTimeStop;
   int               maxTradeBars;
   double            timeStopMinR;
   bool              useReversalTP;
   double            reversalMinPips;
   double            reversalGivebackATR;
   double            reversalGivebackMin;
   double            reversalGivebackMax;
   int               reversalStallBars;
   double            pipSize;
   int               counterLayers;
   double            counterFactor;
  };

struct SABItem
  {
   ulong             ticket;
   long              id;
   int               dir;
   int               layer;
   double            priceOpen;
   double            price;     // current price for positions, order price for pendings
   double            volume;
   double            sl;
   double            tp;
   double            profit;
  };

//+------------------------------------------------------------------+
//| CABTradeManager                                                   |
//+------------------------------------------------------------------+
class CABTradeManager
  {
private:
   SABTradeConfig    m_cfg;
   SABPlanConfig     m_planCfg;
   string            m_symbol;
   CABOrderManager  *m_om;
   CABRiskManager   *m_risk;
   SABLeg            m_legs[];
   SABItem           m_pos[];
   SABItem           m_ord[];
   long              m_nextId;
   long              m_filledIds[];
   long              m_filledDay;
   datetime          m_lastTrailBar;

   int               FindLeg(const long id, const int dir) const;
   int               CountPos(const int idx) const;
   int               CountOrd(const int idx) const;
   bool              HasFill(const int idx) const;
   double            SideExposure(const long id, const int dir) const;
   datetime          ExpiryTime(const datetime now) const;
   double            MinStep(const double atr) const;
   void              CopyPlan(SABLeg &leg, const SABLayerPlan &plan, const double &lots[]);
   int               PlacePlan(const SABLeg &leg, const SABLayerPlan &plan, const double &lots[], const datetime expiry);
   bool              DeleteLegOrders(const int idx);
   bool              CloseLegPositions(const int idx, const string why);
   void              Finish(const int idx, const ENUM_AB_LEG_STATE state, const string why);
   void              ApplyOCO(const long id, const int filledDir);
   void              ResolveRace(const long id);
   void              RefreshLeg(const int idx, const datetime now);
   void              TrailEntry(const int idx, const double atr, const double bid, const double ask,
                                const double other, const bool otherOk, const double trailDist, const datetime now);
   void              Rearm(const int idx, const double atr, const double bid, const double ask,
                           const double level, const double other, const bool otherOk,
                           const double trailDist, const datetime now);
   void              ManageFilled(const int idx, const double atr, const double bid, const double ask,
                                  const double swingPx, const bool swingOk, const datetime now, const datetime barTime);
   void              RememberFill(const long id, const datetime when);
   int               DistinctSignals(const datetime dayStart) const;

public:
                     CABTradeManager();
   void              Init(const string symbol, const SABTradeConfig &cfg, const SABPlanConfig &plan,
                          CABOrderManager *om, CABRiskManager *risk);
   void              Recover(const datetime now);
   void              Snapshot();

   bool              CanArm(const int dir, const datetime dayStart) const;
   bool              TryArm(const int dir, const double level, const double other, const bool otherOk,
                            const double atr, const double bid, const double ask, const bool reduced,
                            const double trailDist, const datetime now, string &why, ENUM_AB_SKIP &cat);

   void              Manage(const double atr, const double bid, const double ask, const SABLevelSet &lv,
                            const bool momBuy, const bool momSell, const double swingLow, const double swingHigh,
                            const datetime now, const datetime barTime);
   bool              OnDeal(const ulong deal);

   void              DeleteAllPendings(const string why);
   void              CloseAllPositions(const string why);

   int               LegCount() const { return(ArraySize(m_legs)); }
   string            LegLine(const int i) const;
   int               PendingLayers() const;
   int               OpenLayers() const;
   double            PendingLots() const;
   double            OpenLots() const;
   double            FloatingPL() const;
   int               SignalsToday(const datetime dayStart) const { return(DistinctSignals(dayStart)); }
   int               RearmsOf(const int dir) const;
   bool              SideDistance(const int dir, const double bid, const double ask, const double atr,
                                  double &money, double &atrs, string &state) const;
   bool              HasFilledDirection(const int dir) const;
   bool              HasWorkingDirection(const int dir) const;
  };

CABTradeManager::CABTradeManager()
  {
   m_symbol       = _Symbol;
   m_om           = NULL;
   m_risk         = NULL;
   m_nextId       = 1;
   m_filledDay    = -1;
   m_lastTrailBar = 0;
  }

void CABTradeManager::Init(const string symbol, const SABTradeConfig &cfg, const SABPlanConfig &plan,
                           CABOrderManager *om, CABRiskManager *risk)
  {
   m_symbol = symbol;
   m_cfg    = cfg;
   m_planCfg = plan;
   m_om     = om;
   m_risk   = risk;
   m_nextId = AB_LoadNextId(cfg.magic, symbol);
   ArrayResize(m_legs, 0);
   ArrayResize(m_filledIds, 0);
  }

int CABTradeManager::FindLeg(const long id, const int dir) const
  {
   for(int i = 0; i < ArraySize(m_legs); i++)
      if(m_legs[i].id == id && m_legs[i].dir == dir && !AB_IsFinal(m_legs[i].state))
         return(i);
   return(-1);
  }

int CABTradeManager::CountPos(const int idx) const
  {
   int n = 0;
   for(int i = 0; i < ArraySize(m_pos); i++)
      if(m_pos[i].id == m_legs[idx].id && m_pos[i].dir == m_legs[idx].dir)
         n++;
   return(n);
  }

int CABTradeManager::CountOrd(const int idx) const
  {
   int n = 0;
   for(int i = 0; i < ArraySize(m_ord); i++)
      if(m_ord[i].id == m_legs[idx].id && m_ord[i].dir == m_legs[idx].dir)
         n++;
   return(n);
  }

bool CABTradeManager::HasFill(const int idx) const
  {
   return(m_legs[idx].filledAt > 0 || CountPos(idx) > 0);
  }

datetime CABTradeManager::ExpiryTime(const datetime now) const
  {
   if(m_cfg.expiryBars <= 0 || m_om == NULL || !m_om.BrokerExpiry())
      return(0);
   return((datetime)((long)now + (long)m_cfg.expiryBars * (long)PeriodSeconds(m_cfg.tf)));
  }

double CABTradeManager::MinStep(const double atr) const
  {
   double pt = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   double step = m_cfg.modifyMinATR * atr;
   if(step < pt)
      step = pt;
   return(step);
  }

void CABTradeManager::RememberFill(const long id, const datetime when)
  {
   long day = (long)(when / 86400);
   if(day != m_filledDay)
     {
      ArrayResize(m_filledIds, 0);
      m_filledDay = day;
     }
   for(int i = 0; i < ArraySize(m_filledIds); i++)
      if(m_filledIds[i] == id)
         return;
   int n = ArraySize(m_filledIds);
   ArrayResize(m_filledIds, n + 1);
   m_filledIds[n] = id;
  }

int CABTradeManager::DistinctSignals(const datetime dayStart) const
  {
   long ids[];
   ArrayResize(ids, 0);
   long day = (long)(dayStart / 86400);
   if(m_filledDay == day)
   for(int i = 0; i < ArraySize(m_filledIds); i++)
     {
      int n = ArraySize(ids);
      ArrayResize(ids, n + 1);
      ids[n] = m_filledIds[i];
     }
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state))
         continue;
      bool seen = false;
      for(int j = 0; j < ArraySize(ids); j++)
         if(ids[j] == m_legs[i].id)
            seen = true;
      if(seen)
         continue;
      int n = ArraySize(ids);
      ArrayResize(ids, n + 1);
      ids[n] = m_legs[i].id;
     }
   return(ArraySize(ids));
  }

//+------------------------------------------------------------------+
//| Rebuild the working set from live orders, positions and today's   |
//| entry deals. GlobalVariables fill in rearms, BE and the anchor.   |
//+------------------------------------------------------------------+
void CABTradeManager::Recover(const datetime now)
  {
   Snapshot();
   datetime from = (datetime)((long)now - 2 * 86400);
   if(HistorySelect(from, now + 60))
     {
      int deals = HistoryDealsTotal();
      for(int i = 0; i < deals; i++)
        {
         ulong deal = HistoryDealGetTicket(i);
         if(deal == 0)
            continue;
         if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != m_cfg.magic)
            continue;
         if(HistoryDealGetString(deal, DEAL_SYMBOL) != m_symbol)
            continue;
         if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY) != DEAL_ENTRY_IN)
            continue;
         long id = 0;
         int dir = 0, layer = 0;
         ulong order = (ulong)HistoryDealGetInteger(deal, DEAL_ORDER);
         if(m_om != NULL && m_om.IdsFromOrderTicket(order, id, dir, layer))
           {
            datetime when = (datetime)HistoryDealGetInteger(deal, DEAL_TIME);
            if(when >= (datetime)((long)now - (long)(now % 86400)))
               RememberFill(id, when);
           }
        }
     }
   AB_Log(StringFormat("Recovered %d live leg(s), next signal id %d", ArraySize(m_legs), (int)m_nextId));
  }

void CABTradeManager::Snapshot()
  {
   ArrayResize(m_pos, 0);
   ArrayResize(m_ord, 0);
   if(m_om == NULL)
      return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      long id = 0;
      int dir = 0, layer = 0;
      if(!m_om.ParseComment(PositionGetString(POSITION_COMMENT), id, dir, layer))
        {
         ulong ident = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
         if(!m_om.IdsFromOrderTicket(ident, id, dir, layer))
            continue;
        }
      SABItem it;
      it.ticket = ticket;
      it.id = id;
      it.dir = dir;
      it.layer = layer;
      it.priceOpen = PositionGetDouble(POSITION_PRICE_OPEN);
      it.price = PositionGetDouble(POSITION_PRICE_CURRENT);
      it.volume = PositionGetDouble(POSITION_VOLUME);
      it.sl = PositionGetDouble(POSITION_SL);
      it.tp = PositionGetDouble(POSITION_TP);
      it.profit = PositionGetDouble(POSITION_PROFIT);
      int n = ArraySize(m_pos);
      ArrayResize(m_pos, n + 1);
      m_pos[n] = it;
      int li = FindLeg(id, dir);
      if(li < 0)
        {
         SABLeg leg;
         leg.Reset();
         leg.id = id;
         leg.dir = dir;
         leg.state = AB_LEG_ACTIVE;
         leg.l1Entry = it.priceOpen;
         leg.sl = it.sl;
         leg.curSL = it.sl;
         leg.filledAt = AB_ServerNow();
         AB_LoadLeg(m_cfg.magic, m_symbol, leg);
         if(AB_IsFinal(leg.state))
            leg.state = AB_LEG_ACTIVE;
         if(leg.R <= 0.0 && leg.l1Entry > 0.0 && leg.sl > 0.0)
            leg.R = MathAbs(leg.l1Entry - leg.sl);
         int ln = ArraySize(m_legs);
         ArrayResize(m_legs, ln + 1);
         m_legs[ln] = leg;
         AB_SaveLeg(m_cfg.magic, m_symbol, leg);
         if(id >= m_nextId)
           {
            m_nextId = id + 1;
            AB_SaveNextId(m_cfg.magic, m_symbol, m_nextId);
           }
        }
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != m_cfg.magic)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != m_symbol)
         continue;
      long id = 0;
      int dir = 0, layer = 0;
      if(!m_om.ParseComment(OrderGetString(ORDER_COMMENT), id, dir, layer))
         continue;
      SABItem it;
      it.ticket = ticket;
      it.id = id;
      it.dir = dir;
      it.layer = layer;
      it.priceOpen = OrderGetDouble(ORDER_PRICE_OPEN);
      it.price = it.priceOpen;
      it.volume = OrderGetDouble(ORDER_VOLUME_CURRENT);
      it.sl = OrderGetDouble(ORDER_SL);
      it.tp = OrderGetDouble(ORDER_TP);
      it.profit = 0.0;
      int n = ArraySize(m_ord);
      ArrayResize(m_ord, n + 1);
      m_ord[n] = it;
      int li = FindLeg(id, dir);
      if(li < 0)
        {
         SABLeg leg;
         leg.Reset();
         leg.id = id;
         leg.dir = dir;
         leg.state = m_cfg.useTrailEntry ? AB_LEG_TRAIL_ENTRY : AB_LEG_ARMED;
         leg.l1Entry = it.priceOpen;
         leg.sl = it.sl;
         leg.curSL = it.sl;
         leg.armedAt = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
         AB_LoadLeg(m_cfg.magic, m_symbol, leg);
         if(AB_IsFinal(leg.state))
           {
            leg.state = (m_cfg.useTrailEntry ? AB_LEG_TRAIL_ENTRY : AB_LEG_ARMED);
            bool hasPos = false;
            for(int p = 0; p < ArraySize(m_pos); p++)
               if(m_pos[p].id == id && m_pos[p].dir == dir)
                  hasPos = true;
            if(!hasPos)
               leg.filledAt = 0;
           }
         if(layer == 1)
            leg.l1Entry = it.priceOpen;
         if(leg.R <= 0.0 && leg.l1Entry > 0.0 && leg.sl > 0.0)
            leg.R = MathAbs(leg.l1Entry - leg.sl);
         int ln = ArraySize(m_legs);
         ArrayResize(m_legs, ln + 1);
         m_legs[ln] = leg;
         if(id >= m_nextId)
           {
            m_nextId = id + 1;
            AB_SaveNextId(m_cfg.magic, m_symbol, m_nextId);
           }
         AB_SaveLeg(m_cfg.magic, m_symbol, leg);
        }
      else
         if(layer == 1)
            m_legs[li].l1Entry = it.priceOpen;
     }
  }

void CABTradeManager::CopyPlan(SABLeg &leg, const SABLayerPlan &plan, const double &lots[])
  {
   leg.level   = plan.level;
   leg.anchor  = plan.anchor;
   leg.l1Entry = plan.l1;
   leg.sl      = plan.sl;
   leg.R       = plan.R;
   leg.curSL   = plan.sl;
   leg.reduced = plan.reduced;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      leg.entry[i]   = plan.entry[i];
      leg.tp[i]      = plan.tp[i];
      leg.tpR[i]     = plan.tpR[i];
      leg.lots[i]    = lots[i];
      leg.layerOn[i] = plan.usable[i] && lots[i] > 0.0;
     }
  }

int CABTradeManager::PlacePlan(const SABLeg &leg, const SABLayerPlan &plan, const double &lots[], const datetime expiry)
  {
   if(m_om == NULL)
      return(0);
   ENUM_ORDER_TYPE type = (leg.dir > 0) ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   int placed = 0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(!plan.usable[i] || lots[i] <= 0.0)
         continue;
      string comment = m_om.MakeComment(leg.id, leg.dir, i + 1);
      ulong ticket = m_om.SendPending(type, lots[i], plan.entry[i], plan.sl, plan.tp[i], expiry, comment);
      if(ticket > 0)
         placed++;
     }
   return(placed);
  }

bool CABTradeManager::DeleteLegOrders(const int idx)
  {
   if(m_om == NULL)
      return(false);
   bool ok = true;
   for(int i = ArraySize(m_ord) - 1; i >= 0; i--)
     {
      if(m_ord[i].id != m_legs[idx].id || m_ord[i].dir != m_legs[idx].dir)
         continue;
      if(!m_om.DeleteOrder(m_ord[i].ticket))
         ok = false;
     }
   return(ok);
  }

bool CABTradeManager::CloseLegPositions(const int idx, const string why)
  {
   if(m_om == NULL)
      return(false);
   bool ok = true;
   for(int i = 0; i < ArraySize(m_pos); i++)
     {
      if(m_pos[i].id != m_legs[idx].id || m_pos[i].dir != m_legs[idx].dir)
         continue;
      AB_Log(StringFormat("S%s %s close (%s)", IntegerToString(m_legs[idx].id, 4, '0'), AB_DirText(m_legs[idx].dir), why));
      if(!m_om.ClosePosition(m_pos[i].ticket))
         ok = false;
     }
   return(ok);
  }

void CABTradeManager::Finish(const int idx, const ENUM_AB_LEG_STATE state, const string why)
  {
   m_legs[idx].state = state;
   AB_SaveLeg(m_cfg.magic, m_symbol, m_legs[idx]);
   AB_DeleteLegState(m_cfg.magic, m_symbol, m_legs[idx].id, m_legs[idx].dir);
   AB_Log(StringFormat("S%s %s -> %s (%s)", IntegerToString(m_legs[idx].id, 4, '0'),
                       AB_DirText(m_legs[idx].dir), AB_LegStateText(state), why));
  }

void CABTradeManager::ApplyOCO(const long id, const int filledDir)
  {
   if(!m_cfg.useOCO)
      return;
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(m_legs[i].id != id || m_legs[i].dir == filledDir || AB_IsFinal(m_legs[i].state))
         continue;
      if(HasFill(i))
         continue;
      if(!DeleteLegOrders(i))
         continue;
      Finish(i, AB_LEG_CANCELLED, "OCO - the other side filled");
     }
  }

double CABTradeManager::SideExposure(const long id, const int dir) const
  {
   double sum = 0.0;
   for(int i = 0; i < ArraySize(m_pos); i++)
     {
      if(m_pos[i].id != id || m_pos[i].dir != dir)
         continue;
      double risk = m_pos[i].volume;
      if(m_pos[i].sl > 0.0 && m_risk != NULL)
         risk = m_pos[i].volume * m_risk.LossPerLot(m_pos[i].priceOpen, m_pos[i].sl);
      sum += risk;
     }
   return(sum);
  }

//--- Both sides of one signal filled on the same spike: keep the larger exposure.
void CABTradeManager::ResolveRace(const long id)
  {
   int buy = FindLeg(id, 1);
   int sell = FindLeg(id, -1);
   if(buy < 0 || sell < 0)
      return;
   if(CountPos(buy) <= 0 || CountPos(sell) <= 0)
      return;
   double eb = SideExposure(id, 1);
   double es = SideExposure(id, -1);
   int drop = (es < eb) ? sell : buy;
   if(MathAbs(eb - es) < 1e-6)
      drop = sell;
   AB_Log(StringFormat("S%s OCO race: both sides filled (BUY exposure %.2f, SELL %.2f) - closing %s",
                       IntegerToString(id, 4, '0'), eb, es, AB_DirText(m_legs[drop].dir)));
   bool ordersGone = DeleteLegOrders(drop);
   bool positionsGone = CloseLegPositions(drop, "OCO race");
   if(ordersGone && positionsGone)
      Finish(drop, AB_LEG_CLOSED, "OCO race");
  }

void CABTradeManager::RefreshLeg(const int idx, const datetime now)
  {
   int nPos = CountPos(idx);
   int nOrd = CountOrd(idx);
   if(nPos == 0 && nOrd > 0 && m_legs[idx].filledAt > 0)
     {
      if(DeleteLegOrders(idx))
         Finish(idx, AB_LEG_CLOSED, "flat, leftover pendings removed");
      return;
     }
   if(nPos == 0 && nOrd == 0)
     {
      if(AB_IsFinal(m_legs[idx].state))
         return;
      if(m_legs[idx].filledAt > 0)
        {
         Finish(idx, AB_LEG_CLOSED, "flat");
         return;
        }
      long age = (long)now - (long)m_legs[idx].armedAt;
      long limit = (long)MathMax(1, m_cfg.expiryBars) * (long)PeriodSeconds(m_cfg.tf);
      if(m_cfg.expiryBars <= 0)
         limit = 86400;
      if(age >= limit)
         Finish(idx, AB_LEG_EXPIRED, "no orders left");
      return;
     }
   if(nPos > 0 && m_legs[idx].filledAt <= 0)
     {
      m_legs[idx].filledAt = now;
      if(m_legs[idx].extreme <= 0.0)
         m_legs[idx].extreme = (m_legs[idx].dir > 0) ? SymbolInfoDouble(m_symbol, SYMBOL_BID)
                                                     : SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      RememberFill(m_legs[idx].id, now);
      ApplyOCO(m_legs[idx].id, m_legs[idx].dir);
     }
   if(m_legs[idx].state == AB_LEG_BE || m_legs[idx].state == AB_LEG_TRAILING)
      return;
   if(nPos > 0 && nOrd > 0)
      m_legs[idx].state = AB_LEG_PARTIAL;
   else
      if(nPos > 0)
         m_legs[idx].state = AB_LEG_ACTIVE;
      else
         if(m_cfg.useTrailEntry)
            m_legs[idx].state = AB_LEG_TRAIL_ENTRY;
         else
            m_legs[idx].state = AB_LEG_ARMED;
  }

bool CABTradeManager::CanArm(const int dir, const datetime dayStart) const
  {
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state))
         continue;
      if(m_legs[i].dir == dir)
         return(false);
      bool netting = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
      if(netting && m_legs[i].dir == -dir)
         return(false);
      if(m_cfg.useOCO && m_legs[i].dir == -dir && (m_legs[i].filledAt > 0))
         return(false);
     }
   if(m_cfg.maxSignalsPerDay > 0 && DistinctSignals(dayStart) >= m_cfg.maxSignalsPerDay)
      return(false);
   return(true);
  }

bool CABTradeManager::TryArm(const int dir, const double level, const double other, const bool otherOk,
                             const double atr, const double bid, const double ask, const bool reduced,
                             const double trailDist, const datetime now, string &why, ENUM_AB_SKIP &cat)
  {
   why = "";
   cat = AB_SKIP_LEVEL;
   if(m_om == NULL || m_risk == NULL)
     {
      why = "modules not ready";
      cat = AB_SKIP_BROKER;
      return(false);
     }
   int openSlots = m_cfg.maxOpenPositions;
   if(openSlots < 0)
      openSlots = AB_LAYERS;
   SABLayerPlan plan;
   if(!AB_BuildPlan(m_symbol, m_planCfg, dir, level, atr, bid, ask, other, otherOk, openSlots, reduced,
                    m_cfg.counterLayers, trailDist, 0.0, plan, why))
     {
      cat = (StringFind(why, "MaxOpen") >= 0) ? AB_SKIP_LIMITS : AB_SKIP_LEVEL;
      return(false);
     }
   double lots[AB_LAYERS];
   double riskMoney = 0.0, margin = 0.0;
   if(!m_risk.Size(dir, plan.entry, plan.usable, plan.sl, reduced, m_cfg.counterLayers, m_cfg.counterFactor,
                   lots, riskMoney, margin, why, cat))
      return(false);

   long id = m_nextId;
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state) || m_legs[i].dir == dir)
         continue;
      if(m_legs[i].filledAt <= 0)
        {
         id = m_legs[i].id;
         break;
        }
     }
   SABLeg leg;
   leg.Reset();
   leg.id = id;
   leg.dir = dir;
   leg.armedAt = now;
   leg.state = m_cfg.useTrailEntry ? AB_LEG_TRAIL_ENTRY : AB_LEG_ARMED;
   CopyPlan(leg, plan, lots);
   int placed = PlacePlan(leg, plan, lots, ExpiryTime(now));
   if(placed <= 0)
     {
      why = "broker rejected the ladder";
      cat = AB_SKIP_BROKER;
      return(false);
     }
   if(id == m_nextId)
     {
      m_nextId++;
      AB_SaveNextId(m_cfg.magic, m_symbol, m_nextId);
     }
   int n = ArraySize(m_legs);
   ArrayResize(m_legs, n + 1);
   m_legs[n] = leg;
   AB_SaveLeg(m_cfg.magic, m_symbol, leg);
   double lotSum = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
      lotSum += lots[i];
   AB_Log(StringFormat("ARMED S%s %s x%d  L1 %s  SL %s  R %s  lots %.2f  risk %.2f%s",
                       IntegerToString(id, 4, '0'), AB_DirText(dir), placed,
                       DoubleToString(plan.l1, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       DoubleToString(plan.sl, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       DoubleToString(plan.R, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       lotSum, riskMoney, reduced ? "  (counter-bias, reduced)" : ""));
   return(true);
  }

void CABTradeManager::Rearm(const int idx, const double atr, const double bid, const double ask,
                            const double level, const double other, const bool otherOk,
                            const double trailDist, const datetime now)
  {
   if(HasFill(idx) || m_om == NULL || m_risk == NULL)
      return;
   if(m_legs[idx].rearms >= m_cfg.maxRearms)
      return;
   long since = (long)now - (long)m_legs[idx].lastModify;
   if(m_legs[idx].lastModify > 0 && since < m_cfg.modifyCooldownSec)
      return;
   if(m_legs[idx].failStreak >= 3 && since < (long)PeriodSeconds(m_cfg.tf))
      return;

   string why = "";
   SABLayerPlan plan;
   int slots = (m_cfg.maxOpenPositions > 0) ? m_cfg.maxOpenPositions : AB_LAYERS;
   if(!AB_BuildPlan(m_symbol, m_planCfg, m_legs[idx].dir, level, atr, bid, ask, other, otherOk, slots,
                    m_legs[idx].reduced, m_cfg.counterLayers, trailDist, 0.0, plan, why))
     {
      m_legs[idx].failStreak++;
      m_legs[idx].lastModify = now;
      return;
     }
   if(MathAbs(plan.l1 - m_legs[idx].l1Entry) < MinStep(atr))
      return;

   ENUM_AB_SKIP cat = AB_SKIP_RISK;
   double lots[AB_LAYERS];
   double riskMoney = 0.0, margin = 0.0;
   if(!m_risk.Size(m_legs[idx].dir, plan.entry, plan.usable, plan.sl, m_legs[idx].reduced,
                   m_cfg.counterLayers, m_cfg.counterFactor, lots, riskMoney, margin, why, cat))
     {
      m_legs[idx].failStreak++;
      m_legs[idx].lastModify = now;
      AB_LogV(StringFormat("S%s re-arm skipped: %s", IntegerToString(m_legs[idx].id, 4, '0'), why));
      return;
     }
   if(!DeleteLegOrders(idx))
     {
      m_legs[idx].failStreak++;
      m_legs[idx].lastModify = now;
      return;
     }
   SABLeg staged = m_legs[idx];
   int placed = PlacePlan(staged, plan, lots, ExpiryTime(now));
   m_legs[idx].lastModify = now;
   if(placed <= 0)
     {
      m_legs[idx].failStreak++;
      return;
     }
   CopyPlan(m_legs[idx], plan, lots);
   m_legs[idx].armedAt = now;
   m_legs[idx].failStreak = 0;
   m_legs[idx].rearms++;
   m_legs[idx].state = AB_LEG_TRAIL_ENTRY;
   AB_SaveLeg(m_cfg.magic, m_symbol, m_legs[idx]);
   AB_Log(StringFormat("S%s %s re-armed #%d at %s (stale level replaced)",
                       IntegerToString(m_legs[idx].id, 4, '0'), AB_DirText(m_legs[idx].dir),
                       m_legs[idx].rearms,
                       DoubleToString(plan.l1, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
  }

void CABTradeManager::TrailEntry(const int idx, const double atr, const double bid, const double ask,
                                 const double other, const bool otherOk, const double trailDist, const datetime now)
  {
   if(!m_cfg.useTrailEntry || HasFill(idx) || m_om == NULL)
      return;
   long since = (long)now - (long)m_legs[idx].lastModify;
   if(m_legs[idx].lastModify > 0 && since < m_cfg.modifyCooldownSec)
      return;
   string why = "";
   SABLayerPlan plan;
   int slots = (m_cfg.maxOpenPositions > 0) ? m_cfg.maxOpenPositions : AB_LAYERS;
   double level = (m_legs[idx].level > 0.0) ? m_legs[idx].level : m_legs[idx].l1Entry;
   if(!AB_BuildPlan(m_symbol, m_planCfg, m_legs[idx].dir, level, atr, bid, ask, other, otherOk, slots,
                    m_legs[idx].reduced, m_cfg.counterLayers, trailDist, m_legs[idx].l1Entry, plan, why))
      return;
   double step = MinStep(atr);
   bool l1Moved = (MathAbs(plan.l1 - m_legs[idx].l1Entry) >= step);
   bool slMoved = (MathAbs(plan.sl - m_legs[idx].sl) >= step);
   if(!l1Moved && !slMoved)
      return;

   int attempted = 0, modified = 0;
   for(int i = 0; i < ArraySize(m_ord); i++)
     {
      if(m_ord[i].id != m_legs[idx].id || m_ord[i].dir != m_legs[idx].dir)
         continue;
      int layer = m_ord[i].layer - 1;
      if(layer < 0 || layer >= AB_LAYERS || !plan.usable[layer])
        {
         m_om.DeleteOrder(m_ord[i].ticket);
         continue;
        }
      attempted++;
      string vwhy = "";
      double px = plan.entry[layer];
      if(m_legs[idx].dir > 0)
         px = MathMin(m_ord[i].priceOpen, px);
      else
         px = MathMax(m_ord[i].priceOpen, px);
      if(m_om.ModifyPending(m_ord[i].ticket, px, plan.sl, plan.tp[layer], vwhy))
         modified++;
      else
         AB_LogV(StringFormat("S%s layer %d modify skipped: %s", IntegerToString(m_legs[idx].id, 4, '0'), layer + 1, vwhy));
     }
   //--- A failed modify must not advance the cached price, or the next tick
   //--- would think the order already sits at the new level and never retry.
   if(attempted == 0 || modified < attempted)
     {
      m_legs[idx].lastModify = now;
      return;
     }
   m_legs[idx].l1Entry = plan.l1;
   m_legs[idx].sl = plan.sl;
   m_legs[idx].R = plan.R;
   m_legs[idx].anchor = plan.anchor;
   m_legs[idx].curSL = plan.sl;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      m_legs[idx].entry[i] = plan.entry[i];
      m_legs[idx].tp[i] = plan.tp[i];
     }
   m_legs[idx].lastModify = now;
   m_legs[idx].state = AB_LEG_TRAIL_ENTRY;
   AB_SaveLeg(m_cfg.magic, m_symbol, m_legs[idx]);
  }

void CABTradeManager::ManageFilled(const int idx, const double atr, const double bid, const double ask,
                                   const double swingPx, const bool swingOk, const datetime now, const datetime barTime)
  {
   if(m_om == NULL)
      return;
   int dir = m_legs[idx].dir;
   double px = (dir > 0) ? bid : ask;
   double R = m_legs[idx].R;
   double pt = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   bool extremeMoved = false;
   if(dir > 0)
     {
      if(px > m_legs[idx].extreme)
        {
         m_legs[idx].extreme = px;
         extremeMoved = true;
        }
     }
   else
      if(m_legs[idx].extreme <= 0.0 || px < m_legs[idx].extreme)
        {
         m_legs[idx].extreme = px;
         extremeMoved = true;
        }
   bool clockSeeded = false;
   if(m_legs[idx].extreme > 0.0 && m_legs[idx].extremeBar <= 0 && barTime > 0)
     {
      m_legs[idx].extremeBar = barTime;
      clockSeeded = true;
     }
   if(extremeMoved && barTime > 0)
      m_legs[idx].extremeBar = barTime;
   if(extremeMoved || clockSeeded)
      AB_SaveLeg(m_cfg.magic, m_symbol, m_legs[idx]);
   if(m_cfg.useReversalTP && m_cfg.pipSize > 0.0)
     {
      double givebackPips = AB_ReversalGivebackPips(atr, m_cfg.pipSize, m_cfg.reversalGivebackATR,
                                                    m_cfg.reversalGivebackMin, m_cfg.reversalGivebackMax);
      int period = (int)PeriodSeconds(m_cfg.tf);
      int reason = AB_DynamicReversalExit(dir, m_legs[idx].l1Entry, m_legs[idx].extreme, px, m_cfg.pipSize,
                                          m_cfg.reversalMinPips, givebackPips, m_legs[idx].extremeBar, barTime,
                                          period, m_cfg.reversalStallBars);
      if(reason != 0)
        {
         bool ordersGone = DeleteLegOrders(idx);
         bool positionsGone = CloseLegPositions(idx, "reversal scalp");
         if(ordersGone && positionsGone)
           {
            double openPips = (px - m_legs[idx].l1Entry) * dir / m_cfg.pipSize;
            Finish(idx, AB_LEG_CLOSED, "reversal scalp");
            AB_Log(StringFormat("S%s %s reversal scalp at %.1f pips, giveback %.1f (%s) - looking for the next setup",
                                IntegerToString(m_legs[idx].id, 4, '0'), AB_DirText(dir), openPips, givebackPips,
                                (reason == 1 ? "giveback" : "stall")));
           }
         return;
        }
     }

   double moved = (px - m_legs[idx].l1Entry) * dir;
   double maxR = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
      if(m_legs[idx].tpR[i] > maxR)
         maxR = m_legs[idx].tpR[i];
   if(CountOrd(idx) > 0 && maxR > 0.0 && R > 0.0 && moved >= maxR * R)
     {
      if(DeleteLegOrders(idx))
         AB_Log(StringFormat("S%s %s reached %.0fR - unfilled layers deleted",
                             IntegerToString(m_legs[idx].id, 4, '0'), AB_DirText(dir), maxR));
     }

   if(m_cfg.useTimeStop && m_cfg.maxTradeBars > 0 && m_legs[idx].filledAt > 0 && R > 0.0)
     {
      long bars = ((long)now - (long)m_legs[idx].filledAt) / (long)MathMax(1, PeriodSeconds(m_cfg.tf));
      if(bars >= m_cfg.maxTradeBars && moved < m_cfg.timeStopMinR * R)
        {
         bool ordersGone = DeleteLegOrders(idx);
         bool positionsGone = CloseLegPositions(idx, "time stop");
         if(ordersGone && positionsGone)
            Finish(idx, AB_LEG_CLOSED, "time stop");
         return;
        }
     }

   bool slMove = false;
   bool wantBE = false;
   double targetSL = m_legs[idx].curSL;
   if(m_cfg.useBE && R > 0.0 && !m_legs[idx].beDone && moved >= m_cfg.beTriggerR * R)
     {
      double be = AB_NormalizePrice(m_symbol, m_legs[idx].l1Entry + dir * m_cfg.beOffsetPoints * pt);
      if(m_legs[idx].curSL <= 0.0 || (be - m_legs[idx].curSL) * dir > 0.0)
        {
         targetSL = be;
         slMove = true;
         wantBE = true;
        }
     }

   if(m_cfg.trailMode != TRM_NONE && R > 0.0 && moved >= m_cfg.trailStartR * R)
     {
      if(!m_cfg.trailOncePerBar || barTime != m_lastTrailBar)
        {
         double cand = 0.0;
         if(m_cfg.trailMode == TRM_ATR)
            cand = px - dir * m_cfg.trailAtrMult * atr;
         else
            if(m_cfg.trailMode == TRM_CHANDELIER)
              {
               double ext = m_legs[idx].extreme;
               int bars = MathMax(1, m_cfg.chandelierBars);
               for(int s = 1; s <= bars; s++)
                 {
                  double v = (dir > 0) ? iHigh(m_symbol, m_cfg.tf, s) : iLow(m_symbol, m_cfg.tf, s);
                  if(v <= 0.0)
                     continue;
                  if(dir > 0 && v > ext) ext = v;
                  if(dir < 0 && (ext <= 0.0 || v < ext)) ext = v;
                 }
               cand = ext - dir * m_cfg.trailAtrMult * atr;
              }
            else
               if(m_cfg.trailMode == TRM_SWING && swingOk && swingPx > 0.0)
                  cand = swingPx - dir * m_cfg.trailSwingBufferPts * pt;
         if(cand > 0.0)
           {
            cand = AB_NormalizePrice(m_symbol, cand);
            double step = m_cfg.trailStepPoints * pt;
            if(targetSL <= 0.0 || (cand - targetSL) * dir >= step)
              {
               targetSL = cand;
               slMove = true;
              }
           }
        }
     }

   if(!slMove || targetSL <= 0.0)
      return;
   int posTried = 0, posOk = 0, ordTried = 0, ordOk = 0;
   for(int i = 0; i < ArraySize(m_pos); i++)
     {
      if(m_pos[i].id != m_legs[idx].id || m_pos[i].dir != dir)
         continue;
      posTried++;
      if(m_om.ImproveSL(m_pos[i].ticket, dir, targetSL, 0.0))
         posOk++;
     }
   for(int i = 0; i < ArraySize(m_ord); i++)
     {
      if(m_ord[i].id != m_legs[idx].id || m_ord[i].dir != dir)
         continue;
      ordTried++;
      string vwhy = "";
      if(m_om.ModifyPending(m_ord[i].ticket, m_ord[i].priceOpen, targetSL, m_ord[i].tp, vwhy))
         ordOk++;
     }
   if((posTried > 0 && posOk == 0) || (ordTried > 0 && ordOk == 0))
     {
      m_lastTrailBar = barTime;
      return;
     }
   m_legs[idx].curSL = targetSL;
   if(wantBE)
     {
      m_legs[idx].beDone = true;
      m_legs[idx].state = AB_LEG_BE;
      AB_Log(StringFormat("S%s %s break-even: SL -> %s", IntegerToString(m_legs[idx].id, 4, '0'), AB_DirText(dir),
                          DoubleToString(targetSL, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
     }
   if((targetSL - m_legs[idx].l1Entry) * dir > m_cfg.beOffsetPoints * pt)
     {
      m_legs[idx].state = AB_LEG_TRAILING;
      m_lastTrailBar = barTime;
      AB_Log(StringFormat("S%s %s trailing SL -> %s", IntegerToString(m_legs[idx].id, 4, '0'), AB_DirText(dir),
                          DoubleToString(targetSL, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
     }
   AB_SaveLeg(m_cfg.magic, m_symbol, m_legs[idx]);
  }

void CABTradeManager::Manage(const double atr, const double bid, const double ask, const SABLevelSet &lv,
                             const bool momBuy, const bool momSell, const double swingLow, const double swingHigh,
                             const datetime now, const datetime barTime)
  {
   Snapshot();
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state))
         continue;
      RefreshLeg(i, now);
      if(AB_IsFinal(m_legs[i].state))
         continue;
      if(HasFill(i))
        {
         double swingPx = (m_legs[i].dir > 0) ? swingLow : swingHigh;
         bool swingOk = (swingPx > 0.0);
         ManageFilled(i, atr, bid, ask, swingPx, swingOk, now, barTime);
         continue;
        }
      double dist = (m_legs[i].dir > 0) ? (m_legs[i].l1Entry - ask) : (bid - m_legs[i].l1Entry);
      bool wrong = (m_legs[i].dir > 0) ? (m_legs[i].l1Entry <= ask) : (m_legs[i].l1Entry >= bid);
      bool stale = wrong || (atr > 0.0 && dist > m_cfg.maxDistanceATR * atr);
      double trail = m_cfg.trailEntryATR * atr;
      bool tight = (m_legs[i].dir > 0) ? momBuy : momSell;
      if(tight && m_cfg.tightATR > 0.0)
         trail = m_cfg.tightATR * atr;
      double level = (m_legs[i].dir > 0) ? lv.buyLevel : lv.sellLevel;
      bool levelOk = (m_legs[i].dir > 0) ? lv.buyValid : lv.sellValid;
      if(levelOk && level > 0.0)
         m_legs[i].level = level;
      double other = (m_legs[i].dir > 0) ? lv.sellLevel : lv.buyLevel;
      bool otherOk = (m_legs[i].dir > 0) ? lv.sellValid : lv.buyValid;
      if(stale && levelOk)
         Rearm(i, atr, bid, ask, m_legs[i].level, other, otherOk, trail, now);
      else
         TrailEntry(i, atr, bid, ask, other, otherOk, trail, now);

      if(!HasFill(i) && m_cfg.expiryBars > 0 && m_legs[i].armedAt > 0)
        {
         long bars = ((long)now - (long)m_legs[i].armedAt) / (long)MathMax(1, PeriodSeconds(m_cfg.tf));
         if(bars >= m_cfg.expiryBars)
           {
            if(DeleteLegOrders(i))
               Finish(i, AB_LEG_EXPIRED, "pending expiry");
           }
        }
     }
   //--- race check on every id that has both directions
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state) || m_legs[i].dir < 0)
         continue;
      ResolveRace(m_legs[i].id);
     }
  }

bool CABTradeManager::OnDeal(const ulong deal)
  {
   if(deal == 0)
      return(true);
   if(!HistoryDealSelect(deal))
      return(false);
   if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != m_cfg.magic)
      return(true);
   if(HistoryDealGetString(deal, DEAL_SYMBOL) != m_symbol)
      return(true);
   ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
   ENUM_DEAL_REASON reason = (ENUM_DEAL_REASON)HistoryDealGetInteger(deal, DEAL_REASON);
   ulong order = (ulong)HistoryDealGetInteger(deal, DEAL_ORDER);
   long id = 0;
   int dir = 0, layer = 0;
   if(m_om == NULL || !m_om.IdsFromOrderTicket(order, id, dir, layer))
      return(true);
   Snapshot();
   int idx = FindLeg(id, dir);
   if(entry == DEAL_ENTRY_IN || entry == DEAL_ENTRY_INOUT)
     {
      if(idx >= 0 && m_legs[idx].filledAt <= 0)
        {
         m_legs[idx].filledAt = (datetime)HistoryDealGetInteger(deal, DEAL_TIME);
         RememberFill(id, m_legs[idx].filledAt);
        }
      AB_Log(StringFormat("FILL S%s %s L%d  vol %.2f @ %s", IntegerToString(id, 4, '0'), AB_DirText(dir), layer,
                          HistoryDealGetDouble(deal, DEAL_VOLUME),
                          DoubleToString(HistoryDealGetDouble(deal, DEAL_PRICE),
                                         (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
      ApplyOCO(id, dir);
      ResolveRace(id);
     }
   if(reason == DEAL_REASON_SL || reason == DEAL_REASON_SO)
     {
      if(idx >= 0 && CountOrd(idx) > 0 && DeleteLegOrders(idx))
         AB_Log(StringFormat("S%s %s stop hit - remaining pendings deleted", IntegerToString(id, 4, '0'), AB_DirText(dir)));
     }
   return(true);
  }

void CABTradeManager::DeleteAllPendings(const string why)
  {
   Snapshot();
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state) || HasFill(i))
         continue;
      if(CountOrd(i) <= 0)
         continue;
      if(DeleteLegOrders(i))
         Finish(i, AB_LEG_CANCELLED, why);
     }
  }

void CABTradeManager::CloseAllPositions(const string why)
  {
   Snapshot();
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state))
         continue;
      if(CountPos(i) <= 0 && CountOrd(i) <= 0)
         continue;
      bool ordersGone = DeleteLegOrders(i);
      bool positionsGone = CloseLegPositions(i, why);
      if(ordersGone && positionsGone)
         Finish(i, AB_LEG_CLOSED, why);
     }
  }

bool CABTradeManager::HasFilledDirection(const int dir) const
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      long type = PositionGetInteger(POSITION_TYPE);
      int pdir = (type == POSITION_TYPE_BUY) ? 1 : -1;
      if(pdir == dir)
         return(true);
     }
   return(false);
  }

bool CABTradeManager::HasWorkingDirection(const int dir) const
  {
   if(HasFilledDirection(dir))
      return(true);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != m_cfg.magic)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != m_symbol)
         continue;
      ENUM_ORDER_TYPE type = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      bool buy = (type == ORDER_TYPE_BUY_STOP || type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP_LIMIT);
      bool sell = (type == ORDER_TYPE_SELL_STOP || type == ORDER_TYPE_SELL_LIMIT || type == ORDER_TYPE_SELL_STOP_LIMIT);
      if((dir > 0 && buy) || (dir < 0 && sell))
         return(true);
     }
   return(false);
  }

string CABTradeManager::LegLine(const int i) const
  {
   if(i < 0 || i >= ArraySize(m_legs))
      return("");
   double lots = 0.0;
   int layers = 0;
   for(int k = 0; k < AB_LAYERS; k++)
     {
      lots += m_legs[i].lots[k];
      if(m_legs[i].layerOn[k])
         layers++;
     }
   return(StringFormat("S%s %s %-14s  %dL %.2f  SL %s  R %s  re %d",
                       IntegerToString(m_legs[i].id, 4, '0'), AB_DirText(m_legs[i].dir),
                       AB_LegStateText(m_legs[i].state), layers, lots,
                       DoubleToString(m_legs[i].curSL > 0.0 ? m_legs[i].curSL : m_legs[i].sl,
                                      (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       DoubleToString(m_legs[i].R, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       m_legs[i].rearms));
  }

int CABTradeManager::PendingLayers() const
  {
   return(ArraySize(m_ord));
  }

int CABTradeManager::OpenLayers() const
  {
   return(ArraySize(m_pos));
  }

double CABTradeManager::PendingLots() const
  {
   double s = 0.0;
   for(int i = 0; i < ArraySize(m_ord); i++)
      s += m_ord[i].volume;
   return(s);
  }

double CABTradeManager::OpenLots() const
  {
   double s = 0.0;
   for(int i = 0; i < ArraySize(m_pos); i++)
      s += m_pos[i].volume;
   return(s);
  }

double CABTradeManager::FloatingPL() const
  {
   double s = 0.0;
   for(int i = 0; i < ArraySize(m_pos); i++)
      s += m_pos[i].profit;
   return(s);
  }

int CABTradeManager::RearmsOf(const int dir) const
  {
   int n = 0;
   for(int i = 0; i < ArraySize(m_legs); i++)
      if(!AB_IsFinal(m_legs[i].state) && m_legs[i].dir == dir)
         n += m_legs[i].rearms;
   return(n);
  }

bool CABTradeManager::SideDistance(const int dir, const double bid, const double ask, const double atr,
                                   double &money, double &atrs, string &state) const
  {
   money = 0.0;
   atrs = 0.0;
   state = "-";
   for(int i = 0; i < ArraySize(m_legs); i++)
     {
      if(AB_IsFinal(m_legs[i].state) || m_legs[i].dir != dir)
         continue;
      state = AB_LegStateText(m_legs[i].state);
      double px = (dir > 0) ? ask : bid;
      money = (dir > 0) ? (m_legs[i].l1Entry - px) : (px - m_legs[i].l1Entry);
      atrs = (atr > 0.0) ? money / atr : 0.0;
      return(true);
     }
   return(false);
  }

#endif // SMCAB_TRADEMANAGER_MQH
