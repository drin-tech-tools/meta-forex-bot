//+------------------------------------------------------------------+
//|                                                    AB_Levels.mqh |
//|  Adaptive breakout levels. MICRO_RANGE uses the last N closed     |
//|  bars plus the live bar. Swings come from closed bars only.       |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Levels.mqh         |
//+------------------------------------------------------------------+
#ifndef SMCAB_LEVELS_MQH
#define SMCAB_LEVELS_MQH

#include "AB_Utils.mqh"

struct SABLevelConfig
  {
   ENUM_AB_LEVEL_MODE      mode;
   int                     rangeBars;
   int                     donchianBars;
   ENUM_AB_SESSION_SOURCE  sessionSource;
   double                  minRangeATR;
   double                  maxRangeATR;
  };

//+------------------------------------------------------------------+
//| CABLevels                                                         |
//+------------------------------------------------------------------+
class CABLevels
  {
private:
   SABLevelConfig    m_cfg;
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   double            m_closedHigh;
   double            m_closedLow;
   bool              m_closedReady;

   bool              ClosedRange(const int bars, double &hi, double &lo) const;
   bool              ClosedRangeFrom(const int from, const int bars, double &hi, double &lo) const;

public:
                     CABLevels();
   void              Init(const string symbol, const ENUM_TIMEFRAMES tf, const SABLevelConfig &cfg);
   void              Invalidate() { m_closedReady = false; }

   //--- Recompute the closed-bar part. Call on each new entry bar.
   bool              UpdateClosed(const double swingHigh, const bool swingHighOk,
                                  const double swingLow, const bool swingLowOk,
                                  const double sessionHigh, const double sessionLow, const bool sessionOk,
                                  string &why);
   //--- Fold in the live bar (cheap, safe to call every tick).
   bool              Compute(const double atr, SABLevelSet &out, string &why) const;
   //--- Range that excludes the bar which just closed, so a breakout candle can close beyond it.
   bool              PriorRange(double &hi, double &lo) const;
   string            ModeText() const;
  };

CABLevels::CABLevels()
  {
   m_symbol      = _Symbol;
   m_tf          = PERIOD_M5;
   m_closedHigh  = 0.0;
   m_closedLow   = 0.0;
   m_closedReady = false;
  }

void CABLevels::Init(const string symbol, const ENUM_TIMEFRAMES tf, const SABLevelConfig &cfg)
  {
   m_symbol = symbol;
   m_tf     = tf;
   m_cfg    = cfg;
   Invalidate();
  }

bool CABLevels::ClosedRangeFrom(const int from, const int bars, double &hi, double &lo) const
  {
   hi = -DBL_MAX;
   lo = DBL_MAX;
   int n = MathMax(1, bars);
   int start = MathMax(1, from);
   for(int s = start; s < start + n; s++)
     {
      double h = iHigh(m_symbol, m_tf, s);
      double l = iLow(m_symbol, m_tf, s);
      if(h <= 0.0 || l <= 0.0)
         return(false);
      if(h > hi) hi = h;
      if(l < lo) lo = l;
     }
   return(hi > 0.0 && lo > 0.0 && hi >= lo);
  }

bool CABLevels::ClosedRange(const int bars, double &hi, double &lo) const
  {
   return(ClosedRangeFrom(1, bars, hi, lo));
  }

bool CABLevels::PriorRange(double &hi, double &lo) const
  {
   hi = 0.0;
   lo = 0.0;
   if(!m_closedReady)
      return(false);
   if(m_cfg.mode == LVL_MICRO_RANGE || m_cfg.mode == LVL_DONCHIAN)
     {
      int bars = (m_cfg.mode == LVL_DONCHIAN) ? m_cfg.donchianBars : m_cfg.rangeBars;
      return(ClosedRangeFrom(2, bars, hi, lo));
     }
   hi = m_closedHigh;
   lo = m_closedLow;
   return(hi > 0.0 || lo > 0.0);
  }

//--- Closed-bar levels. Live high/low is applied later in Compute.
bool CABLevels::UpdateClosed(const double swingHigh, const bool swingHighOk,
                             const double swingLow, const bool swingLowOk,
                             const double sessionHigh, const double sessionLow, const bool sessionOk,
                             string &why)
  {
   why = "";
   m_closedReady = false;
   double hi = 0.0, lo = 0.0;
   if(m_cfg.mode == LVL_FAST_SWING)
     {
      if(!swingHighOk && !swingLowOk)
        {
         why = "no confirmed swing yet";
         return(false);
        }
      m_closedHigh  = swingHighOk ? swingHigh : 0.0;
      m_closedLow   = swingLowOk ? swingLow : 0.0;
      m_closedReady = true;
      return(true);
     }
   if(m_cfg.mode == LVL_SESSION_RANGE)
     {
      if(!sessionOk || sessionHigh <= sessionLow)
        {
         why = "session range is not ready";
         return(false);
        }
      m_closedHigh  = sessionHigh;
      m_closedLow   = sessionLow;
      m_closedReady = true;
      return(true);
     }
   if(m_cfg.mode == LVL_PREV_DAY)
     {
      double h = iHigh(m_symbol, PERIOD_D1, 1);
      double l = iLow(m_symbol, PERIOD_D1, 1);
      if(h <= 0.0 || l <= 0.0 || h <= l)
        {
         why = "previous day is not available";
         return(false);
        }
      m_closedHigh  = h;
      m_closedLow   = l;
      m_closedReady = true;
      return(true);
     }
   int bars = (m_cfg.mode == LVL_DONCHIAN) ? m_cfg.donchianBars : m_cfg.rangeBars;
   if(!ClosedRange(bars, hi, lo))
     {
      why = "not enough closed bars for the range";
      return(false);
     }
   m_closedHigh  = hi;
   m_closedLow   = lo;
   m_closedReady = true;
   return(true);
  }

//--- Final levels, including the forming bar for MICRO_RANGE.
bool CABLevels::Compute(const double atr, SABLevelSet &out, string &why) const
  {
   out.Reset();
   why = "";
   if(!m_closedReady)
     {
      why = "levels not ready";
      return(false);
     }
   double hi = m_closedHigh;
   double lo = m_closedLow;
   if(m_cfg.mode == LVL_MICRO_RANGE)
     {
      double h0 = iHigh(m_symbol, m_tf, 0);
      double l0 = iLow(m_symbol, m_tf, 0);
      if(h0 > hi) hi = h0;
      if(l0 > 0.0 && (lo <= 0.0 || l0 < lo)) lo = l0;
     }
   bool haveHi = (hi > 0.0);
   bool haveLo = (lo > 0.0);
   if(!haveHi && !haveLo)
     {
      why = "no level";
      return(false);
     }
   out.buyValid  = haveHi;
   out.buyLevel  = hi;
   out.sellValid = haveLo;
   out.sellLevel = lo;
   out.rangeValid = (haveHi && haveLo && hi > lo);
   out.rangeHigh  = hi;
   out.rangeLow   = lo;
   out.fromTime   = iTime(m_symbol, m_tf, 1);
   //--- a whole day or session is not a micro consolidation, so the width filter does not apply
   out.rangeFiltered = (m_cfg.mode == LVL_MICRO_RANGE || m_cfg.mode == LVL_DONCHIAN || m_cfg.mode == LVL_FAST_SWING);
   if(out.rangeValid && out.rangeFiltered && atr > 0.0)
     {
      double width = hi - lo;
      if(m_cfg.minRangeATR > 0.0 && width < m_cfg.minRangeATR * atr)
        {
         why = StringFormat("range %.2f x ATR < MinRangeATR %.2f", width / atr, m_cfg.minRangeATR);
         out.buyValid = false;
         out.sellValid = false;
         return(false);
        }
      if(m_cfg.maxRangeATR > 0.0 && width > m_cfg.maxRangeATR * atr)
        {
         why = StringFormat("range %.2f x ATR > MaxRangeATR %.2f", width / atr, m_cfg.maxRangeATR);
         out.buyValid = false;
         out.sellValid = false;
         return(false);
        }
     }
   return(true);
  }

string CABLevels::ModeText() const
  {
   if(m_cfg.mode == LVL_FAST_SWING)    return("FAST_SWING");
   if(m_cfg.mode == LVL_DONCHIAN)      return(StringFormat("DONCHIAN(%d)", m_cfg.donchianBars));
   if(m_cfg.mode == LVL_SESSION_RANGE) return(m_cfg.sessionSource == SSRC_ASIA ? "SESSION(Asia)" : "SESSION(previous)");
   if(m_cfg.mode == LVL_PREV_DAY)      return("PREV_DAY");
   return(StringFormat("MICRO_RANGE(%d)", m_cfg.rangeBars));
  }

#endif // SMCAB_LEVELS_MQH
