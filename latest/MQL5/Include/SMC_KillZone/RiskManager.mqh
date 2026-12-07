//+------------------------------------------------------------------+
//|                                                  RiskManager.mqh |
//|  Lot sizing for the 3 layers, combined-risk cap, margin checks,  |
//|  daily loss / max drawdown protection, spread, Friday and news    |
//|  filters, market-open and permission checks.                      |
//|  Install path: MQL5/Include/SMC_KillZone/RiskManager.mqh          |
//+------------------------------------------------------------------+
#ifndef SMCKZ_RISKMANAGER_MQH
#define SMCKZ_RISKMANAGER_MQH

#include <Trade/SymbolInfo.mqh>
#include <Trade/AccountInfo.mqh>
#include <SMC_KillZone/Common.mqh>

struct SRiskConfig
  {
   ulong             magic;
   ENUM_LOT_MODE     lotMode;
   double            lots[SMCKZ_LAYERS];     // ladder lots (also the ratio in RISK_PERCENT mode)
   bool              layerOn[SMCKZ_LAYERS];
   double            riskPercent;            // target risk per setup in RISK_PERCENT mode
   double            maxRiskPercent;         // hard cap per setup (all layers combined)
   double            maxDailyLossPercent;    // 0 = off
   double            maxDrawdownPercent;     // 0 = off
   bool              resetDrawdownLock;      // clear a saved drawdown stop on start-up
   int               maxSpreadPoints;        // 0 = off
   bool              useFridayFilter;
   int               fridayCutoffHour;       // server hour: no new setups from this hour on Friday
   bool              closePendingsWeekend;
   int               fridayPendingsHour;     // server hour: delete pendings from this hour on Friday
   bool              useNewsFilter;
   int               newsBlockMinutes;
  };

//+------------------------------------------------------------------+
//| CRiskManager                                                      |
//+------------------------------------------------------------------+
class CRiskManager
  {
private:
   SRiskConfig       m_cfg;
   string            m_symbol;
   CSymbolInfo       m_si;
   CAccountInfo      m_acc;
   string            m_gv;            // global-variable name prefix
   bool              m_persist;       // false in the tester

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
   bool              DropLargest(double &lots[]) const;
   double            OpenVolumeOnSymbol() const;

public:
                     CRiskManager();
   bool              Init(const string symbol, const SRiskConfig &cfg);
   void              SetNewsTimes(const datetime &serverTimes[]);

   //--- volumes and money
   double            NormalizeVolume(const double volume) const;
   double            LossPerLot(const double entry, const double sl) const;
   bool              SizeLayers(const int dir, const double &entries[], const bool &wanted[], const double sl,
                                double &lots[], double &riskMoney, string &why);
   bool              CheckMargin(const int dir, const double volume, const double price, string &why) const;

   //--- account protection
   void              Update(const datetime now);
   bool              DailyLimitHit() const { return(m_dailyHit); }
   bool              Stopped() const { return(m_stopped); }
   bool              TakeJustStopped();
   double            DailyLossPct() const { return(m_dailyLossPct); }
   double            DrawdownPct() const { return(m_drawdownPct); }
   double            DayPL() const;
   double            DayStartEquity() const { return(m_dayStartEq); }

   //--- filters
   int               SpreadPoints();
   bool              SpreadOk();
   bool              FridayNoNewTrades(const datetime now) const;
   bool              WeekendPendingsCutoff(const datetime now) const;
   bool              NewsBlocked(const datetime now, datetime &eventTime) const;
   bool              IsMarketOpen(const datetime now) const;
   bool              TradingPermitted(string &why) const;
   bool              DirectionAllowed(const int dir) const;
  };

//+------------------------------------------------------------------+
CRiskManager::CRiskManager()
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
//| Load persisted day/peak/stop state (live only).                   |
//+------------------------------------------------------------------+
bool CRiskManager::Init(const string symbol, const SRiskConfig &cfg)
  {
   m_symbol  = symbol;
   m_cfg     = cfg;
   m_persist = !SMC_IsTester();
   m_gv      = SMCKZ_PREFIX + IntegerToString((long)cfg.magic) + "_" + symbol + "_";
   if(!m_si.Name(symbol))
      return(false);

   double equity = m_acc.Equity();
   m_dayKey      = (long)(SMC_ServerNow() / 86400);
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
         SMC_Log("Drawdown lock reset by input; peak equity reset to " + DoubleToString(equity, 2));
        }
      SaveDouble("DAY", (double)m_dayKey);
      SaveDouble("DAYEQ", m_dayStartEq);
      SaveDouble("PEAK", m_peakEq);
     }
   if(m_stopped)
      SMC_Log("EA is in STOPPED state (max drawdown was reached earlier). Set ResetDrawdownLock=true to resume.");
   Update(SMC_ServerNow());
   return(true);
  }

void CRiskManager::SetNewsTimes(const datetime &serverTimes[])
  {
   ArrayResize(m_news, ArraySize(serverTimes));
   for(int i = 0; i < ArraySize(serverTimes); i++)
      m_news[i] = serverTimes[i];
  }

void CRiskManager::SaveDouble(const string field, const double value) const
  {
   if(m_persist)
      GlobalVariableSet(m_gv + field, value);
  }

bool CRiskManager::LoadDouble(const string field, double &value) const
  {
   if(!m_persist || !GlobalVariableCheck(m_gv + field))
      return(false);
   value = GlobalVariableGet(m_gv + field);
   return(true);
  }

//+------------------------------------------------------------------+
//| Round DOWN to the volume step and clamp to the broker max.        |
//| Returns 0 when the result would be below the broker minimum.      |
//+------------------------------------------------------------------+
double CRiskManager::NormalizeVolume(const double volume) const
  {
   double vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
   double vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
   if(vstep <= 0.0)
      vstep = (vmin > 0.0) ? vmin : 0.01;
   double v = MathFloor(volume / vstep + 1e-7) * vstep;
   if(vmax > 0.0 && v > vmax)
      v = MathFloor(vmax / vstep + 1e-7) * vstep;
   v = NormalizeDouble(v, SMC_VolumeDigits(vstep));
   if(v < vmin - 1e-9)
      return(0.0);
   return(v);
  }

//+------------------------------------------------------------------+
//| Account-currency loss for 1.0 lot moving from entry to sl.        |
//+------------------------------------------------------------------+
double CRiskManager::LossPerLot(const double entry, const double sl) const
  {
   double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0)
      return(0.0);
   return(MathAbs(entry - sl) / tickSize * tickValue);
  }

double CRiskManager::TotalRisk(const double &lots[], const double &lossPerLot[]) const
  {
   double total = 0.0;
   for(int i = 0; i < SMCKZ_LAYERS; i++)
      total += lots[i] * lossPerLot[i];
   return(total);
  }

//+------------------------------------------------------------------+
//| Zero the largest remaining layer (ties: the deeper layer).        |
//| Returns false when only one layer is left (nothing to drop).      |
//+------------------------------------------------------------------+
bool CRiskManager::DropLargest(double &lots[]) const
  {
   int nonZero = 0;
   int idx     = -1;
   for(int i = 0; i < SMCKZ_LAYERS; i++)
     {
      if(lots[i] <= 0.0)
         continue;
      nonZero++;
      if(idx < 0 || lots[i] >= lots[idx])
         idx = i;
     }
   if(nonZero <= 1 || idx < 0)
      return(false);
   lots[idx] = 0.0;
   return(true);
  }

//+------------------------------------------------------------------+
//| Volume of all positions + pending orders on this symbol           |
//| (all EAs/manual, as SYMBOL_VOLUME_LIMIT counts everything).       |
//+------------------------------------------------------------------+
double CRiskManager::OpenVolumeOnSymbol() const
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
//| Size the 3 layers for one order group.                            |
//|  entries[i] : entry price of layer i                              |
//|  wanted[i]  : false if the layer cannot be placed (invalid price) |
//| Steps: base lots -> drop largest until combined risk <= cap ->    |
//| drop largest until margin fits -> respect SYMBOL_VOLUME_LIMIT.    |
//+------------------------------------------------------------------+
bool CRiskManager::SizeLayers(const int dir, const double &entries[], const bool &wanted[], const double sl,
                              double &lots[], double &riskMoney, string &why)
  {
   ArrayResize(lots, SMCKZ_LAYERS);
   ArrayInitialize(lots, 0.0);
   riskMoney = 0.0;
   why = "";

   double equity = m_acc.Equity();
   if(equity <= 0.0)
     {
      why = "equity is zero";
      return(false);
     }
   double cap = equity * m_cfg.maxRiskPercent / 100.0;

   double lossPerLot[SMCKZ_LAYERS];
   ArrayInitialize(lossPerLot, 0.0);
   int usable = 0;
   for(int i = 0; i < SMCKZ_LAYERS; i++)
     {
      if(!m_cfg.layerOn[i] || !wanted[i])
         continue;
      lossPerLot[i] = LossPerLot(entries[i], sl);
      if(lossPerLot[i] <= 0.0)
        {
         why = "cannot value the stop distance (tick value/size unavailable or SL = entry)";
         return(false);
        }
      usable++;
     }
   if(usable == 0)
     {
      why = "no layer can be placed";
      return(false);
     }

   //--- base lots
   if(m_cfg.lotMode == LOT_FIXED_LADDER)
     {
      for(int i = 0; i < SMCKZ_LAYERS; i++)
         if(lossPerLot[i] > 0.0)
           {
            lots[i] = NormalizeVolume(m_cfg.lots[i]);
            if(lots[i] <= 0.0)
               SMC_LogV(StringFormat("Layer %d lot %.2f is below the broker minimum - layer skipped", i + 1, m_cfg.lots[i]));
           }
     }
   else
     {
      //--- RISK_PERCENT: lots[i] = ratio[i] * u, with sum(lots[i] * lossPerLot[i]) = target
      double target = equity * MathMin(m_cfg.riskPercent, m_cfg.maxRiskPercent) / 100.0;
      double denom  = 0.0;
      for(int i = 0; i < SMCKZ_LAYERS; i++)
         if(lossPerLot[i] > 0.0)
            denom += MathMax(m_cfg.lots[i], 0.0) * lossPerLot[i];
      double u = SMC_SafeDiv(target, denom, 0.0);
      bool any = false;
      for(int i = 0; i < SMCKZ_LAYERS; i++)
         if(lossPerLot[i] > 0.0)
           {
            lots[i] = NormalizeVolume(MathMax(m_cfg.lots[i], 0.0) * u);
            if(lots[i] > 0.0)
               any = true;
           }
      //--- too small for the ratio: try the broker minimum on the first usable layer (cap checked below)
      if(!any)
         for(int i = 0; i < SMCKZ_LAYERS; i++)
            if(lossPerLot[i] > 0.0)
              {
               lots[i] = NormalizeVolume(SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN));
               break;
              }
     }

   //--- combined risk cap: drop the largest layers first
   while(TotalRisk(lots, lossPerLot) > cap + 1e-9)
     {
      if(!DropLargest(lots))
        {
         why = StringFormat("even the smallest layer risks %.2f %s > cap %.2f (%.1f%% of equity) - trade skipped",
                            TotalRisk(lots, lossPerLot), AccountInfoString(ACCOUNT_CURRENCY), cap, m_cfg.maxRiskPercent);
         ArrayInitialize(lots, 0.0);
         return(false);
        }
     }

   //--- margin: all layers together must fit in free margin
   while(true)
     {
      double needed = 0.0;
      bool   calcOk = true;
      for(int i = 0; i < SMCKZ_LAYERS; i++)
        {
         if(lots[i] <= 0.0)
            continue;
         double m = 0.0;
         if(!OrderCalcMargin(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, m_symbol, lots[i], entries[i], m))
           {
            calcOk = false;
            break;
           }
         needed += m;
        }
      if(!calcOk)
        {
         why = "OrderCalcMargin failed, error " + IntegerToString(GetLastError());
         ArrayInitialize(lots, 0.0);
         return(false);
        }
      if(needed <= m_acc.FreeMargin())
         break;
      if(!DropLargest(lots))
        {
         why = StringFormat("not enough free margin (need %.2f, free %.2f)", needed, m_acc.FreeMargin());
         ArrayInitialize(lots, 0.0);
         return(false);
        }
     }

   //--- broker limit on total volume per symbol
   double limit = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_LIMIT);
   if(limit > 0.0)
     {
      double open = OpenVolumeOnSymbol();
      while(open + lots[0] + lots[1] + lots[2] > limit + 1e-9)
        {
         if(!DropLargest(lots))
           {
            why = "SYMBOL_VOLUME_LIMIT reached";
            ArrayInitialize(lots, 0.0);
            return(false);
           }
        }
     }

   riskMoney = TotalRisk(lots, lossPerLot);
   bool anyLot = false;
   for(int i = 0; i < SMCKZ_LAYERS; i++)
      if(lots[i] > 0.0)
         anyLot = true;
   if(!anyLot)
     {
      why = "all layers were dropped (lot below broker minimum)";
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Free-margin check for a single order (called before every send).  |
//+------------------------------------------------------------------+
bool CRiskManager::CheckMargin(const int dir, const double volume, const double price, string &why) const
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
void CRiskManager::Update(const datetime now)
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
   m_dailyLossPct = MathMax(0.0, SMC_SafeDiv(m_dayStartEq - equity, m_dayStartEq, 0.0) * 100.0);
   m_drawdownPct  = MathMax(0.0, SMC_SafeDiv(m_peakEq - equity, m_peakEq, 0.0) * 100.0);
   m_dailyHit     = (m_cfg.maxDailyLossPercent > 0.0 && m_dailyLossPct >= m_cfg.maxDailyLossPercent);

   if(!m_stopped && m_cfg.maxDrawdownPercent > 0.0 && m_drawdownPct >= m_cfg.maxDrawdownPercent)
     {
      m_stopped     = true;
      m_justStopped = true;
      SaveDouble("STOP", 1.0);
     }
  }

//+------------------------------------------------------------------+
//| True exactly once, right after the drawdown stop triggers.        |
//+------------------------------------------------------------------+
bool CRiskManager::TakeJustStopped()
  {
   bool v = m_justStopped;
   m_justStopped = false;
   return(v);
  }

double CRiskManager::DayPL() const
  {
   return(m_acc.Equity() - m_dayStartEq);
  }

//+------------------------------------------------------------------+
int CRiskManager::SpreadPoints()
  {
   if(!m_si.RefreshRates() || m_si.Point() <= 0.0)
      return(0);
   return((int)MathRound((m_si.Ask() - m_si.Bid()) / m_si.Point()));
  }

bool CRiskManager::SpreadOk()
  {
   if(m_cfg.maxSpreadPoints <= 0)
      return(true);
   return(SpreadPoints() <= m_cfg.maxSpreadPoints);
  }

//+------------------------------------------------------------------+
//| Friday filters use broker server time.                            |
//+------------------------------------------------------------------+
bool CRiskManager::FridayNoNewTrades(const datetime now) const
  {
   if(!m_cfg.useFridayFilter)
      return(false);
   MqlDateTime dt;
   TimeToStruct(now, dt);
   return(dt.day_of_week == 5 && dt.hour >= m_cfg.fridayCutoffHour);
  }

bool CRiskManager::WeekendPendingsCutoff(const datetime now) const
  {
   if(!m_cfg.closePendingsWeekend)
      return(false);
   MqlDateTime dt;
   TimeToStruct(now, dt);
   return((dt.day_of_week == 5 && dt.hour >= m_cfg.fridayPendingsHour) || dt.day_of_week == 6);
  }

//+------------------------------------------------------------------+
//| Inside +/- N minutes of a listed news time?                       |
//+------------------------------------------------------------------+
bool CRiskManager::NewsBlocked(const datetime now, datetime &eventTime) const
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
bool CRiskManager::IsMarketOpen(const datetime now) const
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
bool CRiskManager::TradingPermitted(string &why) const
  {
   if(!TerminalInfoInteger(TERMINAL_CONNECTED) && !SMC_IsTester())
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

bool CRiskManager::DirectionAllowed(const int dir) const
  {
   ENUM_SYMBOL_TRADE_MODE mode = (ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_MODE);
   if(dir > 0 && mode == SYMBOL_TRADE_MODE_SHORTONLY)
      return(false);
   if(dir < 0 && mode == SYMBOL_TRADE_MODE_LONGONLY)
      return(false);
   return(true);
  }

#endif // SMCKZ_RISKMANAGER_MQH
