//+------------------------------------------------------------------+
//|                                                    Liquidity.mqh |
//|  Liquidity pools (swing / equal highs-lows, previous day H/L,     |
//|  Asia H/L) and sweep detection (wick through, close back inside). |
//|  Install path: MQL5/Include/SMC_KillZone/Liquidity.mqh            |
//+------------------------------------------------------------------+
#ifndef SMCKZ_LIQUIDITY_MQH
#define SMCKZ_LIQUIDITY_MQH

#include <SMC_KillZone/Common.mqh>

struct SLiquidityConfig
  {
   bool              useSwings;       // previous swing highs/lows
   bool              useEqual;        // equal highs/lows
   bool              usePrevDay;      // previous day high/low
   bool              useAsia;         // Asia session high/low
   double            equalTolerance;  // price distance treated as "equal"
   int               maxLevels;       // max stored swing levels
  };

//+------------------------------------------------------------------+
//| CLiquidityManager                                                 |
//+------------------------------------------------------------------+
class CLiquidityManager
  {
private:
   SLiquidityConfig  m_cfg;
   SLiqLevel         m_levels[];       // swing / equal levels

   //--- previous-day tracking (server days)
   long              m_dayKey;
   double            m_dayHigh;
   double            m_dayLow;
   bool              m_pdValid;
   double            m_pdh;
   double            m_pdl;
   bool              m_pdhTaken;
   bool              m_pdlTaken;

   //--- Asia range tracking
   long              m_asiaKey;
   double            m_asiaHigh;
   double            m_asiaLow;
   bool              m_asiaHighTaken;
   bool              m_asiaLowTaken;

   SSweep            m_lastBull;
   SSweep            m_lastBear;

   bool              TestSellSide(const MqlRates &bar, const double level, bool &taken);
   bool              TestBuySide(const MqlRates &bar, const double level, bool &taken);
   void              RecordSweep(const int dir, const MqlRates &bar, const double level,
                                 const ENUM_LIQ_TYPE type, const long seq);
   void              AddLevel(const double price, const datetime time, const int side);

public:
                     CLiquidityManager();
   void              Init(const SLiquidityConfig &cfg);
   void              Reset();
   void              SetAsiaRange(const SSessionRange &asia);
   void              ProcessBar(const MqlRates &bar, const long seq);
   void              AddSwing(const SSwing &s, const int side);
   bool              GetValidSweep(const int dir, const long currentSeq, const int validityBars, SSweep &out) const;
   void              ConsumeSweep(const int dir);
   bool              LastSweep(const int dir, SSweep &out) const;
   int               ActiveLevels() const;
  };

//+------------------------------------------------------------------+
CLiquidityManager::CLiquidityManager()
  {
   m_cfg.useSwings      = true;
   m_cfg.useEqual       = true;
   m_cfg.usePrevDay     = true;
   m_cfg.useAsia        = true;
   m_cfg.equalTolerance = 0.0;
   m_cfg.maxLevels      = 40;
   Reset();
  }

void CLiquidityManager::Init(const SLiquidityConfig &cfg)
  {
   m_cfg = cfg;
   if(m_cfg.maxLevels < 4)
      m_cfg.maxLevels = 4;
   Reset();
  }

void CLiquidityManager::Reset()
  {
   ArrayResize(m_levels, 0);
   m_dayKey   = -1;
   m_dayHigh  = 0.0;
   m_dayLow   = 0.0;
   m_pdValid  = false;
   m_pdh      = 0.0;
   m_pdl      = 0.0;
   m_pdhTaken = false;
   m_pdlTaken = false;
   m_asiaKey  = -1;
   m_asiaHigh = 0.0;
   m_asiaLow  = 0.0;
   m_asiaHighTaken = false;
   m_asiaLowTaken  = false;
   m_lastBull.Reset();
   m_lastBear.Reset();
  }

//+------------------------------------------------------------------+
//| Register the latest completed Asia range (call before ProcessBar).|
//+------------------------------------------------------------------+
void CLiquidityManager::SetAsiaRange(const SSessionRange &asia)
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
//| Sell-side level (below lows). Returns true on a bullish sweep:    |
//| wick below the level and close back above it. A close below the  |
//| level means the liquidity was simply taken (no sweep).            |
//+------------------------------------------------------------------+
bool CLiquidityManager::TestSellSide(const MqlRates &bar, const double level, bool &taken)
  {
   if(taken || bar.low >= level)
      return(false);
   taken = true;
   return(bar.close > level);
  }

//+------------------------------------------------------------------+
//| Buy-side level (above highs). Mirror of TestSellSide.             |
//+------------------------------------------------------------------+
bool CLiquidityManager::TestBuySide(const MqlRates &bar, const double level, bool &taken)
  {
   if(taken || bar.high <= level)
      return(false);
   taken = true;
   return(bar.close < level);
  }

//+------------------------------------------------------------------+
//| Keep the most extreme sweep of this bar and draw it.              |
//+------------------------------------------------------------------+
void CLiquidityManager::RecordSweep(const int dir, const MqlRates &bar, const double level,
                                    const ENUM_LIQ_TYPE type, const long seq)
  {
   SSweep s;
   s.Reset();
   s.valid = true;
   s.dir   = dir;
   s.wick  = (dir > 0) ? bar.low : bar.high;
   s.level = level;
   s.time  = bar.time;
   s.seq   = seq;
   s.type  = type;

   if(dir > 0)
     {
      //--- if several sell-side levels were swept by the same candle keep the lowest one
      if(m_lastBull.valid && m_lastBull.seq == seq && m_lastBull.level <= level)
         return;
      m_lastBull = s;
     }
   else
     {
      if(m_lastBear.valid && m_lastBear.seq == seq && m_lastBear.level >= level)
         return;
      m_lastBear = s;
     }

   if(!g_SMC_Draw)
      return;
   string name = SMCKZ_PREFIX + "SWP_" + IntegerToString((long)bar.time) + (dir > 0 ? "_B" : "_S");
   color  clr  = (dir > 0) ? clrLime : clrMagenta;
   SMC_DrawArrow(name, bar.time, s.wick, (dir > 0) ? 233 : 234, clr, (dir > 0) ? ANCHOR_TOP : ANCHOR_BOTTOM);
   SMC_DrawText(name + "_T", bar.time, s.wick, "SWEEP", clr, (dir > 0) ? ANCHOR_UPPER : ANCHOR_LOWER, 7);
  }

//+------------------------------------------------------------------+
//| Feed one closed bar: detect sweeps of every active pool, then     |
//| roll the daily high/low.                                          |
//+------------------------------------------------------------------+
void CLiquidityManager::ProcessBar(const MqlRates &bar, const long seq)
  {
   //--- swing / equal levels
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
         RecordSweep(-m_levels[i].side, bar, m_levels[i].price, m_levels[i].type, seq);
     }

   //--- previous day high / low
   if(m_cfg.usePrevDay && m_pdValid)
     {
      if(TestSellSide(bar, m_pdl, m_pdlTaken))
         RecordSweep(1, bar, m_pdl, LIQ_PDHL, seq);
      if(TestBuySide(bar, m_pdh, m_pdhTaken))
         RecordSweep(-1, bar, m_pdh, LIQ_PDHL, seq);
     }

   //--- Asia high / low (latest completed Asia session)
   if(m_cfg.useAsia && m_asiaKey >= 0)
     {
      if(TestSellSide(bar, m_asiaLow, m_asiaLowTaken))
         RecordSweep(1, bar, m_asiaLow, LIQ_ASIA, seq);
      if(TestBuySide(bar, m_asiaHigh, m_asiaHighTaken))
         RecordSweep(-1, bar, m_asiaHigh, LIQ_ASIA, seq);
     }

   //--- roll the server day AFTER testing, so today's bars never test today's own range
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
//| A new confirmed swing becomes a liquidity level. If it is within  |
//| tolerance of an existing active level on the same side, the two   |
//| merge into one "equal highs/lows" level.                          |
//+------------------------------------------------------------------+
void CLiquidityManager::AddSwing(const SSwing &s, const int side)
  {
   if(!s.valid || (!m_cfg.useSwings && !m_cfg.useEqual))
      return;

   if(m_cfg.useEqual && m_cfg.equalTolerance > 0.0)
     {
      for(int i = ArraySize(m_levels) - 1; i >= 0; i--)
        {
         if(!m_levels[i].active || m_levels[i].side != side)
            continue;
         if(MathAbs(m_levels[i].price - s.price) <= m_cfg.equalTolerance)
           {
            m_levels[i].type  = LIQ_EQUAL;
            m_levels[i].price = (side > 0) ? MathMax(m_levels[i].price, s.price)
                                           : MathMin(m_levels[i].price, s.price);
            if(g_SMC_Draw)
              {
               string name = SMCKZ_PREFIX + "EQ_" + IntegerToString((long)s.time);
               SMC_DrawTrend(name, m_levels[i].time, m_levels[i].price, s.time, m_levels[i].price,
                             clrGold, STYLE_DOT, 1);
               SMC_DrawText(name + "_T", s.time, m_levels[i].price, (side > 0) ? "EQH" : "EQL",
                            clrGold, (side > 0) ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER, 7);
              }
            return;
           }
        }
     }
   if(m_cfg.useSwings)
      AddLevel(s.price, s.time, side);
  }

//+------------------------------------------------------------------+
//| Append a level, dropping the oldest when the list is full.        |
//+------------------------------------------------------------------+
void CLiquidityManager::AddLevel(const double price, const datetime time, const int side)
  {
   int n = ArraySize(m_levels);
   //--- first compact out inactive levels
   int w = 0;
   for(int i = 0; i < n; i++)
     {
      if(m_levels[i].active)
        {
         if(w != i)
            m_levels[w] = m_levels[i];
         w++;
        }
     }
   n = w;
   if(n >= m_cfg.maxLevels)
     {
      for(int i = 1; i < n; i++)
         m_levels[i - 1] = m_levels[i];
      n--;
     }
   ArrayResize(m_levels, n + 1);
   m_levels[n].price  = price;
   m_levels[n].time   = time;
   m_levels[n].side   = side;
   m_levels[n].type   = LIQ_SWING;
   m_levels[n].active = true;
  }

//+------------------------------------------------------------------+
//| Latest unconsumed sweep in direction dir that is still recent.    |
//+------------------------------------------------------------------+
bool CLiquidityManager::GetValidSweep(const int dir, const long currentSeq, const int validityBars, SSweep &out) const
  {
   if(dir > 0)
      out = m_lastBull;
   else
      out = m_lastBear;
   if(!out.valid || out.consumed)
      return(false);
   return(currentSeq - out.seq <= validityBars);
  }

//+------------------------------------------------------------------+
//| Mark the sweep as used so one sweep cannot trigger many setups.   |
//+------------------------------------------------------------------+
void CLiquidityManager::ConsumeSweep(const int dir)
  {
   if(dir > 0)
      m_lastBull.consumed = true;
   else
      m_lastBear.consumed = true;
  }

bool CLiquidityManager::LastSweep(const int dir, SSweep &out) const
  {
   if(dir > 0)
      out = m_lastBull;
   else
      out = m_lastBear;
   return(out.valid);
  }

int CLiquidityManager::ActiveLevels() const
  {
   int cnt = 0;
   for(int i = 0; i < ArraySize(m_levels); i++)
      if(m_levels[i].active)
         cnt++;
   return(cnt);
  }

#endif // SMCKZ_LIQUIDITY_MQH
