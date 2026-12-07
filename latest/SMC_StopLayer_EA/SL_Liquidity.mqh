//+------------------------------------------------------------------+
//|                                                 SL_Liquidity.mqh |
//|  Liquidity pools (swing highs/lows, previous day H/L, Asia H/L)   |
//|  and sweep detection: wick through a level, close back inside.    |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Liquidity.mqh             |
//+------------------------------------------------------------------+
#ifndef SMCSL_LIQUIDITY_MQH
#define SMCSL_LIQUIDITY_MQH

#include "SL_Utils.mqh"

//--- One resting-liquidity level.
struct SSLLiqLevel
  {
   double            price;
   datetime          time;
   int               side;       // +1 buy-side (above highs), -1 sell-side (below lows)
   bool              active;
  };

//+------------------------------------------------------------------+
//| CSLLiquidity                                                      |
//+------------------------------------------------------------------+
class CSLLiquidity
  {
private:
   SSLLiqLevel       m_levels[];
   int               m_maxLevels;
   bool              m_draw;
   //--- previous server day high / low
   long              m_dayKey;
   double            m_dayHigh;
   double            m_dayLow;
   bool              m_pdValid;
   double            m_pdh;
   double            m_pdl;
   bool              m_pdhTaken;
   bool              m_pdlTaken;
   //--- latest completed Asia session
   long              m_asiaKey;
   double            m_asiaHigh;
   double            m_asiaLow;
   bool              m_asiaHighTaken;
   bool              m_asiaLowTaken;
   //--- latest sweep per direction: [0] bullish, [1] bearish
   SSLSweep          m_last[2];

   bool              TestSellSide(const MqlRates &bar, const double level, bool &taken) const;
   bool              TestBuySide(const MqlRates &bar, const double level, bool &taken) const;
   void              RecordSweep(const int dir, const MqlRates &bar, const double level, const long seq);

public:
                     CSLLiquidity();
   void              Init(const int maxLevels, const bool draw);
   void              Reset();
   void              SetAsiaRange(const SSLSessionRange &asia);
   void              ProcessBar(const MqlRates &bar, const long seq);
   void              AddSwing(const SSLSwing &s, const int side);
   bool              SweepWithin(const int dir, const long seqNow, const int bars) const;
  };

//+------------------------------------------------------------------+
CSLLiquidity::CSLLiquidity()
  {
   m_maxLevels = 40;
   m_draw      = false;
   Reset();
  }

void CSLLiquidity::Init(const int maxLevels, const bool draw)
  {
   m_maxLevels = MathMax(4, maxLevels);
   m_draw      = draw;
   Reset();
  }

void CSLLiquidity::Reset()
  {
   ArrayResize(m_levels, 0);
   m_dayKey        = -1;
   m_dayHigh       = 0.0;
   m_dayLow        = 0.0;
   m_pdValid       = false;
   m_pdh           = 0.0;
   m_pdl           = 0.0;
   m_pdhTaken      = false;
   m_pdlTaken      = false;
   m_asiaKey       = -1;
   m_asiaHigh      = 0.0;
   m_asiaLow       = 0.0;
   m_asiaHighTaken = false;
   m_asiaLowTaken  = false;
   m_last[0].Reset();
   m_last[1].Reset();
  }

//+------------------------------------------------------------------+
//| Register the latest completed Asia range (once per session).      |
//+------------------------------------------------------------------+
void CSLLiquidity::SetAsiaRange(const SSLSessionRange &asia)
  {
   if(!asia.valid || asia.key == m_asiaKey)
      return;
   m_asiaKey       = asia.key;
   m_asiaHigh      = asia.high;
   m_asiaLow       = asia.low;
   m_asiaHighTaken = false;
   m_asiaLowTaken  = false;
  }

//+------------------------------------------------------------------+
//| Sell-side level (below lows): true = bullish sweep (wick below,   |
//| close back above). Any wick below marks the level as taken.       |
//+------------------------------------------------------------------+
bool CSLLiquidity::TestSellSide(const MqlRates &bar, const double level, bool &taken) const
  {
   if(taken || bar.low >= level)
      return(false);
   taken = true;
   return(bar.close > level);
  }

//--- Buy-side level (above highs): mirror of TestSellSide.
bool CSLLiquidity::TestBuySide(const MqlRates &bar, const double level, bool &taken) const
  {
   if(taken || bar.high <= level)
      return(false);
   taken = true;
   return(bar.close < level);
  }

//+------------------------------------------------------------------+
//| Remember the sweep and draw an arrow at the wick.                 |
//+------------------------------------------------------------------+
void CSLLiquidity::RecordSweep(const int dir, const MqlRates &bar, const double level, const long seq)
  {
   SSLSweep s;
   s.Reset();
   s.valid = true;
   s.dir   = dir;
   s.wick  = (dir > 0) ? bar.low : bar.high;
   s.level = level;
   s.time  = bar.time;
   s.seq   = seq;
   m_last[dir > 0 ? 0 : 1] = s;
   if(!g_SL_Draw || !m_draw)
      return;
   string name = SMCSL_PREFIX + "SWP_" + IntegerToString((long)bar.time) + (dir > 0 ? "_B" : "_S");
   color  clr  = (dir > 0) ? clrLime : clrMagenta;
   SL_DrawArrow(name, bar.time, s.wick, (dir > 0) ? 233 : 234, clr, (dir > 0) ? ANCHOR_TOP : ANCHOR_BOTTOM);
  }

//+------------------------------------------------------------------+
//| Feed one closed bar: test every pool, then roll the daily H/L.    |
//+------------------------------------------------------------------+
void CSLLiquidity::ProcessBar(const MqlRates &bar, const long seq)
  {
   for(int i = ArraySize(m_levels) - 1; i >= 0; i--)
     {
      if(!m_levels[i].active || m_levels[i].time >= bar.time)
         continue;
      bool taken = false;
      bool swept = (m_levels[i].side < 0) ? TestSellSide(bar, m_levels[i].price, taken)
                                          : TestBuySide(bar, m_levels[i].price, taken);
      if(taken)
         m_levels[i].active = false;
      if(swept)
         RecordSweep(-m_levels[i].side, bar, m_levels[i].price, seq);
     }

   if(m_pdValid)
     {
      if(TestSellSide(bar, m_pdl, m_pdlTaken))
         RecordSweep(1, bar, m_pdl, seq);
      if(TestBuySide(bar, m_pdh, m_pdhTaken))
         RecordSweep(-1, bar, m_pdh, seq);
     }
   if(m_asiaKey >= 0)
     {
      if(TestSellSide(bar, m_asiaLow, m_asiaLowTaken))
         RecordSweep(1, bar, m_asiaLow, seq);
      if(TestBuySide(bar, m_asiaHigh, m_asiaHighTaken))
         RecordSweep(-1, bar, m_asiaHigh, seq);
     }

   //--- roll the server day AFTER testing, so a day never tests its own range
   long day = (long)(bar.time / 86400);
   if(day != m_dayKey)
     {
      if(m_dayKey >= 0)
        {
         m_pdValid  = true;
         m_pdh      = m_dayHigh;
         m_pdl      = m_dayLow;
         m_pdhTaken = false;
         m_pdlTaken = false;
        }
      m_dayKey  = day;
      m_dayHigh = bar.high;
      m_dayLow  = bar.low;
     }
   else
     {
      m_dayHigh = MathMax(m_dayHigh, bar.high);
      m_dayLow  = MathMin(m_dayLow, bar.low);
     }
  }

//+------------------------------------------------------------------+
//| A confirmed swing becomes a pool (oldest dropped when full).      |
//+------------------------------------------------------------------+
void CSLLiquidity::AddSwing(const SSLSwing &s, const int side)
  {
   if(!s.valid)
      return;
   int n = ArraySize(m_levels);
   int w = 0;
   for(int i = 0; i < n; i++)                       // compact out taken levels
      if(m_levels[i].active)
        {
         if(w != i)
            m_levels[w] = m_levels[i];
         w++;
        }
   n = w;
   if(n >= m_maxLevels)
     {
      for(int i = 1; i < n; i++)
         m_levels[i - 1] = m_levels[i];
      n--;
     }
   ArrayResize(m_levels, n + 1);
   m_levels[n].price  = s.price;
   m_levels[n].time   = s.time;
   m_levels[n].side   = side;
   m_levels[n].active = true;
  }

//+------------------------------------------------------------------+
//| A sweep in direction dir within the last N bars?                  |
//| dir +1 = sell-side liquidity swept (needed before a BUY breakout),|
//| dir -1 = buy-side liquidity swept (needed before a SELL breakout).|
//+------------------------------------------------------------------+
bool CSLLiquidity::SweepWithin(const int dir, const long seqNow, const int bars) const
  {
   int i = (dir > 0) ? 0 : 1;
   if(!m_last[i].valid)
      return(false);
   return(seqNow - m_last[i].seq < bars);
  }

#endif // SMCSL_LIQUIDITY_MQH
