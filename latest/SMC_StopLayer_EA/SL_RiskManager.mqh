//+------------------------------------------------------------------+
//|                                               SL_RiskManager.mqh |
//|  5-layer lot sizing (FIXED_LADDER / RISK_SCALED_LADDER),          |
//|  combined-risk cap with proportional scale-down, margin checks,   |
//|  daily loss / max drawdown protection, spread and news filters,   |
//|  market-open and permission checks.                               |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_RiskManager.mqh           |
//+------------------------------------------------------------------+
#ifndef SMCSL_RISKMANAGER_MQH
#define SMCSL_RISKMANAGER_MQH

#include <Trade/SymbolInfo.mqh>
#include <Trade/AccountInfo.mqh>
#include "SL_Utils.mqh"

struct SSLRiskConfig
  {
   ulong             magic;
   ENUM_SL_LOT_MODE  lotMode;
   double            lots[SL_LAYERS];        // ladder lots (also the ratio in RISK_SCALED mode)
   double            riskPercent;            // RISK_SCALED target: combined loss at SL (% equity)
   double            maxRiskPercent;         // hard cap: combined loss at SL (% equity)
   double            maxMarginUsePercent;    // max share of free margin one signal may need
   double            maxDailyLossPercent;    // 0 = off
   double            maxDrawdownPercent;     // 0 = off
   bool              resetDrawdownLock;      // clear a saved drawdown stop at start-up
   int               maxSpreadPoints;        // 0 = off
   bool              useNewsFilter;
   int               newsBlockMinutes;
  };

//+------------------------------------------------------------------+
//| CSLRiskManager                                                    |
//+------------------------------------------------------------------+
class CSLRiskManager
  {
private:
   SSLRiskConfig     m_cfg;
   string            m_symbol;
   CSymbolInfo       m_si;
   CAccountInfo      m_acc;
   string            m_gv;            // global-variable name prefix
   bool              m_persist;       // false in the tester (no restarts there)

   long              m_dayKey;
   double            m_dayStartEq;
   double            m_peakEq;
   double            m_dailyLossPct;
   double            m_drawdownPct;
   bool              m_dailyHit;
   bool              m_stopped;
   bool              m_justStopped;
   datetime          m_news[];

   void              SaveDouble(const string field, const double value) const;
   bool              LoadDouble(const string field, double &value) const;
   double            TotalRisk(const double &lots[], const double &lossPerLot[]) const;
   bool              AnyLot(const double &lots[]) const;
   bool              DropLargest(double &lots[], const double &weight[]) const;
   double            OpenVolumeOnSymbol() const;
   bool              MarginFor(const int dir, const double &lots[], const double &entries[], double &needed) const;

public:
                     CSLRiskManager();
   bool              Init(const string symbol, const SSLRiskConfig &cfg);
   void              SetNewsTimes(const datetime &serverTimes[]);

   //--- volumes and money
   double            NormalizeVolume(const double volume) const;
   double            LossPerLot(const double entry, const double sl) const;
   double            MoneyPerPriceUnit(const double lots) const;
   bool              SizeLadder(const int dir, const double &entries[], const bool &usable[], const double sl,
                                const double budgetFraction, double &lots[], double &riskMoney,
                                double &marginNeeded, string &why, ENUM_SL_SKIP &cat);
   bool              CheckMargin(const int dir, const double volume, const double price, string &why);

   //--- account protection
   void              Update(const datetime now);
   bool              DailyLimitHit() const { return(m_dailyHit); }
   bool              Stopped() const { return(m_stopped); }
   bool              TakeJustStopped();
   double            DailyLossPct() const { return(m_dailyLossPct); }
   double            DrawdownPct() const { return(m_drawdownPct); }
   double            DayStartEquity() const { return(m_dayStartEq); }
   double            DayPL();

   //--- filters
   int               SpreadPoints();
   bool              SpreadOk();
   bool              NewsBlocked(const datetime now, datetime &eventTime) const;
   bool              IsMarketOpen(const datetime now) const;
   bool              TradingPermitted(string &why) const;
   bool              DirectionAllowed(const int dir) const;
  };

//+------------------------------------------------------------------+
CSLRiskManager::CSLRiskManager()
  {
   m_symbol       = _Symbol;
   m_gv           = "";
   m_persist      = false;
   m_dayKey       = -1;
   m_dayStartEq   = 0.0;
   m_peakEq       = 0.0;
   m_dailyLossPct = 0.0;
   m_drawdownPct  = 0.0;
   m_dailyHit     = false;
   m_stopped      = false;
   m_justStopped  = false;
  }

//+------------------------------------------------------------------+
//| Load the persisted day / peak / stop state (live only).           |
//+------------------------------------------------------------------+
bool CSLRiskManager::Init(const string symbol, const SSLRiskConfig &cfg)
  {
   m_symbol  = symbol;
   m_cfg     = cfg;
   m_persist = !SL_IsTester();
   m_gv      = SMCSL_PREFIX + IntegerToString((long)cfg.magic) + "_" + symbol + "_";
   if(!m_si.Name(symbol))
      return(false);

   double equity = m_acc.Equity();
   m_dayKey      = (long)(SL_ServerNow() / 86400);
   m_dayStartEq  = equity;
   m_peakEq      = equity;
   m_stopped     = false;

   if(m_persist)
     {
      double v = 0.0;
      if(LoadDouble("DAY", v) && (long)v == m_dayKey && LoadDouble("DAYEQ", v) && v > 0.0)
         m_dayStartEq = v;
      if(LoadDouble("PEAK", v) && v > m_peakEq)
         m_peakEq = v;
      if(LoadDouble("STOP", v) && v > 0.5)
         m_stopped = true;
      if(m_cfg.resetDrawdownLock)
        {
         m_stopped = false;
         m_peakEq  = equity;
         SaveDouble("STOP", 0.0);
         SL_Log("Drawdown lock reset by input; peak equity reset to " + DoubleToString(equity, 2));
        }
      SaveDouble("DAY", (double)m_dayKey);
      SaveDouble("DAYEQ", m_dayStartEq);
      SaveDouble("PEAK", m_peakEq);
     }
   if(m_stopped)
      SL_Log("EA is STOPPED (max drawdown was reached earlier). Set ResetDrawdownLock=true to resume.");
   Update(SL_ServerNow());
   return(true);
  }

void CSLRiskManager::SetNewsTimes(const datetime &serverTimes[])
  {
   ArrayResize(m_news, ArraySize(serverTimes));
   for(int i = 0; i < ArraySize(serverTimes); i++)
      m_news[i] = serverTimes[i];
  }

void CSLRiskManager::SaveDouble(const string field, const double value) const
  {
   if(m_persist)
      GlobalVariableSet(m_gv + field, value);
  }

bool CSLRiskManager::LoadDouble(const string field, double &value) const
  {
   if(!m_persist || !GlobalVariableCheck(m_gv + field))
      return(false);
   value = GlobalVariableGet(m_gv + field);
   return(true);
  }

//+------------------------------------------------------------------+
//| Round DOWN to the volume step and clamp to the broker maximum.    |
//| Returns 0 when the result is below the broker minimum.            |
//+------------------------------------------------------------------+
double CSLRiskManager::NormalizeVolume(const double volume) const
  {
   double vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
   double vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
   if(vstep <= 0.0)
      vstep = (vmin > 0.0) ? vmin : 0.01;
   if(vmin <= 0.0)
      vmin = vstep;                       // some symbols report no minimum: one step is the smallest order
   if(volume <= 0.0)
      return(0.0);
   double v = MathFloor(volume / vstep + 1e-7) * vstep;
   if(vmax > 0.0 && v > vmax)
      v = MathFloor(vmax / vstep + 1e-7) * vstep;
   v = NormalizeDouble(v, SL_VolumeDigits(vstep));
   if(v < vmin - 1e-9)
      return(0.0);
   return(v);
  }

//+------------------------------------------------------------------+
//| Account-currency loss of 1.0 lot moving from entry to sl:         |
//|   |entry - sl| / TICK_SIZE x TICK_VALUE                           |
//+------------------------------------------------------------------+
double CSLRiskManager::LossPerLot(const double entry, const double sl) const
  {
   double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0)
      return(0.0);
   return(MathAbs(entry - sl) / tickSize * tickValue);
  }

//+------------------------------------------------------------------+
//| Account money gained/lost when price moves by 1.0 with 'lots'.    |
//+------------------------------------------------------------------+
double CSLRiskManager::MoneyPerPriceUnit(const double lots) const
  {
   double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
   return(SL_SafeDiv(tickValue, tickSize, 0.0) * lots);
  }

double CSLRiskManager::TotalRisk(const double &lots[], const double &lossPerLot[]) const
  {
   double total = 0.0;
   for(int i = 0; i < SL_LAYERS; i++)
      total += lots[i] * lossPerLot[i];
   return(total);
  }

bool CSLRiskManager::AnyLot(const double &lots[]) const
  {
   for(int i = 0; i < SL_LAYERS; i++)
      if(lots[i] > 0.0)
         return(true);
   return(false);
  }

//+------------------------------------------------------------------+
//| Zero the layer with the largest lots x weight (risk or margin).   |
//| Returns false when only one layer is left.                        |
//+------------------------------------------------------------------+
bool CSLRiskManager::DropLargest(double &lots[], const double &weight[]) const
  {
   int nonZero = 0;
   int idx     = -1;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(lots[i] <= 0.0)
         continue;
      nonZero++;
      if(idx < 0 || lots[i] * weight[i] >= lots[idx] * weight[idx])
         idx = i;
     }
   if(nonZero <= 1 || idx < 0)
      return(false);
   lots[idx] = 0.0;
   return(true);
  }

//+------------------------------------------------------------------+
//| Volume of ALL positions + pending orders on this symbol (manual   |
//| and other EAs too, because SYMBOL_VOLUME_LIMIT counts everything).|
//+------------------------------------------------------------------+
double CSLRiskManager::OpenVolumeOnSymbol() const
  {
   double vol = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetString(POSITION_SYMBOL) == m_symbol)
         vol += PositionGetDouble(POSITION_VOLUME);
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket > 0 && OrderGetString(ORDER_SYMBOL) == m_symbol)
         vol += OrderGetDouble(ORDER_VOLUME_CURRENT);
     }
   return(vol);
  }

//+------------------------------------------------------------------+
//| Margin of all non-zero layers together (OrderCalcMargin).         |
//+------------------------------------------------------------------+
bool CSLRiskManager::MarginFor(const int dir, const double &lots[], const double &entries[], double &needed) const
  {
   needed = 0.0;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(lots[i] <= 0.0)
         continue;
      double m = 0.0;
      if(!OrderCalcMargin(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, m_symbol, lots[i], entries[i], m))
         return(false);
      needed += m;
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Size the 5 layers of one side.                                    |
//|  entries[i]   : entry price of layer i                            |
//|  usable[i]    : false = layer disabled / not placeable            |
//|  budgetFraction: 1.0 normally, 0.5 when both sides may fill       |
//| Steps: base lots -> scale down proportionally to the risk cap ->  |
//| round down to the volume step -> fall back to the minimum lot on  |
//| the cheapest layer -> scale down to fit free margin -> respect    |
//| SYMBOL_VOLUME_LIMIT.                                              |
//+------------------------------------------------------------------+
bool CSLRiskManager::SizeLadder(const int dir, const double &entries[], const bool &usable[], const double sl,
                                const double budgetFraction, double &lots[], double &riskMoney,
                                double &marginNeeded, string &why, ENUM_SL_SKIP &cat)
  {
   ArrayInitialize(lots, 0.0);
   riskMoney    = 0.0;
   marginNeeded = 0.0;
   why          = "";
   cat          = SKIP_RISK_CAP;
   string cur   = AccountInfoString(ACCOUNT_CURRENCY);

   double equity = m_acc.Equity();
   if(equity <= 0.0)
     {
      why = "equity is zero";
      return(false);
     }
   double fraction = MathMax(0.01, MathMin(1.0, budgetFraction));
   double cap      = equity * m_cfg.maxRiskPercent / 100.0 * fraction;

   //--- loss per 1.0 lot for every usable layer
   double lossPerLot[SL_LAYERS];
   ArrayInitialize(lossPerLot, 0.0);
   int usableCount = 0;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(!usable[i] || m_cfg.lots[i] <= 0.0)
         continue;
      lossPerLot[i] = LossPerLot(entries[i], sl);
      if(lossPerLot[i] <= 0.0)
        {
         why = "cannot value the stop distance (tick value / tick size unavailable)";
         cat = SKIP_BROKER;
         return(false);
        }
      usableCount++;
     }
   if(usableCount == 0)
     {
      why = "no layer can be placed";
      cat = SKIP_LEVEL;
      return(false);
     }

   //--- 1) base lots (not yet rounded)
   double raw[SL_LAYERS];
   ArrayInitialize(raw, 0.0);
   if(m_cfg.lotMode == LOTM_FIXED_LADDER)
     {
      for(int i = 0; i < SL_LAYERS; i++)
         if(lossPerLot[i] > 0.0)
            raw[i] = m_cfg.lots[i];
     }
   else
     {
      //--- RISK_SCALED: lots[i] = ratio[i] x u with sum(lots[i] x lossPerLot[i]) = target
      double target = equity * MathMin(m_cfg.riskPercent, m_cfg.maxRiskPercent) / 100.0 * fraction;
      double denom  = 0.0;
      for(int i = 0; i < SL_LAYERS; i++)
         if(lossPerLot[i] > 0.0)
            denom += m_cfg.lots[i] * lossPerLot[i];
      double u = SL_SafeDiv(target, denom, 0.0);
      for(int i = 0; i < SL_LAYERS; i++)
         if(lossPerLot[i] > 0.0)
            raw[i] = m_cfg.lots[i] * u;
     }

   //--- 2) combined risk above the cap: scale the whole ladder down (ratio kept)
   double rawRisk = TotalRisk(raw, lossPerLot);
   if(rawRisk > cap)
     {
      double f = SL_SafeDiv(cap, rawRisk, 0.0);
      for(int i = 0; i < SL_LAYERS; i++)
         raw[i] *= f;
      SL_LogV(StringFormat("Ladder risk %.2f %s > cap %.2f %s: scaled to %.1f%%", rawRisk, cur, cap, cur, f * 100.0));
     }

   //--- 3) round down to the volume step (layers below the broker minimum drop out)
   for(int i = 0; i < SL_LAYERS; i++)
      lots[i] = NormalizeVolume(raw[i]);

   //--- 4) nothing left: try the minimum lot on the cheapest usable layer
   if(!AnyLot(lots))
     {
      int    best    = -1;
      for(int i = 0; i < SL_LAYERS; i++)
         if(lossPerLot[i] > 0.0 && (best < 0 || lossPerLot[i] < lossPerLot[best]))
            best = i;
      double minLot  = NormalizeVolume(MathMax(SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN),
                                               SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP)));
      double minRisk = (best >= 0) ? minLot * lossPerLot[best] : 0.0;
      if(best < 0 || minLot <= 0.0 || minRisk > cap + 1e-9)
        {
         why = StringFormat("even the minimum lot risks %.2f %s > cap %.2f %s (%.1f%% of equity) - signal skipped",
                            minRisk, cur, cap, cur, m_cfg.maxRiskPercent * fraction);
         ArrayInitialize(lots, 0.0);
         return(false);
        }
      lots[best] = minLot;
      SL_LogV(StringFormat("Ladder too small for the volume step: using the minimum lot %.2f on layer %d (risk %.2f %s)",
                           minLot, best + 1, minRisk, cur));
     }

   //--- safety net: rounding can never push the total above the cap, but check anyway
   while(TotalRisk(lots, lossPerLot) > cap + 1e-9)
     {
      if(!DropLargest(lots, lossPerLot))
        {
         why = "combined risk above the cap after rounding";
         ArrayInitialize(lots, 0.0);
         return(false);
        }
     }

   //--- 5) margin: all layers of this side together must fit
   cat = SKIP_MARGIN;
   double allowed = m_acc.FreeMargin() * m_cfg.maxMarginUsePercent / 100.0 * fraction;
   bool   fits    = false;
   for(int iter = 0; iter < 20 && !fits; iter++)
     {
      double needed = 0.0;
      if(!MarginFor(dir, lots, entries, needed))
        {
         why = "OrderCalcMargin failed, error " + IntegerToString(GetLastError());
         cat = SKIP_BROKER;
         ArrayInitialize(lots, 0.0);
         return(false);
        }
      marginNeeded = needed;
      if(needed <= allowed)
        {
         fits = true;
         break;
        }
      //--- scale every layer by the same factor (ratio kept where the volume step allows)
      double f = SL_SafeDiv(allowed, needed, 0.0) * 0.999;
      double scaled[SL_LAYERS];
      for(int i = 0; i < SL_LAYERS; i++)
         scaled[i] = NormalizeVolume(lots[i] * f);
      if(!AnyLot(scaled))
        {
         why = StringFormat("not enough free margin (need %.2f, allowed %.2f %s)", needed, allowed, cur);
         ArrayInitialize(lots, 0.0);
         return(false);
        }
      for(int i = 0; i < SL_LAYERS; i++)
         lots[i] = scaled[i];
     }
   if(!fits)
     {
      why = "could not fit the ladder into free margin";
      ArrayInitialize(lots, 0.0);
      return(false);
     }

   //--- 6) broker limit on total volume per symbol
   double limit = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_LIMIT);
   if(limit > 0.0)
     {
      double open = OpenVolumeOnSymbol();
      double ones[SL_LAYERS];
      ArrayInitialize(ones, 1.0);
      while(true)
        {
         double sum = 0.0;
         for(int i = 0; i < SL_LAYERS; i++)
            sum += lots[i];
         if(open + sum <= limit + 1e-9)
            break;
         if(!DropLargest(lots, ones))
           {
            why = "SYMBOL_VOLUME_LIMIT reached";
            cat = SKIP_BROKER;
            ArrayInitialize(lots, 0.0);
            return(false);
           }
        }
      if(!MarginFor(dir, lots, entries, marginNeeded))
         marginNeeded = 0.0;
     }

   riskMoney = TotalRisk(lots, lossPerLot);
   return(AnyLot(lots));
  }

//+------------------------------------------------------------------+
//| Free-margin check for one order (called before every send).       |
//+------------------------------------------------------------------+
bool CSLRiskManager::CheckMargin(const int dir, const double volume, const double price, string &why)
  {
   double m = 0.0;
   if(!OrderCalcMargin(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, m_symbol, volume, price, m))
     {
      why = "OrderCalcMargin failed, error " + IntegerToString(GetLastError());
      return(false);
     }
   if(m > m_acc.FreeMargin())
     {
      why = StringFormat("not enough money: margin %.2f > free margin %.2f", m, m_acc.FreeMargin());
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Daily loss and max drawdown bookkeeping. Call every tick.         |
//+------------------------------------------------------------------+
void CSLRiskManager::Update(const datetime now)
  {
   double equity = m_acc.Equity();
   long   day    = (long)(now / 86400);
   if(day != m_dayKey)
     {
      m_dayKey     = day;
      m_dayStartEq = equity;
      SaveDouble("DAY", (double)m_dayKey);
      SaveDouble("DAYEQ", m_dayStartEq);
     }
   if(equity > m_peakEq)
     {
      m_peakEq = equity;
      SaveDouble("PEAK", m_peakEq);
     }
   m_dailyLossPct = MathMax(0.0, SL_SafeDiv(m_dayStartEq - equity, m_dayStartEq, 0.0) * 100.0);
   m_drawdownPct  = MathMax(0.0, SL_SafeDiv(m_peakEq - equity, m_peakEq, 0.0) * 100.0);
   m_dailyHit     = (m_cfg.maxDailyLossPercent > 0.0 && m_dailyLossPct >= m_cfg.maxDailyLossPercent);

   if(!m_stopped && m_cfg.maxDrawdownPercent > 0.0 && m_drawdownPct >= m_cfg.maxDrawdownPercent)
     {
      m_stopped     = true;
      m_justStopped = true;
      SaveDouble("STOP", 1.0);
     }
  }

//--- True exactly once, right after the drawdown stop triggers.
bool CSLRiskManager::TakeJustStopped()
  {
   bool v = m_justStopped;
   m_justStopped = false;
   return(v);
  }

double CSLRiskManager::DayPL()
  {
   return(m_acc.Equity() - m_dayStartEq);
  }

//+------------------------------------------------------------------+
int CSLRiskManager::SpreadPoints()
  {
   if(!m_si.RefreshRates() || m_si.Point() <= 0.0)
      return(0);
   return((int)MathRound((m_si.Ask() - m_si.Bid()) / m_si.Point()));
  }

bool CSLRiskManager::SpreadOk()
  {
   if(m_cfg.maxSpreadPoints <= 0)
      return(true);
   return(SpreadPoints() <= m_cfg.maxSpreadPoints);
  }

//+------------------------------------------------------------------+
//| Inside +/- N minutes of a listed news time?                       |
//+------------------------------------------------------------------+
bool CSLRiskManager::NewsBlocked(const datetime now, datetime &eventTime) const
  {
   eventTime = 0;
   if(!m_cfg.useNewsFilter || m_cfg.newsBlockMinutes <= 0)
      return(false);
   long window = (long)m_cfg.newsBlockMinutes * 60;
   for(int i = 0; i < ArraySize(m_news); i++)
     {
      long diff = (long)now - (long)m_news[i];
      if(diff >= -window && diff <= window)
        {
         eventTime = m_news[i];
         return(true);
        }
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Is the symbol's trade session open right now (server time)?       |
//+------------------------------------------------------------------+
bool CSLRiskManager::IsMarketOpen(const datetime now) const
  {
   MqlDateTime dt;
   TimeToStruct(now, dt);
   int secs = dt.hour * 3600 + dt.min * 60 + dt.sec;
   datetime from = 0, to = 0;
   for(uint s = 0; s < 16; s++)
     {
      if(!SymbolInfoSessionTrade(m_symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, s, from, to))
         break;
      int f = (int)from;
      int t = (int)to;
      if(f <= t)
        {
         if(secs >= f && secs < t)
            return(true);
        }
      else
         if(secs >= f || secs < t)
            return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Terminal / EA / account permissions and symbol trade mode.        |
//+------------------------------------------------------------------+
bool CSLRiskManager::TradingPermitted(string &why) const
  {
   if(!SL_IsTester() && !TerminalInfoInteger(TERMINAL_CONNECTED))
     {
      why = "terminal not connected";
      return(false);
     }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
     {
      why = "Algo Trading is disabled in the terminal";
      return(false);
     }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
     {
      why = "'Allow Algo Trading' is off in the EA properties";
      return(false);
     }
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) || !AccountInfoInteger(ACCOUNT_TRADE_EXPERT))
     {
      why = "trading not allowed for this account";
      return(false);
     }
   ENUM_SYMBOL_TRADE_MODE mode = (ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_MODE);
   if(mode == SYMBOL_TRADE_MODE_DISABLED || mode == SYMBOL_TRADE_MODE_CLOSEONLY)
     {
      why = "symbol trading disabled / close-only";
      return(false);
     }
   return(true);
  }

bool CSLRiskManager::DirectionAllowed(const int dir) const
  {
   ENUM_SYMBOL_TRADE_MODE mode = (ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_MODE);
   if(dir > 0 && mode == SYMBOL_TRADE_MODE_SHORTONLY)
      return(false);
   if(dir < 0 && mode == SYMBOL_TRADE_MODE_LONGONLY)
      return(false);
   return(true);
  }

#endif // SMCSL_RISKMANAGER_MQH
