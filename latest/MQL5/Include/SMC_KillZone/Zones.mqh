//+------------------------------------------------------------------+
//|                                                        Zones.mqh |
//|  Fair value gaps and order blocks ("Auto Blocks"), with           |
//|  fresh / partially mitigated / mitigated tracking and drawing.    |
//|  Install path: MQL5/Include/SMC_KillZone/Zones.mqh                |
//+------------------------------------------------------------------+
#ifndef SMCKZ_ZONES_MQH
#define SMCKZ_ZONES_MQH

#include <SMC_KillZone/Common.mqh>

struct SZoneConfig
  {
   double            minFVGPoints;    // minimum FVG height in points (0 = off)
   double            minFVGATR;       // minimum FVG height as ATR multiple (0 = off)
   int               maxStored;       // per kind (FVG / OB)
   bool              obBodyOnly;      // OB zone = candle body instead of full range
   bool              obRequireFVG;    // OB only valid if the impulse leg left an FVG
   int               obLookback;      // bars searched for the last opposite candle
   color             clrBullFVG;
   color             clrBearFVG;
   color             clrBullOB;
   color             clrBearOB;
   color             clrMitigated;
  };

//+------------------------------------------------------------------+
//| CZoneManager                                                      |
//+------------------------------------------------------------------+
class CZoneManager
  {
private:
   SZoneConfig       m_cfg;
   string            m_symbol;
   double            m_point;
   int               m_period;
   SZone             m_fvg[];
   SZone             m_ob[];
   long              m_nextId;

   void              UpdateStates(SZone &zones[], const MqlRates &bar);
   void              Store(SZone &zones[], const SZone &z);
   void              Draw(const SZone &z, const datetime extendTo) const;
   string            ObjName(const SZone &z) const;
   int               FindIndexAtOrBefore(const MqlRates &r[], const int from, const datetime t) const;
   bool              LegHasFVG(const MqlRates &r[], const int newest, const int oldest, const int dir) const;

public:
                     CZoneManager();
   void              Init(const string symbol, const ENUM_TIMEFRAMES tf, const SZoneConfig &cfg);
   void              Reset();
   void              ProcessBar(const MqlRates &r[], const int k, const double atr);
   bool              OnStructureBreak(const MqlRates &r[], const int k, const SStructureEvent &e, SZone &obOut);
   bool              FindFVG(const int dir, const datetime fromTime, const datetime toTime,
                             const bool freshOnly, SZone &out) const;
   bool              FindOB(const int dir, const datetime fromTime, const datetime toTime,
                            const bool freshOnly, SZone &out) const;
   void              MarkUsed(const long id);
   int               CountActive(const ENUM_ZONE_KIND kind, const int dir) const;
   void              ExtendDrawings(const datetime extendTo) const;
  };

//+------------------------------------------------------------------+
CZoneManager::CZoneManager()
  {
   m_symbol = _Symbol;
   m_point  = _Point;
   m_period = PeriodSeconds(PERIOD_CURRENT);
   m_nextId = 1;
   m_cfg.minFVGPoints = 0.0;
   m_cfg.minFVGATR    = 0.3;
   m_cfg.maxStored    = 30;
   m_cfg.obBodyOnly   = false;
   m_cfg.obRequireFVG = true;
   m_cfg.obLookback   = 10;
   m_cfg.clrBullFVG   = clrSeaGreen;
   m_cfg.clrBearFVG   = clrFireBrick;
   m_cfg.clrBullOB    = clrRoyalBlue;
   m_cfg.clrBearOB    = clrDarkOrange;
   m_cfg.clrMitigated = clrDimGray;
  }

void CZoneManager::Init(const string symbol, const ENUM_TIMEFRAMES tf, const SZoneConfig &cfg)
  {
   m_symbol = symbol;
   m_point  = SymbolInfoDouble(symbol, SYMBOL_POINT);
   m_period = PeriodSeconds(tf);
   m_cfg    = cfg;
   if(m_cfg.maxStored < 1)
      m_cfg.maxStored = 1;
   if(m_cfg.obLookback < 1)
      m_cfg.obLookback = 1;
   Reset();
  }

void CZoneManager::Reset()
  {
   ArrayResize(m_fvg, 0);
   ArrayResize(m_ob, 0);
   m_nextId = 1;
  }

string CZoneManager::ObjName(const SZone &z) const
  {
   return(SMCKZ_PREFIX + (z.kind == ZKIND_FVG ? "FVG_" : "OB_") + IntegerToString((long)z.timeLeft) +
          (z.dir > 0 ? "_B" : "_S"));
  }

//+------------------------------------------------------------------+
//| Rectangle: zone colour while active, grey once mitigated.         |
//+------------------------------------------------------------------+
void CZoneManager::Draw(const SZone &z, const datetime extendTo) const
  {
   if(!g_SMC_Draw)
      return;
   color clr = m_cfg.clrMitigated;
   if(z.state != ZSTATE_MITIGATED)
     {
      if(z.kind == ZKIND_FVG)
         clr = (z.dir > 0) ? m_cfg.clrBullFVG : m_cfg.clrBearFVG;
      else
         clr = (z.dir > 0) ? m_cfg.clrBullOB : m_cfg.clrBearOB;
     }
   datetime right = (z.state == ZSTATE_MITIGATED) ? z.timeEnd : extendTo;
   if(right <= z.timeLeft)
      right = z.timeLeft + (datetime)m_period;
   SMC_DrawRect(ObjName(z), z.timeLeft, z.top, right, z.bottom, clr, true, true);
  }

//+------------------------------------------------------------------+
//| Add a zone; when over the limit, drop the oldest (and its object).|
//+------------------------------------------------------------------+
void CZoneManager::Store(SZone &zones[], const SZone &z)
  {
   int n = ArraySize(zones);
   if(n >= m_cfg.maxStored)
     {
      if(g_SMC_Draw)
         ObjectDelete(0, ObjName(zones[0]));
      for(int i = 1; i < n; i++)
         zones[i - 1] = zones[i];
      n--;
      ArrayResize(zones, n);
     }
   ArrayResize(zones, n + 1);
   zones[n] = z;
  }

//+------------------------------------------------------------------+
//| Mitigation rules (bullish shown, bearish mirrored):               |
//|  FVG: wick into the gap -> PARTIAL; wick to the far side -> filled|
//|  OB : wick into the block -> PARTIAL; CLOSE below it -> invalid   |
//+------------------------------------------------------------------+
void CZoneManager::UpdateStates(SZone &zones[], const MqlRates &bar)
  {
   for(int i = 0; i < ArraySize(zones); i++)
     {
      if(zones[i].state == ZSTATE_MITIGATED || zones[i].timeFormed >= bar.time)
         continue;
      bool full    = false;
      bool partial = false;
      if(zones[i].dir > 0)
        {
         partial = bar.low < zones[i].top;
         full    = (zones[i].kind == ZKIND_FVG) ? (bar.low <= zones[i].bottom) : (bar.close < zones[i].bottom);
        }
      else
        {
         partial = bar.high > zones[i].bottom;
         full    = (zones[i].kind == ZKIND_FVG) ? (bar.high >= zones[i].top) : (bar.close > zones[i].top);
        }
      if(full)
        {
         zones[i].state   = ZSTATE_MITIGATED;
         zones[i].timeEnd = bar.time + (datetime)m_period;
         Draw(zones[i], zones[i].timeEnd);
        }
      else
         if(partial && zones[i].state == ZSTATE_FRESH)
            zones[i].state = ZSTATE_PARTIAL;
     }
  }

//+------------------------------------------------------------------+
//| Feed r[k] (newest closed bar): update existing zones, then look   |
//| for an FVG whose newest candle is r[k]:                           |
//|   bullish: r[k].low  > r[k+2].high  (gap above candle 1's high)   |
//|   bearish: r[k].high < r[k+2].low                                 |
//+------------------------------------------------------------------+
void CZoneManager::ProcessBar(const MqlRates &r[], const int k, const double atr)
  {
   if(k < 1 || k + 2 >= ArraySize(r))
      return;
   UpdateStates(m_fvg, r[k]);
   UpdateStates(m_ob, r[k]);

   double minSize = m_cfg.minFVGPoints * m_point;
   if(m_cfg.minFVGATR > 0.0 && atr > 0.0)
      minSize = MathMax(minSize, m_cfg.minFVGATR * atr);

   for(int dir = 1; dir >= -1; dir -= 2)
     {
      double top    = 0.0;
      double bottom = 0.0;
      if(dir > 0)
        {
         top    = r[k].low;
         bottom = r[k + 2].high;
        }
      else
        {
         top    = r[k + 2].low;
         bottom = r[k].high;
        }
      if(top <= bottom || (top - bottom) < minSize)
         continue;
      SZone z;
      z.Reset();
      z.id         = m_nextId++;
      z.kind       = ZKIND_FVG;
      z.dir        = dir;
      z.top        = top;
      z.bottom     = bottom;
      z.timeLeft   = r[k + 2].time;
      z.timeFormed = r[k].time;
      Store(m_fvg, z);
      Draw(z, r[k].time + (datetime)m_period);
     }
  }

//+------------------------------------------------------------------+
//| Index of the first bar (scanning older from 'from') whose time is |
//| <= t, or -1.                                                      |
//+------------------------------------------------------------------+
int CZoneManager::FindIndexAtOrBefore(const MqlRates &r[], const int from, const datetime t) const
  {
   for(int j = from; j < ArraySize(r); j++)
      if(r[j].time <= t)
         return(j);
   return(-1);
  }

//+------------------------------------------------------------------+
//| Any raw FVG (no size filter) in direction dir whose three candles |
//| lie between indexes newest..oldest (inclusive)?                   |
//+------------------------------------------------------------------+
bool CZoneManager::LegHasFVG(const MqlRates &r[], const int newest, const int oldest, const int dir) const
  {
   for(int i = newest; i + 2 <= oldest; i++)
     {
      if(dir > 0 && r[i].low > r[i + 2].high)
         return(true);
      if(dir < 0 && r[i].high < r[i + 2].low)
         return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Build the order block for a BOS/CHoCH at r[k].                    |
//| Bullish: find the lowest low between the broken swing high and   |
//| the break (start of the impulse), then the last DOWN-close candle |
//| at or just before it. Bearish is the mirror.                      |
//+------------------------------------------------------------------+
bool CZoneManager::OnStructureBreak(const MqlRates &r[], const int k, const SStructureEvent &e, SZone &obOut)
  {
   obOut.Reset();
   int size = ArraySize(r);
   if(!e.valid || k < 1 || k >= size)
      return(false);

   int s = FindIndexAtOrBefore(r, k, e.swingTime);
   if(s < 0)
      s = MathMin(size - 1, k + 50);

   //--- origin of the impulse leg
   int origin = k;
   for(int j = k; j <= s; j++)
     {
      if(e.dir > 0 && r[j].low < r[origin].low)
         origin = j;
      if(e.dir < 0 && r[j].high > r[origin].high)
         origin = j;
     }

   //--- last opposite-colour candle at/before the origin
   int ob = -1;
   for(int j = origin; j < size && j <= origin + m_cfg.obLookback; j++)
     {
      bool opposite = (e.dir > 0) ? (r[j].close < r[j].open) : (r[j].close > r[j].open);
      if(opposite)
        {
         ob = j;
         break;
        }
     }
   if(ob < 0)
      return(false);
   if(m_cfg.obRequireFVG && !LegHasFVG(r, k, ob, e.dir))
      return(false);

   SZone z;
   z.Reset();
   z.id   = m_nextId++;
   z.kind = ZKIND_OB;
   z.dir  = e.dir;
   if(m_cfg.obBodyOnly)
     {
      z.top    = MathMax(r[ob].open, r[ob].close);
      z.bottom = MathMin(r[ob].open, r[ob].close);
     }
   else
     {
      z.top    = r[ob].high;
      z.bottom = r[ob].low;
     }
   if(z.top <= z.bottom)
      return(false);
   z.timeLeft   = r[ob].time;
   z.timeFormed = r[k].time;

   //--- the same candle can be the OB of several breaks: keep only one copy
   for(int i = 0; i < ArraySize(m_ob); i++)
     {
      if(m_ob[i].timeLeft == z.timeLeft && m_ob[i].dir == z.dir)
        {
         obOut = m_ob[i];
         return(m_ob[i].state != ZSTATE_MITIGATED);
        }
     }
   Store(m_ob, z);
   Draw(z, r[k].time + (datetime)m_period);
   obOut = z;
   return(true);
  }

//+------------------------------------------------------------------+
//| Most recently formed FVG in dir whose left edge is >= fromTime    |
//| and which was confirmed no later than toTime.                     |
//+------------------------------------------------------------------+
bool CZoneManager::FindFVG(const int dir, const datetime fromTime, const datetime toTime,
                           const bool freshOnly, SZone &out) const
  {
   for(int i = ArraySize(m_fvg) - 1; i >= 0; i--)
     {
      if(m_fvg[i].dir != dir || m_fvg[i].used || m_fvg[i].state == ZSTATE_MITIGATED)
         continue;
      if(freshOnly && m_fvg[i].state != ZSTATE_FRESH)
         continue;
      if(m_fvg[i].timeLeft < fromTime || m_fvg[i].timeFormed > toTime)
         continue;
      out = m_fvg[i];
      return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Same search for order blocks (left edge may sit up to the sweep   |
//| candle, so fromTime is applied to the OB candle itself).          |
//+------------------------------------------------------------------+
bool CZoneManager::FindOB(const int dir, const datetime fromTime, const datetime toTime,
                          const bool freshOnly, SZone &out) const
  {
   for(int i = ArraySize(m_ob) - 1; i >= 0; i--)
     {
      if(m_ob[i].dir != dir || m_ob[i].used || m_ob[i].state == ZSTATE_MITIGATED)
         continue;
      if(freshOnly && m_ob[i].state != ZSTATE_FRESH)
         continue;
      if(m_ob[i].timeLeft < fromTime || m_ob[i].timeFormed > toTime)
         continue;
      out = m_ob[i];
      return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
void CZoneManager::MarkUsed(const long id)
  {
   for(int i = 0; i < ArraySize(m_fvg); i++)
      if(m_fvg[i].id == id)
         m_fvg[i].used = true;
   for(int i = 0; i < ArraySize(m_ob); i++)
      if(m_ob[i].id == id)
         m_ob[i].used = true;
  }

//+------------------------------------------------------------------+
int CZoneManager::CountActive(const ENUM_ZONE_KIND kind, const int dir) const
  {
   int cnt = 0;
   if(kind == ZKIND_FVG)
     {
      for(int i = 0; i < ArraySize(m_fvg); i++)
         if(m_fvg[i].dir == dir && m_fvg[i].state != ZSTATE_MITIGATED)
            cnt++;
     }
   else
     {
      for(int i = 0; i < ArraySize(m_ob); i++)
         if(m_ob[i].dir == dir && m_ob[i].state != ZSTATE_MITIGATED)
            cnt++;
     }
   return(cnt);
  }

//+------------------------------------------------------------------+
//| Stretch every active rectangle to the current bar.                |
//+------------------------------------------------------------------+
void CZoneManager::ExtendDrawings(const datetime extendTo) const
  {
   if(!g_SMC_Draw)
      return;
   for(int i = 0; i < ArraySize(m_fvg); i++)
      if(m_fvg[i].state != ZSTATE_MITIGATED)
         Draw(m_fvg[i], extendTo);
   for(int i = 0; i < ArraySize(m_ob); i++)
      if(m_ob[i].state != ZSTATE_MITIGATED)
         Draw(m_ob[i], extendTo);
  }

#endif // SMCKZ_ZONES_MQH
