//+------------------------------------------------------------------+
//|                                                    SL_Levels.mqh |
//|  Breakout level engine: where the BUY STOP / SELL STOP orders go. |
//|  SWING_LEVELS / RANGE_BOX / SESSION_RANGE / PREV_DAY.             |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Levels.mqh                |
//+------------------------------------------------------------------+
#ifndef SMCSL_LEVELS_MQH
#define SMCSL_LEVELS_MQH

#include "SL_Utils.mqh"
#include "SL_Structure.mqh"
#include "SL_Sessions.mqh"

struct SSLLevelConfig
  {
   ENUM_SL_LEVEL_MODE     mode;
   int                    rangeBars;      // RANGE_BOX look-back (closed bars)
   ENUM_SL_SESSION_SOURCE sessionSource;  // SESSION_RANGE source
  };

//+------------------------------------------------------------------+
//| CSLLevels                                                         |
//+------------------------------------------------------------------+
class CSLLevels
  {
private:
   SSLLevelConfig    m_cfg;
   string            m_symbol;
   CSLStructure     *m_structure;
   CSLSessions      *m_sessions;

   bool              FromSwings(SSLLevelSet &out, string &why);
   bool              FromBox(const MqlRates &r[], SSLLevelSet &out, string &why) const;
   bool              FromSession(SSLLevelSet &out, string &why);
   bool              FromPrevDay(SSLLevelSet &out, string &why) const;

public:
                     CSLLevels();
   void              Init(const string symbol, const SSLLevelConfig &cfg, CSLStructure *structure, CSLSessions *sessions);
   bool              Compute(const MqlRates &r[], SSLLevelSet &out, string &why);
   string            ModeText() const;
  };

//+------------------------------------------------------------------+
CSLLevels::CSLLevels()
  {
   m_symbol            = _Symbol;
   m_cfg.mode          = LVL_SWING_LEVELS;
   m_cfg.rangeBars     = 12;
   m_cfg.sessionSource = SSRC_ASIA;
   m_structure         = NULL;
   m_sessions          = NULL;
  }

void CSLLevels::Init(const string symbol, const SSLLevelConfig &cfg, CSLStructure *structure, CSLSessions *sessions)
  {
   m_symbol    = symbol;
   m_cfg       = cfg;
   m_structure = structure;
   m_sessions  = sessions;
   if(m_cfg.rangeBars < 2)
      m_cfg.rangeBars = 2;
  }

string CSLLevels::ModeText() const
  {
   switch(m_cfg.mode)
     {
      case LVL_RANGE_BOX:     return(StringFormat("RANGE_BOX(%d)", m_cfg.rangeBars));
      case LVL_SESSION_RANGE: return(m_cfg.sessionSource == SSRC_ASIA ? "SESSION(Asia)" : "SESSION(previous)");
      case LVL_PREV_DAY:      return("PREV_DAY");
      default:                return("SWING");
     }
  }

//+------------------------------------------------------------------+
//| Compute this bar's levels. r is a series array, r[1] = newest     |
//| closed bar. Returns false (with a reason) when no level exists.   |
//+------------------------------------------------------------------+
bool CSLLevels::Compute(const MqlRates &r[], SSLLevelSet &out, string &why)
  {
   out.Reset();
   why = "";
   bool ok = false;
   switch(m_cfg.mode)
     {
      case LVL_RANGE_BOX:     ok = FromBox(r, out, why);   break;
      case LVL_SESSION_RANGE: ok = FromSession(out, why);  break;
      case LVL_PREV_DAY:      ok = FromPrevDay(out, why);  break;
      default:                ok = FromSwings(out, why);   break;
     }
   //--- an inverted range (swing high below swing low) has no width: levels stay usable, range filters / OPPOSITE SL do not
   if(ok && out.rangeValid && out.rangeHigh <= out.rangeLow)
      out.rangeValid = false;
   return(ok);
  }

//+------------------------------------------------------------------+
//| SWING_LEVELS: latest confirmed swing high (buy stop) and swing    |
//| low (sell stop). A swing that price already closed beyond is      |
//| "broken" and cannot be used until a new swing forms.              |
//+------------------------------------------------------------------+
bool CSLLevels::FromSwings(SSLLevelSet &out, string &why)
  {
   if(m_structure == NULL)
     {
      why = "structure engine missing";
      return(false);
     }
   SSLSwing h, l;
   m_structure.LastHigh(h);
   m_structure.LastLow(l);
   out.buyValid  = h.valid && !h.broken;
   out.buyLevel  = h.price;
   out.sellValid = l.valid && !l.broken;
   out.sellLevel = l.price;
   if(h.valid && l.valid && !h.broken && !l.broken)
     {
      out.rangeValid = true;
      out.rangeHigh  = h.price;
      out.rangeLow   = l.price;
      out.fromTime   = (h.time < l.time) ? h.time : l.time;
     }
   else
      out.fromTime = h.valid ? h.time : l.time;
   if(!out.buyValid && !out.sellValid)
     {
      why = "no unbroken swing high / low yet";
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| RANGE_BOX: highest high / lowest low of r[1..RangeBars].          |
//+------------------------------------------------------------------+
bool CSLLevels::FromBox(const MqlRates &r[], SSLLevelSet &out, string &why) const
  {
   int n = m_cfg.rangeBars;
   if(ArraySize(r) <= n)
     {
      why = "not enough bars for the range box";
      return(false);
     }
   double hi = r[1].high;
   double lo = r[1].low;
   for(int i = 2; i <= n; i++)
     {
      hi = MathMax(hi, r[i].high);
      lo = MathMin(lo, r[i].low);
     }
   out.buyValid   = true;
   out.buyLevel   = hi;
   out.sellValid  = true;
   out.sellLevel  = lo;
   out.rangeValid = true;
   out.rangeHigh  = hi;
   out.rangeLow   = lo;
   out.fromTime   = r[n].time;
   return(true);
  }

//+------------------------------------------------------------------+
//| SESSION_RANGE: Asia high/low, or the most recent completed        |
//| session of the three.                                             |
//+------------------------------------------------------------------+
bool CSLLevels::FromSession(SSLLevelSet &out, string &why)
  {
   if(m_sessions == NULL)
     {
      why = "session engine missing";
      return(false);
     }
   SSLSessionRange rng;
   rng.Reset();
   bool ok = false;
   if(m_cfg.sessionSource == SSRC_ASIA)
      ok = m_sessions.LastRange(SL_KZ_ASIA, rng);
   else
     {
      int zone = -1;
      ok = m_sessions.MostRecentRange(rng, zone);
     }
   if(!ok || !rng.valid)
     {
      why = "no completed session range yet";
      return(false);
     }
   out.buyValid   = true;
   out.buyLevel   = rng.high;
   out.sellValid  = true;
   out.sellLevel  = rng.low;
   out.rangeValid = true;
   out.rangeHigh  = rng.high;
   out.rangeLow   = rng.low;
   out.fromTime   = rng.startTime;
   return(true);
  }

//+------------------------------------------------------------------+
//| PREV_DAY: previous D1 bar high / low (server days).               |
//+------------------------------------------------------------------+
bool CSLLevels::FromPrevDay(SSLLevelSet &out, string &why) const
  {
   MqlRates d[];
   ArraySetAsSeries(d, true);
   if(CopyRates(m_symbol, PERIOD_D1, 1, 1, d) != 1)
     {
      why = "previous day bar not available yet";
      return(false);
     }
   out.buyValid   = true;
   out.buyLevel   = d[0].high;
   out.sellValid  = true;
   out.sellLevel  = d[0].low;
   out.rangeValid = true;
   out.rangeHigh  = d[0].high;
   out.rangeLow   = d[0].low;
   out.rangeFiltered = false;
   out.fromTime   = d[0].time;
   return(true);
  }

#endif // SMCSL_LEVELS_MQH
