//+------------------------------------------------------------------+
//|                                                     SL_Zones.mqh |
//|  Fair value gaps and order blocks with fresh / partial /          |
//|  mitigated tracking. Used by the optional FVG / OB filters.       |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Zones.mqh                 |
//+------------------------------------------------------------------+
#ifndef SMCSL_ZONES_MQH
#define SMCSL_ZONES_MQH

#include "SL_Utils.mqh"

struct SSLZoneConfig
  {
   double            minFVGATR;       // minimum FVG height as ATR multiple (0 = any size)
   int               maxStored;       // max zones kept per kind
   bool              obBodyOnly;      // OB = candle body instead of full range
   int               obLookback;      // bars searched for the last opposite candle
   bool              draw;            // draw FVG / OB rectangles
  };

//+------------------------------------------------------------------+
//| CSLZones                                                          |
//+------------------------------------------------------------------+
class CSLZones
  {
private:
   SSLZoneConfig     m_cfg;
   int               m_period;
   SSLZone           m_fvg[];
   SSLZone           m_ob[];
   long              m_nextId;

   void              UpdateStates(SSLZone &zones[], const MqlRates &bar);
   void              Store(SSLZone &zones[], const SSLZone &z);
   void              Draw(const SSLZone &z, const datetime extendTo) const;
   string            ObjName(const SSLZone &z) const;
   bool              HasZone(const SSLZone &zones[], const int dir, const long seqNow, const int bars) const;

public:
                     CSLZones();
   void              Init(const ENUM_TIMEFRAMES tf, const SSLZoneConfig &cfg);
   void              Reset();
   void              ProcessBar(const MqlRates &r[], const int k, const double atr, const long seq);
   void              OnStructureBreak(const MqlRates &r[], const int k, const SSLBreak &e, const long seq);
   bool              HasFreshFVG(const int dir, const long seqNow, const int bars) const { return(HasZone(m_fvg, dir, seqNow, bars)); }
   bool              HasValidOB(const int dir, const long seqNow, const int bars) const { return(HasZone(m_ob, dir, seqNow, bars)); }
   void              ExtendDrawings(const datetime extendTo) const;
  };

//+------------------------------------------------------------------+
CSLZones::CSLZones()
  {
   m_period         = PeriodSeconds(PERIOD_CURRENT);
   m_nextId         = 1;
   m_cfg.minFVGATR  = 0.3;
   m_cfg.maxStored  = 30;
   m_cfg.obBodyOnly = false;
   m_cfg.obLookback = 10;
   m_cfg.draw       = false;
  }

void CSLZones::Init(const ENUM_TIMEFRAMES tf, const SSLZoneConfig &cfg)
  {
   m_period = PeriodSeconds(tf);
   m_cfg    = cfg;
   if(m_cfg.maxStored < 1)
      m_cfg.maxStored = 1;
   if(m_cfg.obLookback < 1)
      m_cfg.obLookback = 1;
   Reset();
  }

void CSLZones::Reset()
  {
   ArrayResize(m_fvg, 0);
   ArrayResize(m_ob, 0);
   m_nextId = 1;
  }

string CSLZones::ObjName(const SSLZone &z) const
  {
   return(SMCSL_PREFIX + (z.kind == ZKD_FVG ? "FVG_" : "OB_") + IntegerToString((long)z.timeLeft) +
          (z.dir > 0 ? "_B" : "_S"));
  }

//+------------------------------------------------------------------+
//| Rectangle in the zone colour while active, grey once mitigated.   |
//+------------------------------------------------------------------+
void CSLZones::Draw(const SSLZone &z, const datetime extendTo) const
  {
   if(!g_SL_Draw || !m_cfg.draw)
      return;
   color clr = C'70,70,70';
   if(z.state != ZST_MITIGATED)
     {
      if(z.kind == ZKD_FVG)
         clr = (z.dir > 0) ? C'20,110,70' : C'130,35,35';
      else
         clr = (z.dir > 0) ? C'30,70,150' : C'170,95,20';
     }
   datetime right = (z.state == ZST_MITIGATED) ? z.timeEnd : extendTo;
   if(right <= z.timeLeft)
      right = z.timeLeft + (datetime)m_period;
   SL_DrawRect(ObjName(z), z.timeLeft, z.top, right, z.bottom, clr, true, true);
  }

//+------------------------------------------------------------------+
//| Add a zone; when full, drop the oldest one (and its rectangle).   |
//+------------------------------------------------------------------+
void CSLZones::Store(SSLZone &zones[], const SSLZone &z)
  {
   int n = ArraySize(zones);
   if(n >= m_cfg.maxStored && n > 0)
     {
      if(g_SL_Draw && ObjectFind(0, ObjName(zones[0])) >= 0)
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
//|  FVG: wick into the gap = PARTIAL, wick to the far side = filled. |
//|  OB : wick into the block = PARTIAL, CLOSE below it = invalid.    |
//+------------------------------------------------------------------+
void CSLZones::UpdateStates(SSLZone &zones[], const MqlRates &bar)
  {
   for(int i = 0; i < ArraySize(zones); i++)
     {
      if(zones[i].state == ZST_MITIGATED || zones[i].timeFormed >= bar.time)
         continue;
      bool full    = false;
      bool partial = false;
      if(zones[i].dir > 0)
        {
         partial = bar.low < zones[i].top;
         full    = (zones[i].kind == ZKD_FVG) ? (bar.low <= zones[i].bottom) : (bar.close < zones[i].bottom);
        }
      else
        {
         partial = bar.high > zones[i].bottom;
         full    = (zones[i].kind == ZKD_FVG) ? (bar.high >= zones[i].top) : (bar.close > zones[i].top);
        }
      if(full)
        {
         zones[i].state   = ZST_MITIGATED;
         zones[i].timeEnd = bar.time + (datetime)m_period;
         Draw(zones[i], zones[i].timeEnd);
        }
      else
         if(partial && zones[i].state == ZST_FRESH)
            zones[i].state = ZST_PARTIAL;
     }
  }

//+------------------------------------------------------------------+
//| Feed r[k] (newest closed bar). Update existing zones, then look   |
//| for a 3-candle FVG whose newest candle is r[k]:                   |
//|   bullish: r[k].low  > r[k+2].high                                |
//|   bearish: r[k].high < r[k+2].low                                 |
//+------------------------------------------------------------------+
void CSLZones::ProcessBar(const MqlRates &r[], const int k, const double atr, const long seq)
  {
   if(k < 1 || k + 2 >= ArraySize(r))
      return;
   UpdateStates(m_fvg, r[k]);
   UpdateStates(m_ob, r[k]);

   double minSize = (m_cfg.minFVGATR > 0.0 && atr > 0.0) ? m_cfg.minFVGATR * atr : 0.0;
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
      SSLZone z;
      z.Reset();
      z.id         = m_nextId++;
      z.kind       = ZKD_FVG;
      z.dir        = dir;
      z.top        = top;
      z.bottom     = bottom;
      z.timeLeft   = r[k + 2].time;
      z.timeFormed = r[k].time;
      z.seqFormed  = seq;
      Store(m_fvg, z);
      Draw(z, r[k].time + (datetime)m_period);
     }
  }

//+------------------------------------------------------------------+
//| Build the order block of a BOS/CHoCH at r[k]. Bullish: lowest low |
//| between the broken swing and the break (origin of the impulse),   |
//| then the last DOWN candle at or just before it. Bearish mirrored. |
//+------------------------------------------------------------------+
void CSLZones::OnStructureBreak(const MqlRates &r[], const int k, const SSLBreak &e, const long seq)
  {
   int size = ArraySize(r);
   if(!e.valid || k < 1 || k >= size)
      return;

   //--- index of the broken swing bar (scan older from k)
   int s = -1;
   for(int j = k; j < size; j++)
      if(r[j].time <= e.swingTime)
        {
         s = j;
         break;
        }
   if(s < 0)
      s = MathMin(size - 1, k + 50);

   int origin = k;
   for(int j = k; j <= s && j < size; j++)
     {
      if(e.dir > 0 && r[j].low < r[origin].low)
         origin = j;
      if(e.dir < 0 && r[j].high > r[origin].high)
         origin = j;
     }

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
      return;

   SSLZone z;
   z.Reset();
   z.id   = m_nextId++;
   z.kind = ZKD_OB;
   z.dir  = e.dir;
   z.top    = m_cfg.obBodyOnly ? MathMax(r[ob].open, r[ob].close) : r[ob].high;
   z.bottom = m_cfg.obBodyOnly ? MathMin(r[ob].open, r[ob].close) : r[ob].low;
   if(z.top <= z.bottom)
      return;
   z.timeLeft   = r[ob].time;
   z.timeFormed = r[k].time;
   z.seqFormed  = seq;
   for(int i = 0; i < ArraySize(m_ob); i++)
      if(m_ob[i].timeLeft == z.timeLeft && m_ob[i].dir == z.dir)
         return;                                   // same candle already stored
   Store(m_ob, z);
   Draw(z, r[k].time + (datetime)m_period);
  }

//+------------------------------------------------------------------+
//| Unmitigated zone in dir that formed within the last 'bars' bars.  |
//+------------------------------------------------------------------+
bool CSLZones::HasZone(const SSLZone &zones[], const int dir, const long seqNow, const int bars) const
  {
   for(int i = ArraySize(zones) - 1; i >= 0; i--)
     {
      if(zones[i].dir != dir || zones[i].state == ZST_MITIGATED)
         continue;
      if(seqNow - zones[i].seqFormed < bars)
         return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Stretch every active rectangle to the current bar.                |
//+------------------------------------------------------------------+
void CSLZones::ExtendDrawings(const datetime extendTo) const
  {
   if(!g_SL_Draw || !m_cfg.draw)
      return;
   for(int i = 0; i < ArraySize(m_fvg); i++)
      if(m_fvg[i].state != ZST_MITIGATED)
         Draw(m_fvg[i], extendTo);
   for(int i = 0; i < ArraySize(m_ob); i++)
      if(m_ob[i].state != ZST_MITIGATED)
         Draw(m_ob[i], extendTo);
  }

#endif // SMCSL_ZONES_MQH
