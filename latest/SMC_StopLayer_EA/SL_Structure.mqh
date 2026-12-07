//+------------------------------------------------------------------+
//|                                                 SL_Structure.mqh |
//|  Fractal swing detection, HH/HL/LH/LL labels, trend, BOS and      |
//|  CHoCH. Closed bars only - no repainting, no look-ahead.          |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Structure.mqh             |
//+------------------------------------------------------------------+
#ifndef SMCSL_STRUCTURE_MQH
#define SMCSL_STRUCTURE_MQH

#include "SL_Utils.mqh"

//+------------------------------------------------------------------+
//| CSLStructure                                                      |
//| Bars are a series array (index 0 = forming bar). ProcessBar(r, k) |
//| treats r[k] as the newest CLOSED bar, so the same code runs for   |
//| the live bar (k = 1) and for a history rebuild (k walks from old  |
//| to new). Nothing newer than r[k] is ever read.                    |
//+------------------------------------------------------------------+
class CSLStructure
  {
private:
   int               m_len;            // bars on each side of a pivot (SwingLength)
   bool              m_confirmByClose; // a break needs a close beyond the swing (false = wick)
   bool              m_draw;           // draw labels / break lines for this instance
   string            m_tag;            // object-name tag (keeps entry and HTF objects apart)
   SSLSwing          m_lastHigh;
   SSLSwing          m_lastLow;
   ENUM_SL_TREND     m_trend;
   SSLBreak          m_lastBreak[2];   // [0] latest bullish break, [1] latest bearish break

   void              UpdateTrendFromLabels();
   void              DrawSwing(const SSLSwing &s, const bool isHigh) const;
   void              DrawBreak(const SSLBreak &e) const;

public:
                     CSLStructure();
   void              Init(const int swingLength, const bool confirmByClose, const bool draw, const string tag);
   void              Reset();
   int               MinBars() const { return(2 * m_len + 3); }
   void              ProcessBar(const MqlRates &r[], const int k, const long seq,
                                SSLSwing &newHigh, SSLSwing &newLow, SSLBreak &evt);

   ENUM_SL_TREND     Trend() const { return(m_trend); }
   void              LastHigh(SSLSwing &out) const { out = m_lastHigh; }
   void              LastLow(SSLSwing &out) const { out = m_lastLow; }
   bool              BreakWithin(const int dir, const long seqNow, const int bars) const;
  };

//+------------------------------------------------------------------+
CSLStructure::CSLStructure()
  {
   m_len            = 3;
   m_confirmByClose = true;
   m_draw           = false;
   m_tag            = "E";
   Reset();
  }

void CSLStructure::Init(const int swingLength, const bool confirmByClose, const bool draw, const string tag)
  {
   m_len            = MathMax(1, swingLength);
   m_confirmByClose = confirmByClose;
   m_draw           = draw;
   m_tag            = tag;
   Reset();
  }

void CSLStructure::Reset()
  {
   m_lastHigh.Reset();
   m_lastLow.Reset();
   m_trend = SLT_UNDEFINED;
   m_lastBreak[0].Reset();
   m_lastBreak[1].Reset();
  }

//+------------------------------------------------------------------+
//| HH + HL = bullish, LH + LL = bearish. Mixed labels keep the       |
//| current trend (BOS / CHoCH are what flip it).                     |
//+------------------------------------------------------------------+
void CSLStructure::UpdateTrendFromLabels()
  {
   if(!m_lastHigh.valid || !m_lastLow.valid)
      return;
   if(m_lastHigh.label == SWL_HH && m_lastLow.label == SWL_HL)
      m_trend = SLT_BULLISH;
   else
      if(m_lastHigh.label == SWL_LH && m_lastLow.label == SWL_LL)
         m_trend = SLT_BEARISH;
  }

//+------------------------------------------------------------------+
//| Process r[k] as the newest closed bar.                            |
//|  1) Confirm a swing at c = k + SwingLength. It needs SwingLength  |
//|     closed bars on both sides, all at index >= k (already closed).|
//|  2) Check whether r[k] breaks the latest unbroken swing.          |
//+------------------------------------------------------------------+
void CSLStructure::ProcessBar(const MqlRates &r[], const int k, const long seq,
                              SSLSwing &newHigh, SSLSwing &newLow, SSLBreak &evt)
  {
   newHigh.Reset();
   newLow.Reset();
   evt.Reset();

   int size = ArraySize(r);
   int c    = k + m_len;              // candidate pivot bar
   if(k < 1 || c + m_len >= size)     // need m_len older bars behind the candidate
      return;

   //--- 1) swing confirmation -------------------------------------
   bool isHigh = true;
   bool isLow  = true;
   for(int j = 1; j <= m_len; j++)
     {
      //--- older side strictly lower/higher, newer side may be equal
      //--- (stops two equal adjacent bars from both becoming pivots)
      if(!(r[c].high > r[c + j].high) || !(r[c].high >= r[c - j].high))
         isHigh = false;
      if(!(r[c].low < r[c + j].low) || !(r[c].low <= r[c - j].low))
         isLow = false;
     }

   if(isHigh)
     {
      SSLSwing s;
      s.Reset();
      s.valid = true;
      s.price = r[c].high;
      s.time  = r[c].time;
      if(m_lastHigh.valid)
         s.label = (s.price > m_lastHigh.price) ? SWL_HH : SWL_LH;
      m_lastHigh = s;
      newHigh    = s;
      DrawSwing(s, true);
     }
   if(isLow)
     {
      SSLSwing s;
      s.Reset();
      s.valid = true;
      s.price = r[c].low;
      s.time  = r[c].time;
      if(m_lastLow.valid)
         s.label = (s.price > m_lastLow.price) ? SWL_HL : SWL_LL;
      m_lastLow = s;
      newLow    = s;
      DrawSwing(s, false);
     }
   if(isHigh || isLow)
      UpdateTrendFromLabels();

   //--- 2) break detection on r[k] --------------------------------
   double upRef = m_confirmByClose ? r[k].close : r[k].high;
   double dnRef = m_confirmByClose ? r[k].close : r[k].low;

   if(m_lastHigh.valid && !m_lastHigh.broken && upRef > m_lastHigh.price)
     {
      //--- bearish trend + close above the lower high = CHoCH; otherwise BOS
      evt.type      = (m_trend == SLT_BEARISH) ? BRK_CHOCH : BRK_BOS;
      evt.dir       = 1;
      evt.level     = m_lastHigh.price;
      evt.swingTime = m_lastHigh.time;
      m_lastHigh.broken = true;
      m_trend = SLT_BULLISH;
     }
   else
      if(m_lastLow.valid && !m_lastLow.broken && dnRef < m_lastLow.price)
        {
         //--- bullish trend + close below the higher low = CHoCH; otherwise BOS
         evt.type      = (m_trend == SLT_BULLISH) ? BRK_CHOCH : BRK_BOS;
         evt.dir       = -1;
         evt.level     = m_lastLow.price;
         evt.swingTime = m_lastLow.time;
         m_lastLow.broken = true;
         m_trend = SLT_BEARISH;
        }

   if(evt.dir != 0)
     {
      evt.valid     = true;
      evt.breakTime = r[k].time;
      evt.seq       = seq;
      m_lastBreak[evt.dir > 0 ? 0 : 1] = evt;
      DrawBreak(evt);
     }
  }

//+------------------------------------------------------------------+
//| Was there a BOS/CHoCH in direction dir within the last N bars?    |
//+------------------------------------------------------------------+
bool CSLStructure::BreakWithin(const int dir, const long seqNow, const int bars) const
  {
   int i = (dir > 0) ? 0 : 1;
   if(!m_lastBreak[i].valid)
      return(false);
   return(seqNow - m_lastBreak[i].seq < bars);
  }

//+------------------------------------------------------------------+
//| "HH"/"LL"/... label above highs / below lows.                     |
//+------------------------------------------------------------------+
void CSLStructure::DrawSwing(const SSLSwing &s, const bool isHigh) const
  {
   if(!m_draw || !g_SL_Draw)
      return;
   string text = "";
   switch(s.label)
     {
      case SWL_HH: text = "HH"; break;
      case SWL_LH: text = "LH"; break;
      case SWL_HL: text = "HL"; break;
      case SWL_LL: text = "LL"; break;
      default:     text = isHigh ? "H" : "L"; break;
     }
   string name = SMCSL_PREFIX + "SW_" + m_tag + (isHigh ? "H_" : "L_") + IntegerToString((long)s.time);
   SL_DrawText(name, s.time, s.price, text, isHigh ? clrTomato : clrMediumSeaGreen,
               isHigh ? ANCHOR_LOWER : ANCHOR_UPPER, 8);
  }

//+------------------------------------------------------------------+
//| Line from the broken swing to the breaking candle + label.        |
//+------------------------------------------------------------------+
void CSLStructure::DrawBreak(const SSLBreak &e) const
  {
   if(!m_draw || !g_SL_Draw)
      return;
   string kind = (e.type == BRK_CHOCH) ? "CHoCH" : "BOS";
   color  clr  = (e.dir > 0) ? clrDodgerBlue : clrOrangeRed;
   string base = SMCSL_PREFIX + "BRK_" + m_tag + "_" + IntegerToString((long)e.breakTime);
   SL_DrawTrend(base, e.swingTime, e.level, e.breakTime, e.level, clr,
                (e.type == BRK_CHOCH) ? STYLE_DASH : STYLE_SOLID, 1);
   datetime mid = e.swingTime + (e.breakTime - e.swingTime) / 2;
   SL_DrawText(base + "_T", mid, e.level, kind, clr, (e.dir > 0) ? ANCHOR_LOWER : ANCHOR_UPPER, 8);
  }

#endif // SMCSL_STRUCTURE_MQH
