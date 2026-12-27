//+------------------------------------------------------------------+
//|                                                    AB_Config.mqh |
//|  SMC_AdaptiveBreakout_EA - constants, enums and shared structs.   |
//|  No strings and no dynamic arrays, so structs copy with '='.      |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Config.mqh         |
//+------------------------------------------------------------------+
#ifndef SMCAB_CONFIG_MQH
#define SMCAB_CONFIG_MQH

#define SMCAB_PREFIX        "SMCAB_"
#define SMCAB_DASH_PREFIX   "SMCAB_DB_"
#define SMCAB_COMMENT_TAG   "SMCAB"
#define AB_LAYERS           5
#define AB_KZ_ASIA          0
#define AB_KZ_LONDON        1
#define AB_KZ_NEWYORK       2
#define AB_KZ_COUNT         3

//+------------------------------------------------------------------+
//| Enumerations. The comment after each value is the Inputs-tab text.|
//+------------------------------------------------------------------+
enum ENUM_AB_TREND
  {
   ABT_BEARISH   = -1,   // Bearish
   ABT_UNDEFINED = 0,    // Flat / undefined
   ABT_BULLISH   = 1     // Bullish
  };

enum ENUM_AB_SWING_LABEL
  {
   ABW_NONE = 0,
   ABW_HH   = 1,
   ABW_LH   = 2,
   ABW_HL   = 3,
   ABW_LL   = 4
  };

enum ENUM_AB_BREAK
  {
   ABB_NONE  = 0,
   ABB_BOS   = 1,
   ABB_CHOCH = 2
  };

enum ENUM_AB_LEVEL_MODE
  {
   LVL_MICRO_RANGE   = 0, // MICRO_RANGE - last N bars plus the live bar
   LVL_FAST_SWING    = 1, // FAST_SWING - short fractal swings
   LVL_DONCHIAN      = 2, // DONCHIAN - N-bar channel
   LVL_SESSION_RANGE = 3, // SESSION_RANGE - Asia or previous session
   LVL_PREV_DAY      = 4  // PREV_DAY - previous day high / low
  };

enum ENUM_AB_SESSION_SOURCE
  {
   SSRC_ASIA     = 0,    // Asia session high / low
   SSRC_PREVIOUS = 1     // Most recently completed session
  };

enum ENUM_AB_BIAS_MODE
  {
   BIAS_NONE            = 0, // NONE - both sides, OCO decides
   BIAS_FAST            = 1, // FAST - M15 EMA slope + M15 structure
   BIAS_STRUCT_OVERRIDE = 2, // STRUCTURE_OVERRIDE - H1, M5 break can override
   BIAS_SLOW            = 3  // SLOW - H1 structure only
  };

enum ENUM_AB_BIAS_ACTION
  {
   BA_BLOCK  = 0,        // BLOCK_COUNTER - no counter-bias side
   BA_REDUCE = 1,        // REDUCE_COUNTER - layers 1-N at a smaller size
   BA_IGNORE = 2         // IGNORE - bias is display-only
  };

enum ENUM_AB_PRESET
  {
   PRE_AGGRESSIVE = 0,   // AGGRESSIVE - no bias, no filters
   PRE_BALANCED   = 1,   // BALANCED - FAST bias, reduce counter, momentum
   PRE_STRICT     = 2    // STRICT - override bias, block counter, all SMC filters
  };

enum ENUM_AB_SIDES
  {
   SIDE_BOTH      = 0,   // BOTH
   SIDE_BUY_ONLY  = 1,   // BUY_ONLY
   SIDE_SELL_ONLY = 2    // SELL_ONLY
  };

enum ENUM_AB_SL_MODE
  {
   SLM_OPPOSITE_LEVEL = 0, // OPPOSITE_LEVEL
   SLM_ATR            = 1, // ATR from Layer 1
   SLM_FIXED_POINTS   = 2  // FIXED_POINTS
  };

enum ENUM_AB_TP_MODE
  {
   TPM_PER_LAYER  = 0,   // PER_LAYER
   TPM_ALL_SAME_R = 1    // ALL_SAME_R
  };

enum ENUM_AB_SAME_R
  {
   SAMER_1R = 1,         // 1R
   SAMER_2R = 2,         // 2R
   SAMER_3R = 3          // 3R
  };

enum ENUM_AB_TRAIL
  {
   TRM_NONE        = 0,  // NONE
   TRM_ATR         = 1,  // ATR
   TRM_SWING       = 2,  // SWING (behind the latest M5 swing)
   TRM_CHANDELIER  = 3   // CHANDELIER
  };

enum ENUM_AB_LOT_MODE
  {
   LOTM_FIXED_LADDER = 0, // FIXED_LADDER - lots exactly as typed
   LOTM_RISK_SCALED  = 1  // RISK_SCALED_LADDER - weights 1:2:3:4:9
  };

enum ENUM_AB_NEWS_TZ
  {
   NTZ_NEWYORK = 0,      // New York time
   NTZ_SERVER  = 1       // Broker server time
  };

enum ENUM_AB_RSI_TRIGGER
  {
   RSI_TRIG_BAR_CLOSE = 0, // BAR_CLOSE - closed bar only
   RSI_TRIG_INTRABAR  = 1  // INTRABAR - live RSI after a hold
  };

enum ENUM_AB_RSI_LOT
  {
   RSI_LOT_FIXED  = 0,     // FIXED - lots exactly as typed
   RSI_LOT_SCALED = 1      // RISK_SCALED - weights 1:3:9:27:81
  };

enum ENUM_AB_RSI_TP
  {
   RSI_TP_PER_LAYER = 0,   // PER_LAYER - 1R/1R/2R/2R/3R
   RSI_TP_BASKET    = 1    // BASKET - close 1/3 at 1R, 1/3 at 2R, rest at 3R
  };

enum ENUM_AB_CONFLICT
  {
   AB_CONFLICT_HEDGE    = 0, // ALLOW_HEDGE
   AB_CONFLICT_BLOCK    = 1, // BLOCK_OPPOSITE
   AB_CONFLICT_BREAKOUT = 2  // PRIORITY_BREAKOUT
  };

//--- Life cycle of one side of a signal.
enum ENUM_AB_LEG_STATE
  {
   AB_LEG_IDLE        = 0, // Not placed
   AB_LEG_ARMED       = 1, // Pendings at the level, trailing entry off
   AB_LEG_TRAIL_ENTRY = 2, // Pendings following price
   AB_LEG_PARTIAL     = 3, // Some layers filled
   AB_LEG_ACTIVE      = 4, // Remaining layers are positions
   AB_LEG_BE          = 5, // Stop moved to break-even
   AB_LEG_TRAILING    = 6, // Trailing stop has moved the SL
   AB_LEG_CLOSED      = 7, // Flat (TP / SL / time / manual)
   AB_LEG_EXPIRED     = 8, // Pendings expired with no fill
   AB_LEG_CANCELLED   = 9  // Deleted (OCO, gate, stale give-up)
  };

enum ENUM_AB_SKIP
  {
   AB_SKIP_SPREAD   = 0,
   AB_SKIP_RISK     = 1,
   AB_SKIP_MARGIN   = 2,
   AB_SKIP_BIAS     = 3,
   AB_SKIP_SESSION  = 4,
   AB_SKIP_RANGE    = 5,
   AB_SKIP_LIMITS   = 6,
   AB_SKIP_NEWS     = 7,
   AB_SKIP_LEVEL    = 8,
   AB_SKIP_RSI      = 9,
   AB_SKIP_FILTER   = 10,
   AB_SKIP_BROKER   = 11,
   AB_SKIP_COUNT    = 12
  };

//+------------------------------------------------------------------+
//| Shared structs                                                    |
//+------------------------------------------------------------------+
struct SABSwing
  {
   bool                 valid;
   double               price;
   datetime             time;
   ENUM_AB_SWING_LABEL  label;
   bool                 broken;
   void                 Reset() { valid = false; price = 0.0; time = 0; label = ABW_NONE; broken = false; }
  };

struct SABBreak
  {
   bool              valid;
   ENUM_AB_BREAK     type;
   int               dir;
   double            level;
   datetime          swingTime;
   datetime          breakTime;
   long              seq;
   void              Reset() { valid = false; type = ABB_NONE; dir = 0; level = 0.0; swingTime = 0; breakTime = 0; seq = 0; }
  };

struct SABSessionRange
  {
   bool              valid;
   long              key;
   datetime          startTime;
   datetime          endTime;
   double            high;
   double            low;
   void              Reset() { valid = false; key = 0; startTime = 0; endTime = 0; high = 0.0; low = 0.0; }
  };

//--- Levels for both sides. rangeFiltered = Min/MaxRangeATR apply (not PREV_DAY / session).
struct SABLevelSet
  {
   bool              buyValid;
   double            buyLevel;
   bool              sellValid;
   double            sellLevel;
   bool              rangeValid;
   bool              rangeFiltered;
   double            rangeHigh;
   double            rangeLow;
   datetime          fromTime;
   void              Reset()
     {
      buyValid = false; buyLevel = 0.0; sellValid = false; sellLevel = 0.0;
      rangeValid = false; rangeFiltered = true; rangeHigh = 0.0; rangeLow = 0.0; fromTime = 0;
     }
  };

//--- One side's prices before lot sizing. lots are filled in by the risk manager.
struct SABLayerPlan
  {
   int               dir;
   double            level;
   double            anchor;          // furthest entry allowed (level +/- buffer)
   double            l1;
   double            sl;
   double            R;
   double            entry[AB_LAYERS];
   double            tp[AB_LAYERS];
   double            tpR[AB_LAYERS];
   bool              usable[AB_LAYERS];
   bool              reduced;         // counter-bias: fewer layers, smaller size
   void              Reset()
     {
      dir = 0; level = 0.0; anchor = 0.0; l1 = 0.0; sl = 0.0; R = 0.0; reduced = false;
      for(int i = 0; i < AB_LAYERS; i++)
        {
         entry[i] = 0.0; tp[i] = 0.0; tpR[i] = 0.0; usable[i] = false;
        }
     }
  };

//--- Volume constraints passed into the pure sizing math (also used by the self-test).
struct SABVolRules
  {
   double            vmin;
   double            vmax;
   double            vstep;
  };

//--- Resolved filter set (preset or custom inputs).
struct SABFilterSet
  {
   ENUM_AB_BIAS_MODE   mode;
   ENUM_AB_BIAS_ACTION action;
   bool                momentum;
   bool                rsi;
   bool                fvg;
   bool                ob;
   bool                sweep;
   bool                bos;
  };

//--- One side of a signal. Static arrays only, so '=' is a safe copy.
struct SABLeg
  {
   long                id;
   int                 dir;
   ENUM_AB_LEG_STATE   state;
   double              level;
   double              anchor;
   double              l1Entry;
   double              sl;
   double              R;
   double              curSL;
   double              extreme;       // best price since the fill (chandelier / time stop)
   datetime            extremeBar;    // trade-timeframe bar that last improved extreme
   double              lots[AB_LAYERS];
   double              entry[AB_LAYERS];
   double              tp[AB_LAYERS];
   double              tpR[AB_LAYERS];
   bool                layerOn[AB_LAYERS];
   int                 rearms;
   int                 failStreak;
   bool                reduced;
   bool                beDone;
   datetime            armedAt;
   datetime            filledAt;
   datetime            lastModify;
   void                Reset()
     {
      id = 0; dir = 0; state = AB_LEG_IDLE; level = 0.0; anchor = 0.0; l1Entry = 0.0;
      sl = 0.0; R = 0.0; curSL = 0.0; extreme = 0.0; extremeBar = 0; rearms = 0; failStreak = 0;
      reduced = false; beDone = false; armedAt = 0; filledAt = 0; lastModify = 0;
      for(int i = 0; i < AB_LAYERS; i++)
        {
         lots[i] = 0.0; entry[i] = 0.0; tp[i] = 0.0; tpR[i] = 0.0; layerOn[i] = false;
        }
     }
  };

//--- Ladder weights 1, 2, 3, 4, 9. Layer 1 is the smallest and the closest to price.
double AB_LayerWeight(const int index)
  {
   if(index == 0) return(1.0);
   if(index == 1) return(2.0);
   if(index == 2) return(3.0);
   if(index == 3) return(4.0);
   if(index == 4) return(9.0);
   return(0.0);
  }

bool AB_IsFinal(const ENUM_AB_LEG_STATE state)
  {
   return(state == AB_LEG_CLOSED || state == AB_LEG_EXPIRED || state == AB_LEG_CANCELLED);
  }

#endif // SMCAB_CONFIG_MQH
