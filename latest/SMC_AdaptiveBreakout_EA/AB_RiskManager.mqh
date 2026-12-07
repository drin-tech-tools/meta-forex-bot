//+------------------------------------------------------------------+
//|                                               AB_RiskManager.mqh |
//|  Ladder math (weights 1:2:3:4:9, monotonic lots), margin, spread, |
//|  manual news windows, daily-loss and drawdown stops.              |
//|  The sizing functions are pure so the self-test can call them.    |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_RiskManager.mqh    |
//+------------------------------------------------------------------+
#ifndef SMCAB_RISKMANAGER_MQH
#define SMCAB_RISKMANAGER_MQH

#include <Trade/AccountInfo.mqh>
#include "AB_Utils.mqh"

struct SABRiskConfig
  {
   ulong             magic;
   ENUM_AB_LOT_MODE  lotMode;
   double            riskPercent;       // RISK_SCALED target, percent of equity
   double            maxRiskPercent;    // hard cap, percent of equity
   double            maxMarginPercent;  // share of free margin one signal may use
   double            maxDailyLossPct;   // 0 = off
   double            maxDrawdownPct;    // 0 = off
   bool              resetDrawdownLock;
   int               maxSpreadPoints;   // 0 = off
   bool              useNews;
   int               newsBlockMinutes;
   ENUM_AB_NEWS_TZ   newsTz;
   double            fixedLots[AB_LAYERS];
  };

//+------------------------------------------------------------------+
//| Pure volume / ladder helpers (no symbol calls).                   |
//+------------------------------------------------------------------+
//--- Round a volume DOWN to the step. Below the minimum returns 0.
double AB_FloorVolume(const double volume, const SABVolRules &vol)
  {
   double vstep = vol.vstep;
   double vmin  = vol.vmin;
   if(vstep <= 0.0)
      vstep = (vmin > 0.0) ? vmin : 0.01;
   if(vmin <= 0.0)
      vmin = vstep;
   if(volume <= 0.0)
      return(0.0);
   double v = MathFloor(volume / vstep + 1e-9) * vstep;
   if(vol.vmax > 0.0 && v > vol.vmax)
      v = MathFloor(vol.vmax / vstep + 1e-9) * vstep;
   v = NormalizeDouble(v, AB_VolumeDigits(vstep));
   if(v < vmin - 1e-9)
      return(0.0);
   return(v);
  }

//--- Force enabled layers into non-decreasing lot order by lowering earlier layers.
void AB_EnforceNonDecreasing(double &lots[], const bool &on[], const SABVolRules &vol)
  {
   int idx[AB_LAYERS];
   int n = 0;
   for(int i = 0; i < AB_LAYERS; i++)
      if(on[i])
        {
         idx[n] = i;
         n++;
        }
   for(int k = n - 2; k >= 0; k--)
     {
      int a = idx[k];
      int b = idx[k + 1];
      if(lots[a] > lots[b] + 1e-8)
         lots[a] = (lots[b] > 0.0) ? AB_FloorVolume(lots[b], vol) : 0.0;
     }
  }

double AB_LadderRisk(const double &lots[], const double &riskPerLot[])
  {
   double total = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
      total += lots[i] * riskPerLot[i];
   return(total);
  }

//+------------------------------------------------------------------+
//| RISK_SCALED: k = budget / Σ(w_i × riskPerLot_i), lot_i = w_i × k, |
//| floored to the volume step, then forced non-decreasing. budget    |
//| and cap are money (the caller applies equity and any reduction).  |
//+------------------------------------------------------------------+
bool AB_SizeScaled(const double budgetIn, const double cap, const double &w[], const double &riskPerLot[],
                   const bool &usable[], const SABVolRules &vol, double &lots[], double &riskMoney, string &why)
  {
   ArrayInitialize(lots, 0.0);
   riskMoney = 0.0;
   why = "";
   double budget = budgetIn;
   if(cap > 0.0 && budget > cap)
      budget = cap;
   if(budget <= 0.0 || cap <= 0.0)
     {
      why = "risk budget is zero";
      return(false);
     }

   bool   on[AB_LAYERS];
   double sumWR = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      on[i] = (usable[i] && w[i] > 0.0 && riskPerLot[i] > 0.0);
      if(on[i])
         sumWR += w[i] * riskPerLot[i];
     }
   if(sumWR <= 0.0)
     {
      why = "no layer can be sized";
      return(false);
     }

   double k = budget / sumWR;
   for(int i = 0; i < AB_LAYERS; i++)
      lots[i] = on[i] ? AB_FloorVolume(w[i] * k, vol) : 0.0;
   AB_EnforceNonDecreasing(lots, on, vol);

   for(int pass = 0; pass < 10; pass++)
     {
      double total = AB_LadderRisk(lots, riskPerLot);
      if(total <= cap + 1e-6)
         break;
      double factor = cap / total;
      for(int i = 0; i < AB_LAYERS; i++)
         lots[i] = on[i] ? AB_FloorVolume(lots[i] * factor, vol) : 0.0;
      AB_EnforceNonDecreasing(lots, on, vol);
     }

   riskMoney = AB_LadderRisk(lots, riskPerLot);
   if(riskMoney > 1e-8)
      return(true);

   //--- even the floored ladder is empty: one minimum lot on the cheapest layer, if it fits the cap
   int best = -1;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(!on[i])
         continue;
      if(best < 0 || riskPerLot[i] < riskPerLot[best])
         best = i;
     }
   if(best < 0)
     {
      why = "no layer can be sized";
      return(false);
     }
   double minLot  = AB_FloorVolume(vol.vmin > 0.0 ? vol.vmin : vol.vstep, vol);
   double minRisk = minLot * riskPerLot[best];
   if(minLot <= 0.0 || minRisk > cap + 1e-6)
     {
      why = StringFormat("even the minimum lot risks %.2f > cap %.2f", minRisk, cap);
      return(false);
     }
   lots[best] = minLot;
   riskMoney  = minRisk;
   return(true);
  }

//--- FIXED_LADDER: use the given lots, drop disabled layers, scale down (keeping order) to the cap.
bool AB_SizeFixed(const double &inLots[], const bool &usable[], const double &riskPerLot[],
                  const SABVolRules &vol, const double cap, double &lots[], double &riskMoney, string &why)
  {
   ArrayInitialize(lots, 0.0);
   riskMoney = 0.0;
   why = "";
   if(cap <= 0.0)
     {
      why = "risk cap is zero";
      return(false);
     }
   bool any = false;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(!usable[i] || inLots[i] <= 0.0 || riskPerLot[i] <= 0.0)
         continue;
      lots[i] = AB_FloorVolume(inLots[i], vol);
      if(lots[i] > 0.0)
         any = true;
     }
   if(!any)
     {
      why = "no layer can be sized";
      return(false);
     }
   for(int pass = 0; pass < 10; pass++)
     {
      double total = AB_LadderRisk(lots, riskPerLot);
      if(total <= cap + 1e-6)
         break;
      double factor = cap / total;
      for(int i = 0; i < AB_LAYERS; i++)
         if(lots[i] > 0.0)
            lots[i] = AB_FloorVolume(lots[i] * factor, vol);
     }
   riskMoney = AB_LadderRisk(lots, riskPerLot);
   if(riskMoney <= 1e-8)
     {
      why = StringFormat("lots scale below the minimum under the %.2f cap", cap);
      return(false);
     }
   if(riskMoney > cap + 1e-4)
     {
      why = StringFormat("combined risk %.2f is above the cap %.2f even at minimum lots", riskMoney, cap);
      ArrayInitialize(lots, 0.0);
      riskMoney = 0.0;
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| CABRiskManager - account guards and symbol-aware sizing.          |
//+------------------------------------------------------------------+
class CABRiskManager
  {
private:
   SABRiskConfig     m_cfg;
   string            m_symbol;
   CAccountInfo      m_acc;
   long              m_dayKey;
   double            m_dayStartEq;
   double            m_peakEq;
   double            m_drawdownPct;
   bool              m_dailyHit;
   bool              m_stopped;
   bool              m_justStopped;
   datetime          m_closedUntil;
   datetime          m_newsTimes[];

   string            GVName(const string field) const;
   bool              LoadDouble(const string field, double &value) const;
   void              SaveDouble(const string field, const double value) const;

public:
                     CABRiskManager();
   void              Init(const string symbol, const SABRiskConfig &cfg);
   void              SetNewsTimes(const datetime &times[]);
   void              Update(const datetime now);

   double            Equity() const { return(m_acc.Equity()); }
   double            DayStartEquity() const { return(m_dayStartEq); }
   double            DayPL() const { return(m_acc.Equity() - m_dayStartEq); }
   double            DailyLossPct() const;
   double            DrawdownPct() const { return(m_drawdownPct); }
   bool              DailyLimitHit() const { return(m_dailyHit); }
   bool              Stopped() const { return(m_stopped); }
   bool              TakeJustStopped();
   bool              SpreadOk() const;
   int               SpreadPoints() const;
   bool              NewsBlocked(const datetime now, datetime &eventTime) const;
   bool              IsMarketOpen(const datetime now) const;
   void              NoteMarketClosed(const datetime now);
   double            ReservedPendingMargin() const;

   double            LossPerLot(const double entry, const double sl) const;
   double            MoneyPerPriceUnit(const double lots) const;
   SABVolRules       VolumeRules() const;
   bool              CheckMargin(const int dir, const double vol, const double price, string &why) const;
   bool              Size(const int dir, const double &entries[], const bool &usable[], const double sl,
                          const bool reduced, const int counterLayers, const double counterFactor,
                          double &lots[], double &riskMoney, double &marginNeeded, string &why, ENUM_AB_SKIP &cat);
  };

CABRiskManager::CABRiskManager()
  {
   m_symbol       = _Symbol;
   m_dayKey       = -1;
   m_dayStartEq   = 0.0;
   m_peakEq       = 0.0;
   m_drawdownPct  = 0.0;
   m_dailyHit     = false;
   m_stopped      = false;
   m_justStopped  = false;
   m_closedUntil  = 0;
  }

string CABRiskManager::GVName(const string field) const
  {
   return(SMCAB_PREFIX + IntegerToString((long)m_cfg.magic) + "_" + m_symbol + "_" + field);
  }

bool CABRiskManager::LoadDouble(const string field, double &value) const
  {
   string name = GVName(field);
   if(!GlobalVariableCheck(name))
      return(false);
   value = GlobalVariableGet(name);
   return(true);
  }

void CABRiskManager::SaveDouble(const string field, const double value) const
  {
   GlobalVariableSet(GVName(field), value);
  }

void CABRiskManager::Init(const string symbol, const SABRiskConfig &cfg)
  {
   m_symbol = symbol;
   m_cfg    = cfg;
   double equity = m_acc.Equity();
   if(equity <= 0.0)
      equity = AccountInfoDouble(ACCOUNT_BALANCE);

   double savedStop = 0.0;
   if(LoadDouble("STOP", savedStop) && savedStop > 0.5 && !cfg.resetDrawdownLock)
      m_stopped = true;
   if(cfg.resetDrawdownLock)
     {
      m_stopped = false;
      SaveDouble("STOP", 0.0);
     }

   double peak = 0.0;
   if(!cfg.resetDrawdownLock && LoadDouble("PEAK", peak) && peak > equity)
      m_peakEq = peak;
   else
      m_peakEq = equity;
   SaveDouble("PEAK", m_peakEq);

   datetime now = AB_ServerNow();
   long day = (long)(now / 86400);
   double dayEq = 0.0;
   double dayKey = 0.0;
   if(LoadDouble("DAY", dayKey) && LoadDouble("DAYEQ", dayEq) && (long)dayKey == day && dayEq > 0.0)
      m_dayStartEq = dayEq;
   else
     {
      m_dayStartEq = equity;
      SaveDouble("DAY", (double)day);
      SaveDouble("DAYEQ", m_dayStartEq);
     }
   m_dayKey = day;
  }

void CABRiskManager::SetNewsTimes(const datetime &times[])
  {
   int n = ArraySize(times);
   ArrayResize(m_newsTimes, n);
   for(int i = 0; i < n; i++)
      m_newsTimes[i] = times[i];
  }

//--- Refresh the daily-loss and drawdown latches. Call once per pulse.
void CABRiskManager::Update(const datetime now)
  {
   double equity = m_acc.Equity();
   if(equity <= 0.0)
      return;
   long day = (long)(now / 86400);
   if(day != m_dayKey)
     {
      m_dayKey     = day;
      m_dayStartEq = equity;
      m_dailyHit   = false;
      SaveDouble("DAY", (double)day);
      SaveDouble("DAYEQ", m_dayStartEq);
     }
   if(equity > m_peakEq)
     {
      m_peakEq = equity;
      SaveDouble("PEAK", m_peakEq);
     }
   m_drawdownPct = MathMax(0.0, AB_SafeDiv(m_peakEq - equity, m_peakEq, 0.0) * 100.0);
   if(!m_stopped && m_cfg.maxDrawdownPct > 0.0 && m_drawdownPct >= m_cfg.maxDrawdownPct)
     {
      m_stopped     = true;
      m_justStopped = true;
      SaveDouble("STOP", 1.0);
     }
   if(m_cfg.maxDailyLossPct > 0.0 && m_dayStartEq > 0.0)
     {
      double loss = AB_SafeDiv(m_dayStartEq - equity, m_dayStartEq, 0.0) * 100.0;
      if(loss >= m_cfg.maxDailyLossPct)
         m_dailyHit = true;
     }
  }

double CABRiskManager::DailyLossPct() const
  {
   if(m_dayStartEq <= 0.0)
      return(0.0);
   return(MathMax(0.0, AB_SafeDiv(m_dayStartEq - m_acc.Equity(), m_dayStartEq, 0.0) * 100.0));
  }

bool CABRiskManager::TakeJustStopped()
  {
   bool v = m_justStopped;
   m_justStopped = false;
   return(v);
  }

int CABRiskManager::SpreadPoints() const
  {
   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
   double pt  = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   if(pt <= 0.0 || ask < bid)
      return(0);
   return((int)MathRound((ask - bid) / pt));
  }

bool CABRiskManager::SpreadOk() const
  {
   if(m_cfg.maxSpreadPoints <= 0)
      return(true);
   return(SpreadPoints() <= m_cfg.maxSpreadPoints);
  }

bool CABRiskManager::NewsBlocked(const datetime now, datetime &eventTime) const
  {
   eventTime = 0;
   if(!m_cfg.useNews || m_cfg.newsBlockMinutes < 0)
      return(false);
   long window = (long)m_cfg.newsBlockMinutes * 60;
   for(int i = 0; i < ArraySize(m_newsTimes); i++)
     {
      long delta = (long)now - (long)m_newsTimes[i];
      if(delta < 0)
         delta = -delta;
      if(delta <= window)
        {
         eventTime = m_newsTimes[i];
         return(true);
        }
     }
   return(false);
  }

//--- New orders are refused when the terminal, the EA or the symbol is not fully tradable.
void CABRiskManager::NoteMarketClosed(const datetime now)
  {
   datetime until = (datetime)((long)now + 3600);
   if(until > m_closedUntil)
      m_closedUntil = until;
  }

bool CABRiskManager::IsMarketOpen(const datetime now) const
  {
   if(m_closedUntil > 0 && now < m_closedUntil)
      return(false);
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && !AB_IsTester())
      return(false);
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED) && !AB_IsTester())
      return(false);
   long mode = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_MODE);
   if(mode == SYMBOL_TRADE_MODE_DISABLED || mode == SYMBOL_TRADE_MODE_CLOSEONLY)
      return(false);
   MqlDateTime dt;
   TimeToStruct(now, dt);
   int minute = dt.hour * 60 + dt.min;
   bool listed = false;
   for(uint s = 0; s < 8; s++)
     {
      datetime from = 0, to = 0;
      if(!SymbolInfoSessionTrade(m_symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, s, from, to))
         break;
      listed = true;
      int a = (int)(((long)from) % 86400) / 60;
      int b = (int)(((long)to) % 86400) / 60;
      if(b <= a)
         b = 24 * 60;
      if(minute >= a && minute < b)
         return(true);
     }
   if(listed)
      return(false);
   if(dt.day_of_week == 6)
      return(false);
   if(dt.day_of_week == 0 && dt.hour < 22)
      return(false);
   return(true);
  }

//--- Margin a pending order will need once it fills. Many brokers do not reserve it yet.
double CABRiskManager::ReservedPendingMargin() const
  {
   double sum = 0.0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      ENUM_ORDER_TYPE type = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      bool buy = (type == ORDER_TYPE_BUY_STOP || type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP_LIMIT);
      bool sell = (type == ORDER_TYPE_SELL_STOP || type == ORDER_TYPE_SELL_LIMIT || type == ORDER_TYPE_SELL_STOP_LIMIT);
      if(!buy && !sell)
         continue;
      double m = 0.0;
      if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, OrderGetString(ORDER_SYMBOL),
                         OrderGetDouble(ORDER_VOLUME_CURRENT), OrderGetDouble(ORDER_PRICE_OPEN), m))
         sum += m;
     }
   return(sum);
  }

double CABRiskManager::LossPerLot(const double entry, const double sl) const
  {
   double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0)
      return(0.0);
   return(MathAbs(entry - sl) / tickSize * tickValue);
  }

double CABRiskManager::MoneyPerPriceUnit(const double lots) const
  {
   double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
   return(AB_SafeDiv(tickValue, tickSize, 0.0) * lots);
  }

SABVolRules CABRiskManager::VolumeRules() const
  {
   SABVolRules vol;
   vol.vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   vol.vmax  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
   vol.vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
   if(vol.vstep <= 0.0)
      vol.vstep = (vol.vmin > 0.0) ? vol.vmin : 0.01;
   if(vol.vmin <= 0.0)
      vol.vmin = vol.vstep;
   return(vol);
  }

bool CABRiskManager::CheckMargin(const int dir, const double vol, const double price, string &why) const
  {
   why = "";
   double need = 0.0;
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!OrderCalcMargin(type, m_symbol, vol, price, need))
     {
      why = "OrderCalcMargin failed";
      return(false);
     }
   double free = AccountInfoDouble(ACCOUNT_MARGIN_FREE) - ReservedPendingMargin();
   if(free < 0.0)
      free = 0.0;
   double cap  = free * m_cfg.maxMarginPercent / 100.0;
   if(need > cap + 1e-6)
     {
      why = StringFormat("margin %.2f exceeds %.0f%% of free margin %.2f", need, m_cfg.maxMarginPercent, free);
      return(false);
     }
   return(true);
  }

//--- Size one side. `reduced` keeps only the first counterLayers and scales the budget.
bool CABRiskManager::Size(const int dir, const double &entries[], const bool &usable[], const double sl,
                          const bool reduced, const int counterLayers, const double counterFactor,
                          double &lots[], double &riskMoney, double &marginNeeded, string &why, ENUM_AB_SKIP &cat)
  {
   ArrayInitialize(lots, 0.0);
   riskMoney    = 0.0;
   marginNeeded = 0.0;
   why          = "";
   cat          = AB_SKIP_RISK;

   double equity = m_acc.Equity();
   if(equity <= 0.0)
     {
      why = "equity is zero";
      return(false);
     }
   SABVolRules vol = VolumeRules();
   double rpl[AB_LAYERS];
   bool   use[AB_LAYERS];
   ArrayInitialize(rpl, 0.0);
   int layers = reduced ? MathMax(1, MathMin(AB_LAYERS, counterLayers)) : AB_LAYERS;
   double factor = 1.0;
   if(reduced)
     {
      factor = counterFactor;
      if(factor < 0.05)
         factor = 0.05;
      if(factor > 1.0)
         factor = 1.0;
     }
   for(int i = 0; i < AB_LAYERS; i++)
     {
      use[i] = (i < layers && usable[i]);
      if(!use[i])
         continue;
      rpl[i] = LossPerLot(entries[i], sl);
      if(rpl[i] <= 0.0)
        {
         why = "cannot value the stop distance (tick value unavailable)";
         cat = AB_SKIP_BROKER;
         return(false);
        }
     }

   double cap = equity * m_cfg.maxRiskPercent / 100.0 * factor;
   bool ok = false;
   if(m_cfg.lotMode == LOTM_RISK_SCALED)
     {
      double w[AB_LAYERS];
      for(int i = 0; i < AB_LAYERS; i++)
         w[i] = AB_LayerWeight(i);
      double budget = equity * m_cfg.riskPercent / 100.0 * factor;
      ok = AB_SizeScaled(budget, cap, w, rpl, use, vol, lots, riskMoney, why);
     }
   else
     {
      double inLots[AB_LAYERS];
      for(int i = 0; i < AB_LAYERS; i++)
         inLots[i] = m_cfg.fixedLots[i] * factor;
      ok = AB_SizeFixed(inLots, use, rpl, vol, cap, lots, riskMoney, why);
     }
   if(!ok)
      return(false);

   //--- scale down until the combined margin fits the free-margin share
   for(int pass = 0; pass < 12; pass++)
     {
      marginNeeded = 0.0;
      for(int i = 0; i < AB_LAYERS; i++)
        {
         if(lots[i] <= 0.0)
            continue;
         double m = 0.0;
         ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
         if(!OrderCalcMargin(type, m_symbol, lots[i], entries[i], m))
           {
            why = "OrderCalcMargin failed";
            cat = AB_SKIP_MARGIN;
            return(false);
           }
         marginNeeded += m;
        }
      double free = AccountInfoDouble(ACCOUNT_MARGIN_FREE) - ReservedPendingMargin();
      if(free < 0.0)
         free = 0.0;
      double mcap = free * m_cfg.maxMarginPercent / 100.0;
      if(marginNeeded <= mcap + 1e-6)
         break;
      double factorM = AB_SafeDiv(mcap, marginNeeded, 0.0) * 0.98;
      if(factorM <= 0.0)
        {
         why = "no free margin";
         cat = AB_SKIP_MARGIN;
         ArrayInitialize(lots, 0.0);
         return(false);
        }
      bool still = false;
      for(int i = 0; i < AB_LAYERS; i++)
        {
         if(lots[i] > 0.0)
            lots[i] = AB_FloorVolume(lots[i] * factorM, vol);
         if(lots[i] > 0.0)
            still = true;
        }
      if(!still)
        {
         why = "margin too small for the minimum lot";
         cat = AB_SKIP_MARGIN;
         return(false);
        }
      riskMoney = AB_LadderRisk(lots, rpl);
     }
   double freeEnd = AccountInfoDouble(ACCOUNT_MARGIN_FREE) - ReservedPendingMargin();
   if(freeEnd < 0.0)
      freeEnd = 0.0;
   double capEnd  = freeEnd * m_cfg.maxMarginPercent / 100.0;
   if(marginNeeded > capEnd + 1e-6)
     {
      why = "margin still above the cap after scaling";
      cat = AB_SKIP_MARGIN;
      return(false);
     }
   return(true);
  }

#endif // SMCAB_RISKMANAGER_MQH
