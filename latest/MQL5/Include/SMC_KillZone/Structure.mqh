//+------------------------------------------------------------------+
//|                                                    Structure.mqh |
//|  Swing detection (fractal pivots), HH/HL/LH/LL labels, trend,     |
//|  BOS and CHoCH. Closed bars only - no repainting.                 |
//|  Install path: MQL5/Include/SMC_KillZone/Structure.mqh            |
//+------------------------------------------------------------------+
#ifndef SMCKZ_STRUCTURE_MQH
#define SMCKZ_STRUCTURE_MQH

#include <SMC_KillZone/Common.mqh>

//+------------------------------------------------------------------+
//| CMarketStructure                                                  |
//| Bars are passed as a series array (index 0 = forming bar).        |
//| ProcessBar(r, k) treats r[k] as the newest CLOSED bar, so the     |
//| same code runs for the live bar (k = 1) and for a history rebuild |
//| (k walks from old to new). Nothing newer than r[k] is ever read.  |
//+------------------------------------------------------------------+
class CMarketStructure
  {
private:
   int               m_len;            // bars on each side of a pivot
   bool              m_confirmByClose; // breaks need a close (true) or just a wick (false)
   bool              m_draw;           // draw labels/lines for this instance
   string            m_tag;            // object name tag (keeps entry/HTF objects apart)
   SSwing            m_lastHigh;
   SSwing            m_prevHigh;
   SSwing            m_lastLow;
   SSwing            m_prevLow;
   ENUM_SMC_TREND    m_trend;
   SStructureEvent   m_lastEvent;

   void              UpdateTrendFromLabels();
   void              DrawSwing(const SSwing &s, const bool isHigh) const;
   void              DrawBreak(const SStructureEvent &e) const;

public:
                     CMarketStructure();
   void              Init(const int swingLength, const bool confirmByClose, const bool draw, const string tag);
   void              Reset();
   int               MinBars() const { return(2 * m_len + 3); }
   void              ProcessBar(const MqlRates &r[], const int k, const long seq,
                                SSwing &newHigh, SSwing &newLow, SStructureEvent &evt);

   ENUM_SMC_TREND    Trend() const { return(m_trend); }
   void              LastHigh(SSwing &out) const { out = m_lastHigh; }
   void              LastLow(SSwing &out) const { out = m_lastLow; }
   void              LastEvent(SStructureEvent &out) const { out = m_lastEvent; }
  };

//+------------------------------------------------------------------+
CMarketStructure::CMarketStructure()
  {
   m_len            = 3;
   m_confirmByClose = true;
   m_draw           = false;
   m_tag            = "E";
   Reset();
  }

//+------------------------------------------------------------------+
void CMarketStructure::Init(const int swingLength, const bool confirmByClose, const bool draw, const string tag)
  {
   m_len            = MathMax(1, swingLength);
   m_confirmByClose = confirmByClose;
   m_draw           = draw;
   m_tag            = tag;
   Reset();
  }

//+------------------------------------------------------------------+
void CMarketStructure::Reset()
  {
   m_lastHigh.Reset();
   m_prevHigh.Reset();
   m_lastLow.Reset();
   m_prevLow.Reset();
   m_trend = TREND_UNDEFINED;
   m_lastEvent.Reset();
  }

//+------------------------------------------------------------------+
//| HH + HL = bullish, LH + LL = bearish. Mixed labels keep the       |
//| current trend (BOS/CHoCH are what flip it).                       |
//+------------------------------------------------------------------+
void CMarketStructure::UpdateTrendFromLabels()
  {
   if(!m_lastHigh.valid || !m_lastLow.valid)
      return;
   if(m_lastHigh.label == SWING_HH && m_lastLow.label == SWING_HL)
      m_trend = TREND_BULLISH;
   else
      if(m_lastHigh.label == SWING_LH && m_lastLow.label == SWING_LL)
         m_trend = TREND_BEARISH;
  }

//+------------------------------------------------------------------+
//| Process r[k] as the newest closed bar.                            |
//|  1) Confirm a swing at k + m_len (needs m_len closed bars on both |
//|     sides, all at index >= k, i.e. already closed).               |
//|  2) Check whether r[k] breaks the latest unbroken swing.          |
//+------------------------------------------------------------------+
void CMarketStructure::ProcessBar(const MqlRates &r[], const int k, const long seq,
                                  SSwing &newHigh, SSwing &newLow, SStructureEvent &evt)
  {
   newHigh.Reset();
   newLow.Reset();
   evt.Reset();

   int size = ArraySize(r);
   int c    = k + m_len;            // candidate pivot bar
   if(k < 1 || c + m_len >= size)
      return;

   //--- 1) swing confirmation --------------------------------------
   bool isHigh = true;
   bool isLow  = true;
   for(int j = 1; j <= m_len; j++)
     {
      //--- older side must be strictly lower/higher, newer side may be equal
      //--- (prevents two adjacent equal bars from both becoming pivots)
      if(!(r[c].high > r[c + j].high) || !(r[c].high >= r[c - j].high))
         isHigh = false;
      if(!(r[c].low < r[c + j].low) || !(r[c].low <= r[c - j].low))
         isLow = false;
     }

   if(isHigh)
     {
      SSwing s;
      s.Reset();
      s.valid = true;
      s.price = r[c].high;
      s.time  = r[c].time;
      if(m_lastHigh.valid)
         s.label = (s.price > m_lastHigh.price) ? SWING_HH : SWING_LH;
      m_prevHigh = m_lastHigh;
      m_lastHigh = s;
      newHigh    = s;
      DrawSwing(s, true);
     }
   if(isLow)
     {
      SSwing s;
      s.Reset();
      s.valid = true;
      s.price = r[c].low;
      s.time  = r[c].time;
      if(m_lastLow.valid)
         s.label = (s.price > m_lastLow.price) ? SWING_HL : SWING_LL;
      m_prevLow = m_lastLow;
      m_lastLow = s;
      newLow    = s;
      DrawSwing(s, false);
     }
   if(isHigh || isLow)
      UpdateTrendFromLabels();

   //--- 2) break detection on r[k] ---------------------------------
   double upRef = m_confirmByClose ? r[k].close : r[k].high;
   double dnRef = m_confirmByClose ? r[k].close : r[k].low;

   if(m_lastHigh.valid && !m_lastHigh.broken && upRef > m_lastHigh.price)
     {
      //--- In a bearish trend the latest swing high is the lower high -> CHoCH.
      //--- Otherwise (bullish or undefined) it is a continuation -> BOS.
      evt.type  = (m_trend == TREND_BEARISH) ? BREAK_CHOCH : BREAK_BOS;
      evt.dir   = 1;
      evt.level = m_lastHigh.price;
      evt.swingTime = m_lastHigh.time;
      m_lastHigh.broken = true;
      m_trend = TREND_BULLISH;
     }
   else
      if(m_lastLow.valid && !m_lastLow.broken && dnRef < m_lastLow.price)
        {
         //--- In a bullish trend the latest swing low is the higher low -> CHoCH.
         evt.type  = (m_trend == TREND_BULLISH) ? BREAK_CHOCH : BREAK_BOS;
         evt.dir   = -1;
         evt.level = m_lastLow.price;
         evt.swingTime = m_lastLow.time;
         m_lastLow.broken = true;
         m_trend = TREND_BEARISH;
        }

   if(evt.dir != 0)
     {
      evt.valid     = true;
      evt.breakTime = r[k].time;
      evt.breakHigh = r[k].high;
      evt.breakLow  = r[k].low;
      evt.seq       = seq;
      m_lastEvent   = evt;
      DrawBreak(evt);
     }
  }

//+------------------------------------------------------------------+
//| Swing label text ("HH", "LL", ...) above highs / below lows.      |
//+------------------------------------------------------------------+
void CMarketStructure::DrawSwing(const SSwing &s, const bool isHigh) const
  {
   if(!m_draw || !g_SMC_Draw)
      return;
   string text = "";
   switch(s.label)
     {
      case SWING_HH: text = "HH"; break;
      case SWING_LH: text = "LH"; break;
      case SWING_HL: text = "HL"; break;
      case SWING_LL: text = "LL"; break;
      default:       text = isHigh ? "H" : "L"; break;
     }
   string name = SMCKZ_PREFIX + "SW_" + m_tag + (isHigh ? "H_" : "L_") + IntegerToString((long)s.time);
   SMC_DrawText(name, s.time, s.price, text, isHigh ? clrTomato : clrMediumSeaGreen,
                isHigh ? ANCHOR_LOWER : ANCHOR_UPPER, 8);
  }

//+------------------------------------------------------------------+
//| Horizontal line from the broken swing to the breaking candle.     |
//+------------------------------------------------------------------+
void CMarketStructure::DrawBreak(const SStructureEvent &e) const
  {
   if(!m_draw || !g_SMC_Draw)
      return;
   string kind = (e.type == BREAK_CHOCH) ? "CHoCH" : "BOS";
   color  clr  = (e.dir > 0) ? clrDodgerBlue : clrOrangeRed;
   string base = SMCKZ_PREFIX + "BRK_" + m_tag + "_" + IntegerToString((long)e.breakTime);
   SMC_DrawTrend(base, e.swingTime, e.level, e.breakTime, e.level, clr,
                 (e.type == BREAK_CHOCH) ? STYLE_DASH : STYLE_SOLID, 1);
   datetime mid = e.swingTime + (e.breakTime - e.swingTime) / 2;
   SMC_DrawText(base + "_T", mid, e.level, kind, clr, (e.dir > 0) ? ANCHOR_LOWER : ANCHOR_UPPER, 8);
  }

#endif // SMCKZ_STRUCTURE_MQH
