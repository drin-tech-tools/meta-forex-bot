//+------------------------------------------------------------------+
//|                                                       Common.mqh |
//|  SMC_KillZone_EA - shared enums, structs, constants and helpers. |
//|  Install path: MQL5/Include/SMC_KillZone/Common.mqh               |
//+------------------------------------------------------------------+
#ifndef SMCKZ_COMMON_MQH
#define SMCKZ_COMMON_MQH

//--- Every chart object the EA creates starts with this prefix, so OnDeinit can remove them all.
#define SMCKZ_PREFIX       "SMCKZ_"
//--- Dashboard objects use their own prefix so the "old object" pruning never deletes them.
#define SMCKZ_DASH_PREFIX  "SMCKZ_DB_"
//--- Order/position comments start with this tag: "SKZ<setupId>_L<layer><group>".
#define SMCKZ_COMMENT_TAG  "SKZ"
//--- Number of layered orders per setup (0.01 / 0.03 / 0.09).
#define SMCKZ_LAYERS       3
//--- Kill zone indexes.
#define KZ_ASIA            0
#define KZ_LONDON          1
#define KZ_NEWYORK         2
#define KZ_COUNT           3

//+------------------------------------------------------------------+
//| Enumerations (the trailing comments are what the Inputs tab shows)|
//+------------------------------------------------------------------+
enum ENUM_SMC_TREND
  {
   TREND_BEARISH   = -1,  // Bearish
   TREND_UNDEFINED = 0,   // Undefined
   TREND_BULLISH   = 1    // Bullish
  };

enum ENUM_SWING_LABEL
  {
   SWING_NONE = 0,        // First swing (no previous swing to compare)
   SWING_HH   = 1,        // Higher high
   SWING_LH   = 2,        // Lower high
   SWING_HL   = 3,        // Higher low
   SWING_LL   = 4         // Lower low
  };

enum ENUM_BREAK_TYPE
  {
   BREAK_NONE  = 0,       // None
   BREAK_BOS   = 1,       // Break of structure (continuation)
   BREAK_CHOCH = 2        // Change of character (reversal)
  };

enum ENUM_ENTRY_MODE
  {
   ENTRY_MARKET = 0,      // MARKET - enter immediately on confirmation
   ENTRY_LIMIT  = 1,      // LIMIT - buy/sell limit at the FVG/OB zone
   ENTRY_STOP   = 2,      // STOP - buy/sell stop beyond the CHoCH/BOS candle
   ENTRY_BOTH   = 3       // BOTH - limit at zone + stop at breakout (OCO)
  };

enum ENUM_LOT_MODE
  {
   LOT_FIXED_LADDER = 0,  // FIXED_LADDER - use Lot1/Lot2/Lot3 as typed
   LOT_RISK_PERCENT = 1   // RISK_PERCENT - auto-size with the same 1:3:9 ratio
  };

enum ENUM_TP_MODE
  {
   TP_PARTIALS  = 0,      // PARTIALS - close parts at 1R / 2R / 3R
   TP_SINGLE    = 1       // SINGLE_TP - one target for everything
  };

enum ENUM_SINGLE_TP_R
  {
   SINGLE_TP_1R = 1,      // 1R
   SINGLE_TP_2R = 2,      // 2R
   SINGLE_TP_3R = 3       // 3R
  };

enum ENUM_TRAIL_MODE
  {
   TRAIL_NONE         = 0, // NONE
   TRAIL_FIXED_POINTS = 1, // FIXED_POINTS
   TRAIL_ATR          = 2, // ATR (multiple of ATR14)
   TRAIL_SWING        = 3  // SWING (behind latest swing low / swing high)
  };

enum ENUM_ENTRY_ZONE
  {
   ZONE_FVG_THEN_OB = 0,  // FVG preferred, order block as fallback
   ZONE_OB_THEN_FVG = 1,  // Order block preferred, FVG as fallback
   ZONE_FVG_ONLY    = 2,  // FVG only
   ZONE_OB_ONLY     = 3   // Order block only
  };

enum ENUM_SL_ANCHOR
  {
   SL_ANCHOR_ZONE     = 0, // Beyond the entry zone
   SL_ANCHOR_SWEEP    = 1, // Beyond the sweep wick
   SL_ANCHOR_FARTHEST = 2  // Beyond whichever of the two is farther
  };

enum ENUM_BUFFER_MODE
  {
   BUFFER_POINTS = 0,     // Fixed points
   BUFFER_ATR    = 1      // Multiple of ATR14
  };

enum ENUM_NEWS_TZ
  {
   NEWS_TZ_NEWYORK = 0,   // Times are New York time
   NEWS_TZ_SERVER  = 1    // Times are broker server time
  };

enum ENUM_EA_STATUS
  {
   STATUS_ACTIVE  = 0,    // Active
   STATUS_PAUSED  = 1,    // Paused (temporary)
   STATUS_STOPPED = 2     // Stopped (drawdown lock)
  };

enum ENUM_ZONE_STATE
  {
   ZSTATE_FRESH     = 0,  // Untouched since it formed
   ZSTATE_PARTIAL   = 1,  // Price has traded into it
   ZSTATE_MITIGATED = 2   // Filled / invalidated
  };

enum ENUM_ZONE_KIND
  {
   ZKIND_FVG = 0,         // Fair value gap
   ZKIND_OB  = 1          // Order block
  };

enum ENUM_LIQ_TYPE
  {
   LIQ_SWING = 0,         // Swing high / low
   LIQ_EQUAL = 1,         // Equal highs / lows
   LIQ_PDHL  = 2,         // Previous day high / low
   LIQ_ASIA  = 3          // Asia session high / low
  };

//+------------------------------------------------------------------+
//| Data structures (no strings inside, so they copy safely with =)   |
//+------------------------------------------------------------------+

//--- One confirmed swing point.
struct SSwing
  {
   bool              valid;    // false until a swing has been found
   double            price;    // swing high = bar high, swing low = bar low
   datetime          time;     // open time of the swing bar
   ENUM_SWING_LABEL  label;    // HH / LH / HL / LL versus the previous swing of the same type
   bool              broken;   // true once price closed through it (each swing breaks only once)
   void              Reset() { valid = false; price = 0.0; time = 0; label = SWING_NONE; broken = false; }
  };

//--- A BOS or CHoCH event.
struct SStructureEvent
  {
   bool              valid;
   ENUM_BREAK_TYPE   type;
   int               dir;        // +1 bullish break, -1 bearish break
   double            level;      // price of the broken swing
   datetime          swingTime;  // time of the broken swing
   datetime          breakTime;  // open time of the breaking candle
   double            breakHigh;  // high of the breaking candle (used by STOP entries)
   double            breakLow;   // low of the breaking candle
   long              seq;        // bar sequence number when it happened
   void              Reset() { valid = false; type = BREAK_NONE; dir = 0; level = 0.0; swingTime = 0; breakTime = 0; breakHigh = 0.0; breakLow = 0.0; seq = 0; }
  };

//--- A fair value gap or order block rectangle.
struct SZone
  {
   long              id;         // unique id (also used to name its chart object)
   ENUM_ZONE_KIND    kind;
   int               dir;        // +1 bullish (demand), -1 bearish (supply)
   double            top;
   double            bottom;
   datetime          timeLeft;   // left edge of the rectangle
   datetime          timeFormed; // open time of the candle that confirmed it
   datetime          timeEnd;    // right edge once mitigated
   ENUM_ZONE_STATE   state;
   bool              used;       // already used for a trade setup
   void              Reset() { id = 0; kind = ZKIND_FVG; dir = 0; top = 0.0; bottom = 0.0; timeLeft = 0; timeFormed = 0; timeEnd = 0; state = ZSTATE_FRESH; used = false; }
  };

//--- One liquidity level (resting stops above highs / below lows).
struct SLiqLevel
  {
   double            price;
   datetime          time;
   int               side;       // +1 buy-side (above highs), -1 sell-side (below lows)
   ENUM_LIQ_TYPE     type;
   bool              active;
  };

//--- A liquidity sweep (wick through a level, close back inside).
struct SSweep
  {
   bool              valid;
   int               dir;        // +1 bullish sweep (sell-side taken), -1 bearish sweep (buy-side taken)
   double            wick;       // extreme of the sweeping candle (low for bullish, high for bearish)
   double            level;      // the liquidity level that was swept
   datetime          time;       // open time of the sweeping candle
   long              seq;        // bar sequence number of the sweeping candle
   ENUM_LIQ_TYPE     type;
   bool              consumed;   // already used by a trade setup
   void              Reset() { valid = false; dir = 0; wick = 0.0; level = 0.0; time = 0; seq = 0; type = LIQ_SWING; consumed = false; }
  };

//--- High/low of one kill zone session.
struct SSessionRange
  {
   bool              valid;
   long              key;        // New York date (seconds) the session started on
   datetime          startTime;  // server time of the first bar
   datetime          endTime;    // server time the last bar closed
   double            high;
   double            low;
   void              Reset() { valid = false; key = 0; startTime = 0; endTime = 0; high = 0.0; low = 0.0; }
  };

//+------------------------------------------------------------------+
//| Global switches shared by all modules                             |
//+------------------------------------------------------------------+
bool g_SMC_Draw    = true;   // master switch for chart objects (off = faster backtests)
bool g_SMC_Verbose = true;   // extra logging

//+------------------------------------------------------------------+
//| Logging                                                           |
//+------------------------------------------------------------------+
//--- Always printed.
void SMC_Log(const string msg)
  {
   Print("[SMC_KZ] ", msg);
  }

//--- Printed only when verbose logging is on.
void SMC_LogV(const string msg)
  {
   if(g_SMC_Verbose)
      Print("[SMC_KZ] ", msg);
  }

//+------------------------------------------------------------------+
//| Time helpers                                                      |
//+------------------------------------------------------------------+
//--- Current broker server time. In the Strategy Tester this is the simulated time.
datetime SMC_ServerNow()
  {
   datetime t = TimeTradeServer();
   if(t <= 0)
      t = TimeCurrent();
   return(t);
  }

//--- True when running in the Strategy Tester (single test or optimization).
bool SMC_IsTester()
  {
   return(MQLInfoInteger(MQL_TESTER) != 0 || MQLInfoInteger(MQL_OPTIMIZATION) != 0);
  }

//--- Parse "HH:MM" into minutes after midnight. Returns -1 on invalid text.
int SMC_ParseHHMM(const string text)
  {
   string parts[];
   string clean = text;
   StringTrimLeft(clean);
   StringTrimRight(clean);
   if(StringSplit(clean, ':', parts) != 2)
      return(-1);
   //--- reject anything that is not purely digits
   for(int p = 0; p < 2; p++)
     {
      int len = StringLen(parts[p]);
      if(len < 1 || len > 2)
         return(-1);
      for(int c = 0; c < len; c++)
        {
         ushort ch = StringGetCharacter(parts[p], c);
         if(ch < '0' || ch > '9')
            return(-1);
        }
     }
   int hh = (int)StringToInteger(parts[0]);
   int mm = (int)StringToInteger(parts[1]);
   if(hh < 0 || hh > 24 || mm < 0 || mm > 59 || (hh == 24 && mm != 0))
      return(-1);
   return(hh * 60 + mm);
  }

//--- Minutes after midnight -> "HH:MM".
string SMC_MinutesToText(const int minutes)
  {
   int m = ((minutes % 1440) + 1440) % 1440;
   return(StringFormat("%02d:%02d", m / 60, m % 60));
  }

//+------------------------------------------------------------------+
//| Number helpers                                                    |
//+------------------------------------------------------------------+
//--- Decimals needed to show a volume step (0.01 -> 2, 0.1 -> 1, 1 -> 0).
int SMC_VolumeDigits(const double step)
  {
   int    d = 0;
   double s = step;
   while(d < 8 && MathAbs(s - MathRound(s)) > 1e-9)
     {
      s *= 10.0;
      d++;
     }
   return(d);
  }

//--- Safe division: returns fallback when the divisor is (almost) zero.
double SMC_SafeDiv(const double a, const double b, const double fallback = 0.0)
  {
   if(MathAbs(b) < 1e-12)
      return(fallback);
   return(a / b);
  }

//--- Round a price to the symbol's tick size and digits.
double SMC_NormalizePrice(const string symbol, const double price)
  {
   double tick   = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   int    digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(tick <= 0.0)
      return(NormalizeDouble(price, digits));
   return(NormalizeDouble(MathRound(price / tick) * tick, digits));
  }

//+------------------------------------------------------------------+
//| Chart drawing helpers. All are no-ops when drawing is disabled.   |
//| Each call creates the object if missing and then (re)sets every   |
//| property, so an object deleted by pruning is simply re-created.   |
//+------------------------------------------------------------------+
void SMC_DrawRect(const string name, const datetime t1, const double p1, const datetime t2, const double p2,
                  const color clr, const bool fill, const bool back)
  {
   if(!g_SMC_Draw)
      return;
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, p1, t2, p2))
         return;
     }
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t1);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p1);
   ObjectSetInteger(0, name, OBJPROP_TIME, 1, t2);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 1, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FILL, fill);
   ObjectSetInteger(0, name, OBJPROP_BACK, back);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void SMC_DrawTrend(const string name, const datetime t1, const double p1, const datetime t2, const double p2,
                   const color clr, const ENUM_LINE_STYLE style, const int width)
  {
   if(!g_SMC_Draw)
      return;
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2))
         return;
     }
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t1);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p1);
   ObjectSetInteger(0, name, OBJPROP_TIME, 1, t2);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 1, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void SMC_DrawText(const string name, const datetime t, const double p, const string text,
                  const color clr, const ENUM_ANCHOR_POINT anchor, const int fontSize)
  {
   if(!g_SMC_Draw)
      return;
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_TEXT, 0, t, p))
         return;
     }
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void SMC_DrawArrow(const string name, const datetime t, const double p, const int code,
                   const color clr, const ENUM_ARROW_ANCHOR anchor)
  {
   if(!g_SMC_Draw)
      return;
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_ARROW, 0, t, p))
         return;
     }
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p);
   ObjectSetInteger(0, name, OBJPROP_ARROWCODE, code);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

//--- Remove every chart object whose name starts with prefix.
void SMC_DeleteByPrefix(const string prefix)
  {
   ObjectsDeleteAll(0, prefix);
  }

//--- Delete EA objects (not the dashboard) whose newest anchor time is older than cutoff.
//--- Keeps long-running charts from accumulating thousands of labels.
void SMC_PruneOldObjects(const datetime cutoff)
  {
   if(!g_SMC_Draw || cutoff <= 0)
      return;
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
     {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, SMCKZ_PREFIX) != 0 || StringFind(name, SMCKZ_DASH_PREFIX) == 0)
         continue;
      ENUM_OBJECT type = (ENUM_OBJECT)ObjectGetInteger(0, name, OBJPROP_TYPE);
      datetime newest = (datetime)ObjectGetInteger(0, name, OBJPROP_TIME, 0);
      if(type == OBJ_TREND || type == OBJ_RECTANGLE)
        {
         datetime t2 = (datetime)ObjectGetInteger(0, name, OBJPROP_TIME, 1);
         if(t2 > newest)
            newest = t2;
        }
      if(newest > 0 && newest < cutoff)
         ObjectDelete(0, name);
     }
  }

#endif // SMCKZ_COMMON_MQH
