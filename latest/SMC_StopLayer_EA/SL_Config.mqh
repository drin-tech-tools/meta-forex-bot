//+------------------------------------------------------------------+
//|                                                    SL_Config.mqh |
//|  SMC_StopLayer_EA - constants, enumerations and shared structs.   |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Config.mqh                |
//+------------------------------------------------------------------+
#ifndef SMCSL_CONFIG_MQH
#define SMCSL_CONFIG_MQH

//--- Every chart object starts with this prefix so OnDeinit can delete them all.
#define SMCSL_PREFIX        "SMCSL_"
//--- Dashboard objects have their own prefix so old-object pruning never touches them.
#define SMCSL_DASH_PREFIX   "SMCSL_DB_"
//--- Order comment format: "SMCSL|S0007|L3" (signal id 7, layer 3).
#define SMCSL_COMMENT_TAG   "SMCSL"
//--- Number of layered stop orders per side of a signal.
#define SL_LAYERS           5
//--- Pending ladders follow a moved level only when it moved at least this many ATR
//--- (a rolling range box shifts by a few points on most bars).
#define SL_REPRICE_MIN_ATR  0.10
//--- Session (kill zone) indexes.
#define SL_KZ_ASIA          0
#define SL_KZ_LONDON        1
#define SL_KZ_NEWYORK       2
#define SL_KZ_COUNT         3

//+------------------------------------------------------------------+
//| Enumerations. The trailing comment of each value is the text the  |
//| Inputs tab shows.                                                 |
//+------------------------------------------------------------------+
enum ENUM_SL_TREND
  {
   SLT_BEARISH   = -1,   // Bearish (LH / LL)
   SLT_UNDEFINED = 0,    // Undefined
   SLT_BULLISH   = 1     // Bullish (HH / HL)
  };

enum ENUM_SL_SWING_LABEL
  {
   SWL_NONE = 0,         // First swing (nothing to compare with)
   SWL_HH   = 1,         // Higher high
   SWL_LH   = 2,         // Lower high
   SWL_HL   = 3,         // Higher low
   SWL_LL   = 4          // Lower low
  };

enum ENUM_SL_BREAK
  {
   BRK_NONE  = 0,        // None
   BRK_BOS   = 1,        // Break of structure (continuation)
   BRK_CHOCH = 2         // Change of character (reversal)
  };

enum ENUM_SL_LEVEL_MODE
  {
   LVL_SWING_LEVELS  = 0, // SWING_LEVELS - last unbroken swing high / low
   LVL_RANGE_BOX     = 1, // RANGE_BOX - highest high / lowest low of RangeBars
   LVL_SESSION_RANGE = 2, // SESSION_RANGE - Asia (or previous session) high / low
   LVL_PREV_DAY      = 3  // PREV_DAY - previous day high / low
  };

enum ENUM_SL_SESSION_SOURCE
  {
   SSRC_ASIA     = 0,    // Asia session high / low
   SSRC_PREVIOUS = 1     // Most recently completed session (Asia / London / New York)
  };

enum ENUM_SL_BUFFER_MODE
  {
   BUFM_POINTS = 0,      // Fixed points
   BUFM_ATR    = 1       // Multiple of ATR(14)
  };

enum ENUM_SL_STRICTNESS
  {
   STR_AGGRESSIVE = 0,   // AGGRESSIVE - breakout levels only
   STR_BALANCED   = 1,   // BALANCED - levels + HTF bias
   STR_STRICT     = 2    // STRICT - levels + HTF + BOS/CHoCH + FVG + sweep
  };

enum ENUM_SL_SPACING
  {
   SPC_SAME_PRICE = 0,   // SAME_PRICE - all layers at the breakout price
   SPC_STAGGERED  = 1    // STAGGERED - each layer further in the trade direction
  };

enum ENUM_SL_SIDES
  {
   SIDE_BOTH      = 0,   // BOTH - buy stops and sell stops
   SIDE_BUY_ONLY  = 1,   // BUY_ONLY
   SIDE_SELL_ONLY = 2    // SELL_ONLY
  };

enum ENUM_SL_SL_MODE
  {
   SLM_OPPOSITE_LEVEL = 0, // OPPOSITE_LEVEL - other side of the range (+ buffer)
   SLM_ATR            = 1, // ATR - Layer1 entry -/+ SL_ATR_Multiple x ATR(14)
   SLM_FIXED_POINTS   = 2  // FIXED_POINTS
  };

enum ENUM_SL_TP_MODE
  {
   TPM_PER_LAYER   = 0,  // PER_LAYER - each layer has its own R target
   TPM_ALL_SAME_R  = 1   // ALL_SAME_R - every layer uses the same R target
  };

enum ENUM_SL_SAME_R
  {
   SAMER_1R = 1,         // 1R
   SAMER_2R = 2,         // 2R
   SAMER_3R = 3          // 3R
  };

enum ENUM_SL_BE_REF
  {
   BER_LAYER1  = 0,      // Layer 1 entry (+ offset) for all layers
   BER_AVERAGE = 1,      // Average entry of the open layers (+ offset)
   BER_EACH    = 2       // Each layer's own entry (+ offset)
  };

enum ENUM_SL_TRAIL
  {
   TRM_NONE         = 0, // NONE
   TRM_FIXED_POINTS = 1, // FIXED_POINTS
   TRM_ATR          = 2, // ATR (multiple of ATR14)
   TRM_SWING        = 3  // SWING (behind the latest HL / LH)
  };

enum ENUM_SL_LOT_MODE
  {
   LOTM_FIXED_LADDER = 0, // FIXED_LADDER - lots exactly as typed
   LOTM_RISK_SCALED  = 1  // RISK_SCALED_LADDER - same ratio, sized to RiskPercentPerSignal
  };

enum ENUM_SL_NEWS_TZ
  {
   NTZ_NEWYORK = 0,      // Times are New York time
   NTZ_SERVER  = 1       // Times are broker server time
  };

//--- Life cycle of one side ("leg") of a signal.
enum ENUM_SL_LEG_STATE
  {
   LEG_IDLE      = 0,    // Not placed
   LEG_PENDING   = 1,    // Stop orders placed, nothing filled
   LEG_PARTIAL   = 2,    // Some layers filled, others still pending
   LEG_ACTIVE    = 3,    // All remaining layers are open positions
   LEG_BE        = 4,    // Stop loss moved to breakeven
   LEG_TRAILING  = 5,    // Trailing stop has moved the stop loss
   LEG_CLOSED    = 6,    // All positions closed (TP / SL / manual)
   LEG_EXPIRED   = 7,    // Pending orders expired without a fill
   LEG_CANCELLED = 8     // Deleted (OCO, filter change, safety window, ...)
  };

//--- Categories for the "why is it not trading" counters on the dashboard.
enum ENUM_SL_SKIP
  {
   SKIP_SPREAD   = 0,
   SKIP_RISK_CAP = 1,
   SKIP_MARGIN   = 2,
   SKIP_FILTER   = 3,
   SKIP_HTF      = 4,
   SKIP_SESSION  = 5,
   SKIP_DISTANCE = 6,
   SKIP_RANGE    = 7,
   SKIP_LIMITS   = 8,
   SKIP_NEWS     = 9,
   SKIP_LEVEL    = 10,
   SKIP_BROKER   = 11,
   SKIP_COUNT    = 12
  };

enum ENUM_SL_ZONE_STATE
  {
   ZST_FRESH     = 0,    // Untouched since it formed
   ZST_PARTIAL   = 1,    // Price traded into it
   ZST_MITIGATED = 2     // Filled / invalidated
  };

enum ENUM_SL_ZONE_KIND
  {
   ZKD_FVG = 0,          // Fair value gap
   ZKD_OB  = 1           // Order block
  };

//+------------------------------------------------------------------+
//| Shared data structures. None contains strings or dynamic arrays,  |
//| so they copy safely with '='.                                     |
//+------------------------------------------------------------------+

//--- One confirmed swing point.
struct SSLSwing
  {
   bool                valid;   // false until a swing has been found
   double              price;   // swing high = bar high, swing low = bar low
   datetime            time;    // open time of the swing bar
   ENUM_SL_SWING_LABEL label;   // HH / LH / HL / LL against the previous swing of the same type
   bool                broken;  // true once price closed through it
   void                Reset() { valid = false; price = 0.0; time = 0; label = SWL_NONE; broken = false; }
  };

//--- A BOS or CHoCH.
struct SSLBreak
  {
   bool              valid;
   ENUM_SL_BREAK     type;
   int               dir;        // +1 bullish break, -1 bearish break
   double            level;      // price of the broken swing
   datetime          swingTime;  // time of the broken swing
   datetime          breakTime;  // open time of the breaking candle
   long              seq;        // closed-bar sequence number of the breaking candle
   void              Reset() { valid = false; type = BRK_NONE; dir = 0; level = 0.0; swingTime = 0; breakTime = 0; seq = 0; }
  };

//--- A fair value gap or an order block.
struct SSLZone
  {
   long               id;
   ENUM_SL_ZONE_KIND  kind;
   int                dir;        // +1 bullish, -1 bearish
   double             top;
   double             bottom;
   datetime           timeLeft;   // left edge of the rectangle
   datetime           timeFormed; // open time of the candle that confirmed it
   datetime           timeEnd;    // right edge once mitigated
   long               seqFormed;  // closed-bar sequence number when it formed
   ENUM_SL_ZONE_STATE state;
   void               Reset() { id = 0; kind = ZKD_FVG; dir = 0; top = 0.0; bottom = 0.0; timeLeft = 0; timeFormed = 0; timeEnd = 0; seqFormed = 0; state = ZST_FRESH; }
  };

//--- A liquidity sweep: wick through a level, close back inside.
struct SSLSweep
  {
   bool              valid;
   int               dir;        // +1 = sell-side liquidity swept (bullish), -1 = buy-side swept (bearish)
   double            wick;       // extreme of the sweeping candle
   double            level;      // the level that was swept
   datetime          time;
   long              seq;
   void              Reset() { valid = false; dir = 0; wick = 0.0; level = 0.0; time = 0; seq = 0; }
  };

//--- High / low of one session.
struct SSLSessionRange
  {
   bool              valid;
   long              key;        // New York date (seconds) the session started on
   datetime          startTime;  // server time of the first bar
   datetime          endTime;    // server time the last bar closed
   double            high;
   double            low;
   void              Reset() { valid = false; key = 0; startTime = 0; endTime = 0; high = 0.0; low = 0.0; }
  };

//--- Breakout levels computed once per bar by the level engine.
struct SSLLevelSet
  {
   bool              buyValid;   // a buy stop level exists
   double            buyLevel;   // raw level (swing high, box high, ...)
   bool              sellValid;
   double            sellLevel;
   bool              rangeValid; // both sides of the range are known
   double            rangeHigh;
   double            rangeLow;
   bool              rangeFiltered; // Min/MaxRangeATR apply (a whole previous day is no consolidation range)
   datetime          fromTime;   // where to start drawing the level lines
   void              Reset() { buyValid = false; buyLevel = 0.0; sellValid = false; sellLevel = 0.0; rangeValid = false; rangeHigh = 0.0; rangeLow = 0.0; rangeFiltered = true; fromTime = 0; }
  };

//--- Which optional SMC filters are active (after applying the preset).
struct SSLFilterSet
  {
   bool              htfBias;
   bool              bos;
   bool              fvg;
   bool              ob;
   bool              sweep;
  };

#endif // SMCSL_CONFIG_MQH
