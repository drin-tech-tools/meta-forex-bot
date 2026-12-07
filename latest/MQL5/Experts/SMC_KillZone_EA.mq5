//+------------------------------------------------------------------+
//|                                              SMC_KillZone_EA.mq5 |
//|      ICT / Smart Money Concepts kill zone Expert Advisor for MT5  |
//+------------------------------------------------------------------+
//| WHAT IT DOES                                                      |
//|   Inside the Asia / London / New York kill zones (New York time)  |
//|   it waits for: a liquidity sweep -> a CHoCH or BOS on the entry  |
//|   timeframe -> a fresh FVG or order block in that displacement    |
//|   leg (optionally in the direction of the higher-timeframe        |
//|   structure). It then places up to three layered orders           |
//|   (0.01 / 0.03 / 0.09 by default) sharing one stop loss, takes    |
//|   partial profits at 1R / 2R / 3R, moves to breakeven after TP1   |
//|   and trails the stop.                                            |
//|                                                                   |
//| FILES                                                             |
//|   MQL5/Experts/SMC_KillZone_EA.mq5               (this file)      |
//|   MQL5/Include/SMC_KillZone/Common.mqh           shared types     |
//|   MQL5/Include/SMC_KillZone/Sessions.mqh         kill zones/DST   |
//|   MQL5/Include/SMC_KillZone/Structure.mqh        swings/BOS/CHoCH |
//|   MQL5/Include/SMC_KillZone/Liquidity.mqh        pools & sweeps   |
//|   MQL5/Include/SMC_KillZone/Zones.mqh            FVG & OB         |
//|   MQL5/Include/SMC_KillZone/Signal.mqh           entry model      |
//|   MQL5/Include/SMC_KillZone/RiskManager.mqh      sizing & limits  |
//|   MQL5/Include/SMC_KillZone/TradeManager.mqh     orders & exits   |
//|   MQL5/Include/SMC_KillZone/Dashboard.mqh        on-chart panel   |
//|                                                                   |
//| RISK WARNING                                                      |
//|   Educational software. No strategy is guaranteed to be           |
//|   profitable. Gold on a $100 account is very volatile: forward    |
//|   test on a demo account for weeks before risking real money.     |
//+------------------------------------------------------------------+
#property copyright   "SMC_KillZone_EA"
#property version     "1.00"
#property description "ICT/SMC kill zone EA: liquidity sweep + CHoCH/BOS + FVG/OB entries,"
#property description "layered 0.01/0.03/0.09 lots with a combined risk cap, partials at 1R/2R/3R,"
#property description "breakeven, trailing stop, daily loss and max drawdown protection."

#include <SMC_KillZone/Common.mqh>
#include <SMC_KillZone/Sessions.mqh>
#include <SMC_KillZone/Structure.mqh>
#include <SMC_KillZone/Liquidity.mqh>
#include <SMC_KillZone/Zones.mqh>
#include <SMC_KillZone/Signal.mqh>
#include <SMC_KillZone/RiskManager.mqh>
#include <SMC_KillZone/TradeManager.mqh>
#include <SMC_KillZone/Dashboard.mqh>

//+------------------------------------------------------------------+
//| INPUTS                                                            |
//+------------------------------------------------------------------+
input group "=== Identification ==="
input ulong            InpMagic                    = 26120701;        // Magic number (unique per chart; EA only touches its own orders)
input bool             InpVerbose                  = true;            // Verbose log (why setups were skipped, etc.)

input group "=== Timeframes ==="
input ENUM_TIMEFRAMES  InpEntryTF                  = PERIOD_M5;       // Entry timeframe (structure, sweeps, FVG/OB)
input bool             InpUseHTFBias               = true;            // Only trade in the direction of the HTF structure
input ENUM_TIMEFRAMES  InpHTFTimeframe             = PERIOD_H1;       // HTF bias timeframe
input int              InpHistoryBars              = 1500;            // Entry-TF bars scanned on start-up to rebuild zones
input int              InpHTFHistoryBars           = 600;             // HTF bars scanned on start-up

input group "=== Kill zones (New York time, HH:MM) ==="
input bool             InpUseKillZones             = true;            // New entries only inside an enabled kill zone
input bool             InpAsiaEnabled              = true;            // Asia kill zone enabled
input string           InpAsiaStart                = "20:00";         // Asia start (NY)
input string           InpAsiaEnd                  = "00:00";         // Asia end (NY, 00:00 = midnight)
input bool             InpLondonEnabled            = true;            // London kill zone enabled
input string           InpLondonStart              = "02:00";         // London start (NY)
input string           InpLondonEnd                = "05:00";         // London end (NY)
input bool             InpNYEnabled                = true;            // New York kill zone enabled
input string           InpNYStart                  = "07:00";         // New York start (NY)
input string           InpNYEnd                    = "10:00";         // New York end (NY)
input bool             InpClosePendingsAtKZEnd     = true;            // Delete unfilled pending orders when the kill zone ends

input group "=== Server time conversion ==="
input bool             InpUseManualOffset          = false;           // Force the manual offset (the Strategy Tester always uses it)
input int              InpServerGMTOffsetManual    = 2;               // Server GMT offset in winter / standard time (Pepperstone = 2)
input bool             InpServerFollowsUSDST       = true;            // Server adds +1h during US DST (Pepperstone GMT+2/+3 = true)

input group "=== Market structure ==="
input int              InpSwingLength              = 3;               // Swing length: bars on each side of a pivot
input bool             InpBOS_ConfirmByClose       = true;            // BOS/CHoCH need a candle CLOSE beyond the swing (false = wick)
input bool             InpDrawSwingLabels          = true;            // Draw HH/HL/LH/LL labels and BOS/CHoCH lines

input group "=== Liquidity ==="
input bool             InpUseSwingLiquidity        = true;            // Swing highs/lows are liquidity pools
input bool             InpUseEqualLevels           = true;            // Equal highs/lows are liquidity pools
input int              InpEqualLevelTolerancePoints = 30;             // Equal highs/lows tolerance (points)
input bool             InpUsePrevDayHL             = true;            // Previous day high/low are liquidity pools
input bool             InpUseAsiaHL                = true;            // Asia session high/low are liquidity pools
input bool             InpRequireSweep             = true;            // Setup needs a liquidity sweep first
input int              InpSweepValidityBars        = 20;              // Sweep stays valid for this many bars

input group "=== Fair value gaps & order blocks ==="
input int              InpMinFVGSizePoints         = 0;               // Minimum FVG size in points (0 = off)
input double           InpMinFVG_ATR_Multiple      = 0.3;             // Minimum FVG size as ATR(14) multiple (0 = off)
input int              InpMaxStoredZones           = 30;              // Max FVGs and max OBs kept in memory / on chart
input bool             InpOB_BodyOnly              = false;           // Order block = candle body only (false = full range)
input bool             InpOB_RequireFVG            = true;            // Order block only valid if its impulse left an FVG
input int              InpOB_LookbackBars          = 10;              // Bars searched for the last opposite candle

input group "=== Entry model ==="
input ENUM_ENTRY_MODE  InpEntryMode                = ENTRY_LIMIT;     // Entry execution mode
input ENUM_ENTRY_ZONE  InpEntryZone                = ZONE_FVG_THEN_OB; // Which zone the limit layers use
input bool             InpRequireFreshZone         = true;            // Zone must be untouched since it formed
input bool             InpRequireZoneForMarketStop = true;            // MARKET/STOP modes also need an FVG/OB
input bool             InpAllowCHoCH               = true;            // CHoCH can trigger entries
input bool             InpAllowBOS                 = true;            // BOS can trigger entries
input bool             InpAllowBuys                = true;            // Allow buy setups
input bool             InpAllowSells               = true;            // Allow sell setups
input int              InpStopEntryBufferPoints    = 10;              // STOP mode: points beyond the CHoCH/BOS candle
input int              InpPendingExpiryBars        = 24;              // Pending orders expire after N entry bars (0 = off)
input int              InpMaxTradesPerKillZone     = 1;               // Max setups per kill zone session
input int              InpMaxTradesPerDay          = 3;               // Max setups per server day

input group "=== Stop loss ==="
input ENUM_SL_ANCHOR   InpSLAnchor                 = SL_ANCHOR_ZONE;  // Stop loss beyond the zone / sweep wick / farthest
input ENUM_BUFFER_MODE InpSLBufferMode             = BUFFER_ATR;      // Stop loss buffer type
input int              InpSL_BufferPoints          = 50;              // Buffer in points (POINTS mode)
input double           InpSL_BufferATR             = 0.25;            // Buffer as ATR(14) multiple (ATR mode)

input group "=== Layered lots ==="
input ENUM_LOT_MODE    InpLotMode                  = LOT_FIXED_LADDER; // Lot mode
input bool             InpUseLayer1                = true;            // Layer 1 (zone edge / first touch)
input double           InpLot1                     = 0.01;            // Layer 1 lot (ratio weight in RISK_PERCENT)
input bool             InpUseLayer2                = true;            // Layer 2 (50% of the zone)
input double           InpLot2                     = 0.03;            // Layer 2 lot
input bool             InpUseLayer3                = true;            // Layer 3 (far edge / deepest)
input double           InpLot3                     = 0.09;            // Layer 3 lot
input double           InpRiskPercentPerSetup      = 2.0;             // RISK_PERCENT mode: target risk per setup (% equity)

input group "=== Take profit ==="
input ENUM_TP_MODE     InpTPMode                   = TP_PARTIALS;     // Partials at 1R/2R/3R or a single target
input ENUM_SINGLE_TP_R InpSingleTP_R               = SINGLE_TP_2R;    // SINGLE_TP target
input double           InpTP1ClosePercent          = 33.0;            // % of volume closed at 1R
input double           InpTP2ClosePercent          = 33.0;            // % of volume closed at 2R (rest at 3R)
input bool             InpUseBreakeven             = true;            // Move SL to breakeven after TP1 (1R)
input int              InpBE_OffsetPoints          = 10;              // Breakeven offset in points (covers costs)

input group "=== Trailing stop ==="
input ENUM_TRAIL_MODE  InpTrailMode                = TRAIL_ATR;       // Trailing mode
input double           InpTrailStartR              = 1.0;             // Start trailing at this profit in R
input int              InpTrailFixedPoints         = 300;             // FIXED_POINTS distance
input double           InpTrailATRMultiplier       = 1.0;             // ATR mode: distance = ATR(14) x this
input int              InpTrailStepPoints          = 20;              // Minimum SL improvement per modification (points)
input int              InpTrailSwingBufferPoints   = 30;              // SWING mode: buffer beyond the swing (points)

input group "=== Account protection ==="
input double           InpMaxRiskPercentPerSetup   = 5.0;             // Max combined risk of all layers (% equity)
input double           InpMaxDailyLossPercent      = 10.0;            // Stop new trades for the day at this loss (% of day-start equity)
input double           InpMaxTotalDrawdownPercent  = 30.0;            // Stop the EA at this drawdown from peak equity
input bool             InpCloseAllOnMaxDrawdown    = true;            // Close positions when the drawdown stop triggers
input bool             InpResetDrawdownLock        = false;           // Clear a saved drawdown stop on start-up
input int              InpMaxSpreadPoints          = 50;              // Max spread for new entries in points (0 = off)
input int              InpMaxOpenPositions         = 6;               // Max open EA positions on this symbol

input group "=== Friday / weekend (server time) ==="
input bool             InpUseFridayFilter          = true;            // No new setups late on Friday
input int              InpFridayCutoffHour         = 18;              // Friday: no new setups from this server hour
input bool             InpClosePendingsBeforeWeekend = true;          // Delete pending orders before the weekend
input int              InpFridayPendingsHour       = 21;              // Friday: delete pendings from this server hour

input group "=== News filter ==="
input bool             InpUseNewsFilter            = false;           // Block entries around listed news times
input string           InpNewsTimes                = "";              // News times "yyyy.mm.dd hh:mi" separated by ; e.g. 2026.12.11 08:30
input ENUM_NEWS_TZ     InpNewsTimeZone             = NEWS_TZ_NEWYORK; // Time zone of the news list
input int              InpNewsBlockMinutes         = 30;              // Block +/- this many minutes
input bool             InpNewsCancelPendings       = true;            // Delete pending orders inside the news window

input group "=== Execution ==="
input int              InpDeviationPoints          = 30;              // Max slippage for market orders (points)
input int              InpMaxRetries               = 3;               // Retries on requote / price changed / timeout
input int              InpRetryDelayMs             = 500;             // Delay between retries (ms)

input group "=== Visuals ==="
input bool             InpDrawObjects              = true;            // Draw chart objects (off = faster)
input bool             InpDrawInFastTester         = false;           // Also draw in non-visual tester runs (slow)
input bool             InpShowDashboard            = true;            // Show the dashboard panel
input int              InpVisualHistoryBars        = 1000;            // Delete chart objects older than this many bars
input color            InpAsiaColor                = C'40,40,70';     // Asia kill zone shading
input color            InpLondonColor              = C'30,60,45';     // London kill zone shading
input color            InpNYColor                  = C'70,45,30';     // New York kill zone shading
input color            InpDashBackground           = C'20,22,28';     // Dashboard background
input color            InpDashText                 = clrWhiteSmoke;   // Dashboard text

input group "=== Strategy Tester ==="
input int              InpMinTradesForScore        = 30;              // OnTester: scores are penalised below this trade count

//+------------------------------------------------------------------+
//| GLOBAL STATE                                                      |
//+------------------------------------------------------------------+
CSessionManager   g_sessions;     // kill zones + time conversion
CMarketStructure  g_structure;    // entry timeframe structure
CMarketStructure  g_htf;          // higher timeframe structure (bias)
CLiquidityManager g_liq;          // liquidity pools + sweeps
CZoneManager      g_zones;        // FVGs + order blocks
CSignalEngine     g_signal;       // entry model
CRiskManager      g_risk;         // sizing + account protection
CTradeManager     g_trade;        // orders + exits
CDashboard        g_dash;         // on-chart panel

string   g_symbol         = "";
int      g_hATR           = INVALID_HANDLE;  // ATR(14) on the entry timeframe
double   g_lastATR        = 0.0;             // ATR of the last closed bar
bool     g_ready          = false;           // entry-TF history rebuilt
bool     g_htfReady       = false;           // HTF history rebuilt
datetime g_lastBarTime    = 0;               // open time of the forming entry bar at last processing
datetime g_lastHTFBarTime = 0;
long     g_seq            = 0;               // closed-bar sequence counter (sweep validity)
int      g_prevZone       = -2;              // kill zone on the previous tick (-2 = unknown)
bool     g_kzCancelDue    = false;           // pendings must be deleted (kill zone ended)
uint     g_lastDashMs     = 0;
datetime g_lastWaitLog    = 0;
string   g_lastSignal     = "none yet";
string   g_lastSkip       = "";
const int LIVE_BARS       = 400;             // bars copied on each new bar (covers OB look-back)

//+------------------------------------------------------------------+
//| Small helpers                                                     |
//+------------------------------------------------------------------+
string TrendText(const ENUM_SMC_TREND t)
  {
   if(t == TREND_BULLISH)
      return("Bullish");
   if(t == TREND_BEARISH)
      return("Bearish");
   return("Undefined");
  }

string TFText(const ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   StringReplace(s, "PERIOD_", "");
   return(s);
  }

//--- Parse one kill zone time input; prints the problem and returns -1 if invalid.
int ParseZoneTime(const string name, const string value)
  {
   int m = SMC_ParseHHMM(value);
   if(m < 0)
      PrintFormat("Input %s = '%s' is not a valid HH:MM time", name, value);
   return(m);
  }

//+------------------------------------------------------------------+
//| Validate inputs. Returns false (with a log line) on a bad value.  |
//+------------------------------------------------------------------+
bool ValidateInputs()
  {
   bool ok = true;
   if(InpSwingLength < 1 || InpSwingLength > 20)
     {
      Print("SwingLength must be 1..20");
      ok = false;
     }
   if(InpLot1 < 0.0 || InpLot2 < 0.0 || InpLot3 < 0.0)
     {
      Print("Lots must be >= 0");
      ok = false;
     }
   if(!(InpUseLayer1 && InpLot1 > 0.0) && !(InpUseLayer2 && InpLot2 > 0.0) && !(InpUseLayer3 && InpLot3 > 0.0))
     {
      Print("At least one layer must be enabled with a lot > 0");
      ok = false;
     }
   if(InpTP1ClosePercent <= 0.0 || InpTP2ClosePercent <= 0.0 || InpTP1ClosePercent + InpTP2ClosePercent >= 100.0)
     {
      Print("TP1/TP2 close percents must be > 0 and sum to less than 100 (the rest closes at 3R)");
      ok = false;
     }
   if(InpMaxRiskPercentPerSetup <= 0.0 || InpMaxRiskPercentPerSetup > 100.0)
     {
      Print("MaxRiskPercentPerSetup must be in (0, 100]");
      ok = false;
     }
   if(InpLotMode == LOT_RISK_PERCENT && InpRiskPercentPerSetup <= 0.0)
     {
      Print("RiskPercentPerSetup must be > 0 in RISK_PERCENT mode");
      ok = false;
     }
   if(InpMaxDailyLossPercent < 0.0 || InpMaxTotalDrawdownPercent < 0.0)
     {
      Print("Loss limits must be >= 0");
      ok = false;
     }
   if(InpServerGMTOffsetManual < -12 || InpServerGMTOffsetManual > 14)
     {
      Print("ServerGMTOffsetManual must be between -12 and +14");
      ok = false;
     }
   if(InpFridayCutoffHour < 0 || InpFridayCutoffHour > 23 || InpFridayPendingsHour < 0 || InpFridayPendingsHour > 23)
     {
      Print("Friday hours must be 0..23");
      ok = false;
     }
   if(InpSweepValidityBars < 1 || InpMaxStoredZones < 1 || InpHistoryBars < 100 || InpHTFHistoryBars < 50)
     {
      Print("SweepValidityBars/MaxStoredZones must be >= 1, HistoryBars >= 100, HTFHistoryBars >= 50");
      ok = false;
     }
   if(InpTrailStartR < 0.0 || InpTrailATRMultiplier <= 0.0 || InpTrailFixedPoints <= 0 || InpTrailStepPoints < 0)
     {
      Print("Trailing settings must be positive");
      ok = false;
     }
   if(InpMaxRetries < 0 || InpMaxRetries > 10 || InpRetryDelayMs < 0)
     {
      Print("MaxRetries must be 0..10 and RetryDelayMs >= 0");
      ok = false;
     }
   if(PeriodSeconds(InpHTFTimeframe) < PeriodSeconds(InpEntryTF))
     {
      Print("HTF_Bias_Timeframe must be >= the entry timeframe");
      ok = false;
     }
   return(ok);
  }

//+------------------------------------------------------------------+
//| Parse the manual news list into server times.                     |
//+------------------------------------------------------------------+
void LoadNewsTimes()
  {
   datetime times[];
   ArrayResize(times, 0);
   string list = InpNewsTimes;
   StringReplace(list, ",", ";");
   string items[];
   int n = StringSplit(list, ';', items);
   for(int i = 0; i < n; i++)
     {
      string s = items[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(s == "")
         continue;
      datetime t = StringToTime(s);
      if(t <= 0)
        {
         SMC_Log("News time ignored (expected yyyy.mm.dd hh:mi): '" + s + "'");
         continue;
        }
      if(InpNewsTimeZone == NEWS_TZ_NEWYORK)
         t = g_sessions.NYToServer(t);
      int k = ArraySize(times);
      ArrayResize(times, k + 1);
      times[k] = t;
     }
   g_risk.SetNewsTimes(times);
   if(InpUseNewsFilter)
      SMC_Log(StringFormat("News filter: %d time(s) loaded, blocking +/- %d min", ArraySize(times), InpNewsBlockMinutes));
  }

//+------------------------------------------------------------------+
//| Feed one closed entry-TF bar r[k] through every module.           |
//| live = true only for the newest closed bar (k = 1) at run time.   |
//+------------------------------------------------------------------+
void ProcessEntryBar(const MqlRates &r[], const double &atr[], const int atrCount, const int k, const bool live)
  {
   g_seq++;
   double atrK = (k < atrCount) ? atr[k] : 0.0;
   if(atrK > 0.0 && atrK != EMPTY_VALUE)
      g_lastATR = atrK;
   else
      atrK = 0.0;
   datetime extendTo = r[k].time + (datetime)PeriodSeconds(InpEntryTF);

   //--- sessions first (Asia range), then sweeps against existing pools,
   //--- then FVG/OB states, then structure (which may add new pools)
   g_sessions.ProcessBar(r[k], extendTo);
   SSessionRange asia;
   asia.Reset();
   if(g_sessions.LastRange(KZ_ASIA, asia))
      g_liq.SetAsiaRange(asia);
   g_liq.ProcessBar(r[k], g_seq);
   g_zones.ProcessBar(r, k, atrK);

   SSwing newHigh, newLow;
   SStructureEvent evt;
   g_structure.ProcessBar(r, k, g_seq, newHigh, newLow, evt);
   if(newHigh.valid)
      g_liq.AddSwing(newHigh, 1);
   if(newLow.valid)
      g_liq.AddSwing(newLow, -1);

   if(evt.valid)
     {
      SZone ob;
      ob.Reset();
      bool hasOB = g_zones.OnStructureBreak(r, k, evt, ob);
      if(live)
         EvaluateSetup(evt, ob, hasOB, atrK);
     }
  }

//+------------------------------------------------------------------+
//| Rebuild entry-TF state from history (start-up or after a gap).    |
//+------------------------------------------------------------------+
bool RebuildEntryHistory()
  {
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int minBars = g_structure.MinBars() + 10;
   int got = CopyRates(g_symbol, InpEntryTF, 0, MathMax(InpHistoryBars, minBars), r);
   if(got < minBars)
      return(false);
   double atr[];
   ArraySetAsSeries(atr, true);
   int gotAtr = CopyBuffer(g_hATR, 0, 0, got, atr);
   if(gotAtr <= 0)
      return(false);

   g_sessions.Reset();
   g_structure.Reset();
   g_liq.Reset();
   g_zones.Reset();
   g_seq = 0;
   for(int k = got - 1; k >= 1; k--)
      ProcessEntryBar(r, atr, gotAtr, k, false);
   g_lastBarTime = r[0].time;
   g_zones.ExtendDrawings(r[0].time + (datetime)PeriodSeconds(InpEntryTF));
   SMC_PruneOldObjects(r[0].time - (datetime)((long)InpVisualHistoryBars * PeriodSeconds(InpEntryTF)));
   SMC_Log(StringFormat("History rebuilt: %d %s bars, trend %s", got, TFText(InpEntryTF), TrendText(g_structure.Trend())));
   return(true);
  }

bool RebuildHTFHistory()
  {
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int minBars = g_htf.MinBars() + 10;
   int got = CopyRates(g_symbol, InpHTFTimeframe, 0, MathMax(InpHTFHistoryBars, minBars), r);
   if(got < minBars)
      return(false);
   g_htf.Reset();
   SSwing h, l;
   SStructureEvent e;
   for(int k = got - 1; k >= 1; k--)
      g_htf.ProcessBar(r, k, 0, h, l, e);
   g_lastHTFBarTime = r[0].time;
   SMC_Log(StringFormat("HTF history rebuilt: %d %s bars, bias %s", got, TFText(InpHTFTimeframe), TrendText(g_htf.Trend())));
   return(true);
  }

//+------------------------------------------------------------------+
//| Process every entry-TF bar that closed since the last call.       |
//+------------------------------------------------------------------+
void ProcessNewEntryBars()
  {
   datetime forming = iTime(g_symbol, InpEntryTF, 0);
   if(forming == 0 || forming == g_lastBarTime)
      return;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int got = CopyRates(g_symbol, InpEntryTF, 0, LIVE_BARS, r);
   if(got < g_structure.MinBars() + 5)
      return;                                    // history not ready: retry next tick
   int j = -1;
   for(int i = 1; i < got; i++)
      if(r[i].time == g_lastBarTime)
        {
         j = i;
         break;
        }
   if(j < 0)
     {
      SMC_Log("Bar gap larger than the live window - rebuilding history.");
      g_ready = false;
      return;
     }
   double atr[];
   ArraySetAsSeries(atr, true);
   int gotAtr = CopyBuffer(g_hATR, 0, 0, got, atr);
   if(gotAtr <= j)
      return;                                    // ATR not ready: retry next tick
   for(int k = j; k >= 1; k--)
      ProcessEntryBar(r, atr, gotAtr, k, k == 1);
   g_lastBarTime = r[0].time;
   g_zones.ExtendDrawings(r[0].time + (datetime)PeriodSeconds(InpEntryTF));
   SMC_PruneOldObjects(r[0].time - (datetime)((long)InpVisualHistoryBars * PeriodSeconds(InpEntryTF)));
  }

void ProcessNewHTFBars()
  {
   datetime forming = iTime(g_symbol, InpHTFTimeframe, 0);
   if(forming == 0 || forming == g_lastHTFBarTime)
      return;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int got = CopyRates(g_symbol, InpHTFTimeframe, 0, 200, r);
   if(got < g_htf.MinBars() + 5)
      return;
   int j = -1;
   for(int i = 1; i < got; i++)
      if(r[i].time == g_lastHTFBarTime)
        {
         j = i;
         break;
        }
   if(j < 0)
     {
      g_htfReady = false;
      return;
     }
   SSwing h, l;
   SStructureEvent e;
   for(int k = j; k >= 1; k--)
      g_htf.ProcessBar(r, k, 0, h, l, e);
   g_lastHTFBarTime = r[0].time;
  }

//+------------------------------------------------------------------+
//| Filters that must pass before a setup is even evaluated.          |
//+------------------------------------------------------------------+
bool PreTradeChecks(const int dir, string &why)
  {
   datetime now = SMC_ServerNow();
   if(g_risk.Stopped())
     {
      why = "EA stopped (max drawdown)";
      return(false);
     }
   if(g_risk.DailyLimitHit())
     {
      why = "daily loss limit reached";
      return(false);
     }
   if((dir > 0 && !InpAllowBuys) || (dir < 0 && !InpAllowSells))
     {
      why = (dir > 0) ? "buys disabled" : "sells disabled";
      return(false);
     }
   if(!g_risk.DirectionAllowed(dir))
     {
      why = "symbol trade mode does not allow this direction";
      return(false);
     }
   if(!g_risk.TradingPermitted(why))
      return(false);
   if(!g_risk.IsMarketOpen(now))
     {
      why = "market closed";
      return(false);
     }
   int zone = g_sessions.ActiveZone(now, true);
   if(InpUseKillZones && zone < 0)
     {
      why = "outside the kill zones";
      return(false);
     }
   if(InpUseHTFBias)
     {
      ENUM_SMC_TREND bias = g_htf.Trend();
      if((dir > 0 && bias != TREND_BULLISH) || (dir < 0 && bias != TREND_BEARISH))
        {
         why = "HTF bias is " + TrendText(bias);
         return(false);
        }
     }
   if(!g_risk.SpreadOk())
     {
      why = StringFormat("spread %d > max %d points", g_risk.SpreadPoints(), InpMaxSpreadPoints);
      return(false);
     }
   if(g_risk.FridayNoNewTrades(now))
     {
      why = "Friday cut-off";
      return(false);
     }
   datetime newsTime = 0;
   if(g_risk.NewsBlocked(now, newsTime))
     {
      why = "news window around " + TimeToString(newsTime, TIME_DATE | TIME_MINUTES);
      return(false);
     }
   datetime dayStart = now - (datetime)(now % 86400);
   if(InpMaxTradesPerDay > 0 && g_trade.CountSetupsSince(dayStart) >= InpMaxTradesPerDay)
     {
      why = StringFormat("max %d setups per day reached", InpMaxTradesPerDay);
      return(false);
     }
   if(zone >= 0 && InpMaxTradesPerKillZone > 0 &&
      g_trade.CountSetupsSince(g_sessions.ZoneStartServer(zone, now)) >= InpMaxTradesPerKillZone)
     {
      why = StringFormat("max %d setups in this kill zone reached", InpMaxTradesPerKillZone);
      return(false);
     }
   if(g_trade.HasActiveSetup(dir))
     {
      why = "a setup in this direction is already active";
      return(false);
     }
   if(!g_trade.IsHedging() && g_trade.ActiveSetups() > 0)
     {
      why = "netting account: only one setup at a time";
      return(false);
     }
   if(g_trade.CountPositions() >= InpMaxOpenPositions)
     {
      why = StringFormat("max %d open positions reached", InpMaxOpenPositions);
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Keep at most 'allowed' layers in a group (drop the largest first).|
//+------------------------------------------------------------------+
void TrimLayers(double &lots[], const int allowed)
  {
   while(true)
     {
      int count = 0;
      int idx   = -1;
      for(int i = 0; i < SMCKZ_LAYERS; i++)
         if(lots[i] > 0.0)
           {
            count++;
            if(idx < 0 || lots[i] >= lots[idx])
               idx = i;
           }
      if(count <= allowed || idx < 0)
         return;
      lots[idx] = 0.0;
     }
  }

//+------------------------------------------------------------------+
//| Size one order group and fill an SOrderGroup. Returns false when  |
//| nothing in the group can be placed.                               |
//+------------------------------------------------------------------+
bool BuildGroup(const int dir, const ushort groupCode, const ENUM_ORDER_TYPE type, const double &prices[],
                const double sl, const int allowedPositions, SOrderGroup &g, double &riskMoney)
  {
   bool layerOn[SMCKZ_LAYERS];
   layerOn[0] = InpUseLayer1;
   layerOn[1] = InpUseLayer2;
   layerOn[2] = InpUseLayer3;

   bool wanted[SMCKZ_LAYERS];
   for(int l = 0; l < SMCKZ_LAYERS; l++)
     {
      wanted[l] = layerOn[l];
      if(!wanted[l] || groupCode == GROUP_MARKET)
         continue;
      string why = "";
      if(!g_trade.ValidatePending(type, prices[l], sl, 0.0, why))
        {
         SMC_LogV(StringFormat("Layer %d (%s @ %s) not placeable: %s", l + 1, EnumToString(type),
                               DoubleToString(prices[l], _Digits), why));
         wanted[l] = false;
        }
     }

   double lots[];
   string reason = "";
   if(!g_risk.SizeLayers(dir, prices, wanted, sl, lots, riskMoney, reason))
     {
      SMC_Log("Group " + ShortToString(groupCode) + " skipped: " + reason);
      return(false);
     }
   TrimLayers(lots, allowedPositions);

   //--- final target from the planned weighted average entry
   double sumV = 0.0, sumPV = 0.0;
   for(int l = 0; l < SMCKZ_LAYERS; l++)
     {
      sumV  += lots[l];
      sumPV += lots[l] * prices[l];
     }
   if(sumV <= 0.0)
      return(false);
   double avg    = sumPV / sumV;
   double r      = MathAbs(avg - sl);
   double finalR = (InpTPMode == TP_PARTIALS) ? 3.0 : (double)InpSingleTP_R;

   g.group = groupCode;
   g.type  = type;
   for(int l = 0; l < SMCKZ_LAYERS; l++)
     {
      g.prices[l] = prices[l];
      g.lots[l]   = lots[l];
     }
   g.tp = SMC_NormalizePrice(g_symbol, avg + dir * finalR * r);
   return(true);
  }

//+------------------------------------------------------------------+
//| A BOS/CHoCH just closed: run filters, the entry model, sizing and |
//| place the orders.                                                 |
//+------------------------------------------------------------------+
void EvaluateSetup(const SStructureEvent &evt, const SZone &eventOB, const bool hasEventOB, const double atr)
  {
   string tag = StringFormat("%s %s @ %s", evt.dir > 0 ? "Bullish" : "Bearish",
                             evt.type == BREAK_CHOCH ? "CHoCH" : "BOS", DoubleToString(evt.level, _Digits));
   g_lastSignal = tag + " (" + TimeToString(evt.breakTime, TIME_MINUTES) + ")";

   string why = "";
   if(!PreTradeChecks(evt.dir, why))
     {
      g_lastSkip = why;
      SMC_LogV(tag + " ignored: " + why);
      return;
     }

   double ask = SymbolInfoDouble(g_symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(g_symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0)
     {
      g_lastSkip = "no quote";
      return;
     }
   double spread = ask - bid;

   SSignalPlan plan;
   if(!g_signal.Evaluate(evt, g_seq, atr, spread, eventOB, hasEventOB, plan, why))
     {
      g_lastSkip = why;
      SMC_LogV(tag + " no setup: " + why);
      return;
     }

   int dir     = plan.dir;
   int allowed = InpMaxOpenPositions - g_trade.CountPositions();
   SOrderGroup groups[];
   ArrayResize(groups, 0);
   double totalRisk = 0.0;

   //--- LIMIT layers at the zone
   if((InpEntryMode == ENTRY_LIMIT || InpEntryMode == ENTRY_BOTH) && plan.hasZone)
     {
      SOrderGroup g;
      double risk = 0.0;
      ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_LIMIT;
      if(BuildGroup(dir, GROUP_LIMIT, type, plan.limitPrices, plan.sl, allowed, g, risk))
        {
         int n = ArraySize(groups);
         ArrayResize(groups, n + 1);
         groups[n] = g;
         totalRisk = MathMax(totalRisk, risk);
        }
     }
   //--- STOP layers beyond the CHoCH/BOS candle (all layers share the breakout price)
   if(InpEntryMode == ENTRY_STOP || InpEntryMode == ENTRY_BOTH)
     {
      double prices[SMCKZ_LAYERS];
      ArrayInitialize(prices, plan.stopPrice);
      SOrderGroup g;
      double risk = 0.0;
      ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
      if(BuildGroup(dir, GROUP_STOP, type, prices, plan.sl, allowed, g, risk))
        {
         int n = ArraySize(groups);
         ArrayResize(groups, n + 1);
         groups[n] = g;
         totalRisk = MathMax(totalRisk, risk);
        }
     }
   //--- MARKET: all layers at the current price
   if(InpEntryMode == ENTRY_MARKET)
     {
      double px = (dir > 0) ? ask : bid;
      double stops = g_trade.StopsLevel();
      if((dir > 0 && plan.sl >= bid - stops) || (dir < 0 && plan.sl <= ask + stops))
        {
         g_lastSkip = "stop loss too close to the current price for a market entry";
         SMC_Log(tag + " skipped: " + g_lastSkip);
         return;
        }
      double prices[SMCKZ_LAYERS];
      ArrayInitialize(prices, px);
      SOrderGroup g;
      double risk = 0.0;
      if(BuildGroup(dir, GROUP_MARKET, (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, prices, plan.sl, allowed, g, risk))
        {
         int n = ArraySize(groups);
         ArrayResize(groups, n + 1);
         groups[n] = g;
         totalRisk = MathMax(totalRisk, risk);
        }
     }

   if(ArraySize(groups) == 0)
     {
      g_lastSkip = "no order group passed validation / risk checks";
      SMC_Log(tag + " skipped: " + g_lastSkip);
      return;
     }

   datetime now = SMC_ServerNow();
   long id = (long)(now / 60);
   string zoneText = plan.hasZone ? StringFormat("%s %s-%s", plan.zone.kind == ZKIND_FVG ? "FVG" : "OB",
                                                 DoubleToString(plan.zone.bottom, _Digits),
                                                 DoubleToString(plan.zone.top, _Digits)) : "no zone";
   SMC_Log(StringFormat("SETUP %I64d %s | %s | sweep %s | SL %s | worst-case risk %.2f %s",
                        id, tag, zoneText, plan.hasSweep ? DoubleToString(plan.sweep.wick, _Digits) : "-",
                        DoubleToString(plan.sl, _Digits), totalRisk, AccountInfoString(ACCOUNT_CURRENCY)));

   int placed = g_trade.PlaceSetup(id, dir, plan.sl, groups, ArraySize(groups), now);
   if(placed > 0)
     {
      if(plan.hasSweep)
         g_liq.ConsumeSweep(dir);
      if(plan.hasZone)
         g_zones.MarkUsed(plan.zone.id);
      g_lastSkip = "";
      SMC_Log(StringFormat("SETUP %I64d: %d order(s) placed", id, placed));
     }
   else
      g_lastSkip = "orders rejected (see log)";
  }

//+------------------------------------------------------------------+
//| Status line for the dashboard.                                    |
//+------------------------------------------------------------------+
string StatusText(const datetime now, const int zone, color &clr)
  {
   string why = "";
   datetime newsTime = 0;
   clr = clrOrange;
   if(g_risk.Stopped())
     {
      clr = clrTomato;
      return("STOPPED - max drawdown reached");
     }
   if(g_risk.DailyLimitHit())
      return("PAUSED - daily loss limit");
   if(!g_risk.TradingPermitted(why))
      return("PAUSED - " + why);
   if(!g_risk.IsMarketOpen(now))
      return("PAUSED - market closed");
   if(g_risk.FridayNoNewTrades(now))
      return("PAUSED - Friday cut-off");
   if(g_risk.NewsBlocked(now, newsTime))
      return("PAUSED - news " + TimeToString(newsTime, TIME_MINUTES));
   if(!g_risk.SpreadOk())
      return("PAUSED - spread too wide");
   clr = clrLimeGreen;
   if(InpUseKillZones && zone < 0)
      return("ACTIVE - waiting for a kill zone");
   return("ACTIVE");
  }

//+------------------------------------------------------------------+
//| Refresh the on-chart panel (throttled to twice per second).       |
//+------------------------------------------------------------------+
void UpdateDashboard(const datetime now, const int zone)
  {
   if(!InpShowDashboard || !g_SMC_Draw)
      return;
   uint ms = GetTickCount();
   if(ms - g_lastDashMs < 500 && g_lastDashMs != 0)
      return;
   g_lastDashMs = ms;

   color  stClr  = clrWhite;
   string status = StatusText(now, zone, stClr);
   string cur    = AccountInfoString(ACCOUNT_CURRENCY);
   datetime ny   = g_sessions.ServerToNY(now);
   double dayPL  = g_risk.DayPL();
   double dayPct = SMC_SafeDiv(dayPL, g_risk.DayStartEquity(), 0.0) * 100.0;
   datetime dayStart = now - (datetime)(now % 86400);

   g_dash.Begin();
   g_dash.Add(StringFormat("SMC KillZone EA  %s %s", g_symbol, TFText(InpEntryTF)), clrGold);
   g_dash.Add("Status   : " + status, stClr);
   g_dash.Add("KillZone : " + (zone >= 0 ? g_sessions.ZoneName(zone) + " (" + g_sessions.ZoneWindowText(zone) + ")" : "none"),
              zone >= 0 ? clrDeepSkyBlue : clrNONE);
   g_dash.Add(StringFormat("NY time  : %s   server GMT%+d%s", TimeToString(ny, TIME_MINUTES),
                           g_sessions.CurrentServerOffsetHours(), g_sessions.UsingManualOffset() ? " (manual)" : ""));
   g_dash.Add("HTF bias : " + TrendText(g_htf.Trend()) + " (" + TFText(InpHTFTimeframe) + ")" + (InpUseHTFBias ? "" : " [filter off]"));
   g_dash.Add("Trend    : " + TrendText(g_structure.Trend()) + " (" + TFText(InpEntryTF) + ")");
   g_dash.Add("Last     : " + g_lastSignal);
   if(g_lastSkip != "")
      g_dash.Add("Skipped  : " + g_lastSkip, clrSilver);
   g_dash.Add(StringFormat("FVG      : %d bull / %d bear   OB: %d / %d",
                           g_zones.CountActive(ZKIND_FVG, 1), g_zones.CountActive(ZKIND_FVG, -1),
                           g_zones.CountActive(ZKIND_OB, 1), g_zones.CountActive(ZKIND_OB, -1)));
   g_dash.Add(StringFormat("Today P/L: %+.2f %s (%+.1f%%)", dayPL, cur, dayPct), dayPL >= 0.0 ? clrLimeGreen : clrTomato);
   g_dash.Add(StringFormat("Loss used: day %.1f%% / %.1f%%   DD %.1f%% / %.1f%%", g_risk.DailyLossPct(), InpMaxDailyLossPercent,
                           g_risk.DrawdownPct(), InpMaxTotalDrawdownPercent));
   g_dash.Add(StringFormat("Open     : %d pos, %d pending, float %+.2f", g_trade.CountPositions(), g_trade.CountPendings(),
                           g_trade.FloatingPL()));
   g_dash.Add(StringFormat("Setups   : %d today (max %d)", g_trade.CountSetupsSince(dayStart), InpMaxTradesPerDay));
   g_dash.Add(StringFormat("Spread   : %d pts (max %d)", g_risk.SpreadPoints(), InpMaxSpreadPoints));
   g_dash.Render();
  }

//+------------------------------------------------------------------+
//| Startup summary in the Experts log.                               |
//+------------------------------------------------------------------+
void PrintStartupSummary()
  {
   datetime now   = SMC_ServerNow();
   datetime ny    = g_sessions.ServerToNY(now);
   datetime nyDay = ny - (datetime)(ny % 86400);
   SMC_Log("================ SMC_KillZone_EA v1.00 ================");
   SMC_Log(StringFormat("Symbol %s | entry %s | HTF %s (bias filter %s)", g_symbol, TFText(InpEntryTF),
                        TFText(InpHTFTimeframe), InpUseHTFBias ? "on" : "off"));
   SMC_Log(StringFormat("Account %I64d | %s | leverage 1:%I64d | balance %.2f %s | %s",
                        AccountInfoInteger(ACCOUNT_LOGIN), AccountInfoString(ACCOUNT_COMPANY),
                        AccountInfoInteger(ACCOUNT_LEVERAGE), AccountInfoDouble(ACCOUNT_BALANCE),
                        AccountInfoString(ACCOUNT_CURRENCY), g_trade.IsHedging() ? "hedging" : "NETTING"));
   SMC_Log(StringFormat("Server offset: GMT%+d (%s, server follows US DST: %s) | US DST now: %s",
                        g_sessions.CurrentServerOffsetHours(), g_sessions.UsingManualOffset() ? "manual" : "auto",
                        InpServerFollowsUSDST ? "yes" : "no", g_sessions.IsUSDST(g_sessions.ServerToUTC(now)) ? "yes" : "no"));
   for(int z = 0; z < KZ_COUNT; z++)
     {
      string startIn = (z == KZ_ASIA) ? InpAsiaStart : (z == KZ_LONDON ? InpLondonStart : InpNYStart);
      string endIn   = (z == KZ_ASIA) ? InpAsiaEnd : (z == KZ_LONDON ? InpLondonEnd : InpNYEnd);
      int s = SMC_ParseHHMM(startIn);
      int e = SMC_ParseHHMM(endIn);
      if(e <= s)
         e += 1440;
      datetime ss = g_sessions.NYToServer(nyDay + (datetime)(s * 60));
      datetime se = g_sessions.NYToServer(nyDay + (datetime)(e * 60));
      SMC_Log(StringFormat("Kill zone %-8s %s | NY %s-%s | server %s-%s", g_sessions.ZoneName(z),
                           g_sessions.ZoneEnabled(z) ? "ON " : "off", startIn, endIn,
                           TimeToString(ss, TIME_MINUTES), TimeToString(se, TIME_MINUTES)));
     }
   SMC_Log(StringFormat("Lots: %s | L1 %.2f %s | L2 %.2f %s | L3 %.2f %s | risk-mode target %.1f%%",
                        EnumToString(InpLotMode), InpLot1, InpUseLayer1 ? "on" : "off", InpLot2, InpUseLayer2 ? "on" : "off",
                        InpLot3, InpUseLayer3 ? "on" : "off", InpRiskPercentPerSetup));
   SMC_Log(StringFormat("Risk: max %.1f%%/setup | daily loss %.1f%% | max DD %.1f%% | spread <= %d pts | max positions %d",
                        InpMaxRiskPercentPerSetup, InpMaxDailyLossPercent, InpMaxTotalDrawdownPercent,
                        InpMaxSpreadPoints, InpMaxOpenPositions));
   SMC_Log(StringFormat("Entry %s | zone %s | TP %s | BE %s | trail %s from %.1fR | filling %s | stops level %I64d pts",
                        EnumToString(InpEntryMode), EnumToString(InpEntryZone), EnumToString(InpTPMode),
                        InpUseBreakeven ? "on" : "off", EnumToString(InpTrailMode), InpTrailStartR, g_trade.FillingText(),
                        SymbolInfoInteger(g_symbol, SYMBOL_TRADE_STOPS_LEVEL)));
   SMC_Log(StringFormat("Volume min %.2f / step %.2f / max %.2f | tick value %.5f / tick size %.5f",
                        SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN), SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_STEP),
                        SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MAX), SymbolInfoDouble(g_symbol, SYMBOL_TRADE_TICK_VALUE),
                        SymbolInfoDouble(g_symbol, SYMBOL_TRADE_TICK_SIZE)));
   SMC_Log("=======================================================");
  }

//+------------------------------------------------------------------+
//| Expert initialization                                             |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_symbol = _Symbol;
   if(!ValidateInputs())
      return(INIT_PARAMETERS_INCORRECT);

   SSessionConfig sc;
   sc.enabled[KZ_ASIA]    = InpAsiaEnabled;
   sc.enabled[KZ_LONDON]  = InpLondonEnabled;
   sc.enabled[KZ_NEWYORK] = InpNYEnabled;
   sc.startMin[KZ_ASIA]    = ParseZoneTime("AsiaStart", InpAsiaStart);
   sc.endMin[KZ_ASIA]      = ParseZoneTime("AsiaEnd", InpAsiaEnd);
   sc.startMin[KZ_LONDON]  = ParseZoneTime("LondonStart", InpLondonStart);
   sc.endMin[KZ_LONDON]    = ParseZoneTime("LondonEnd", InpLondonEnd);
   sc.startMin[KZ_NEWYORK] = ParseZoneTime("NYStart", InpNYStart);
   sc.endMin[KZ_NEWYORK]   = ParseZoneTime("NYEnd", InpNYEnd);
   for(int z = 0; z < KZ_COUNT; z++)
     {
      if(sc.startMin[z] < 0 || sc.endMin[z] < 0)
         return(INIT_PARAMETERS_INCORRECT);
      sc.startMin[z] %= 1440;
      sc.endMin[z]   %= 1440;
     }
   sc.colors[KZ_ASIA]    = InpAsiaColor;
   sc.colors[KZ_LONDON]  = InpLondonColor;
   sc.colors[KZ_NEWYORK] = InpNYColor;
   sc.useManualOffset    = InpUseManualOffset;
   sc.manualOffsetHours  = InpServerGMTOffsetManual;
   sc.serverFollowsUSDST = InpServerFollowsUSDST;

   //--- drawing is skipped in fast (non-visual) tester runs unless requested
   bool tester = SMC_IsTester();
   bool visual = MQLInfoInteger(MQL_VISUAL_MODE) != 0;
   g_SMC_Draw    = InpDrawObjects && (!tester || visual || InpDrawInFastTester);
   g_SMC_Verbose = InpVerbose;

   if(!SymbolInfoInteger(g_symbol, SYMBOL_SELECT) && !SymbolSelect(g_symbol, true))
      SMC_Log("Could not select " + g_symbol + " in Market Watch");

   g_sessions.Init(sc, InpEntryTF);
   g_structure.Init(InpSwingLength, InpBOS_ConfirmByClose, InpDrawSwingLabels, "E");
   g_htf.Init(InpSwingLength, InpBOS_ConfirmByClose, false, "H");

   SLiquidityConfig lc;
   lc.useSwings      = InpUseSwingLiquidity;
   lc.useEqual       = InpUseEqualLevels;
   lc.usePrevDay     = InpUsePrevDayHL;
   lc.useAsia        = InpUseAsiaHL;
   lc.equalTolerance = InpEqualLevelTolerancePoints * SymbolInfoDouble(g_symbol, SYMBOL_POINT);
   lc.maxLevels      = 40;
   g_liq.Init(lc);

   SZoneConfig zc;
   zc.minFVGPoints = InpMinFVGSizePoints;
   zc.minFVGATR    = InpMinFVG_ATR_Multiple;
   zc.maxStored    = InpMaxStoredZones;
   zc.obBodyOnly   = InpOB_BodyOnly;
   zc.obRequireFVG = InpOB_RequireFVG;
   zc.obLookback   = InpOB_LookbackBars;
   zc.clrBullFVG   = C'20,110,70';
   zc.clrBearFVG   = C'130,35,35';
   zc.clrBullOB    = C'30,70,150';
   zc.clrBearOB    = C'170,95,20';
   zc.clrMitigated = C'70,70,70';
   g_zones.Init(g_symbol, InpEntryTF, zc);

   SSignalConfig gc;
   gc.allowCHoCH            = InpAllowCHoCH;
   gc.allowBOS              = InpAllowBOS;
   gc.requireSweep          = InpRequireSweep;
   gc.sweepValidityBars     = InpSweepValidityBars;
   gc.requireZone           = (InpEntryMode == ENTRY_LIMIT || InpEntryMode == ENTRY_BOTH) || InpRequireZoneForMarketStop;
   gc.entryZone             = InpEntryZone;
   gc.requireFreshZone      = InpRequireFreshZone;
   gc.slAnchor              = InpSLAnchor;
   gc.bufferMode            = InpSLBufferMode;
   gc.bufferPoints          = InpSL_BufferPoints;
   gc.bufferATR             = InpSL_BufferATR;
   gc.stopEntryBufferPoints = InpStopEntryBufferPoints;
   gc.obLookback            = InpOB_LookbackBars;
   g_signal.Init(g_symbol, InpEntryTF, gc, GetPointer(g_structure), GetPointer(g_liq), GetPointer(g_zones));

   SRiskConfig rc;
   rc.magic                = InpMagic;
   rc.lotMode              = InpLotMode;
   rc.lots[0]              = InpLot1;
   rc.lots[1]              = InpLot2;
   rc.lots[2]              = InpLot3;
   rc.layerOn[0]           = InpUseLayer1 && InpLot1 > 0.0;
   rc.layerOn[1]           = InpUseLayer2 && InpLot2 > 0.0;
   rc.layerOn[2]           = InpUseLayer3 && InpLot3 > 0.0;
   rc.riskPercent          = InpRiskPercentPerSetup;
   rc.maxRiskPercent       = InpMaxRiskPercentPerSetup;
   rc.maxDailyLossPercent  = InpMaxDailyLossPercent;
   rc.maxDrawdownPercent   = InpMaxTotalDrawdownPercent;
   rc.resetDrawdownLock    = InpResetDrawdownLock;
   rc.maxSpreadPoints      = InpMaxSpreadPoints;
   rc.useFridayFilter      = InpUseFridayFilter;
   rc.fridayCutoffHour     = InpFridayCutoffHour;
   rc.closePendingsWeekend = InpClosePendingsBeforeWeekend;
   rc.fridayPendingsHour   = InpFridayPendingsHour;
   rc.useNewsFilter        = InpUseNewsFilter;
   rc.newsBlockMinutes     = InpNewsBlockMinutes;
   if(!g_risk.Init(g_symbol, rc))
     {
      Print("Risk manager init failed for ", g_symbol);
      return(INIT_FAILED);
     }

   STradeConfig tc;
   tc.magic                  = InpMagic;
   tc.tf                     = InpEntryTF;
   tc.deviationPoints        = InpDeviationPoints;
   tc.maxRetries             = InpMaxRetries;
   tc.retryDelayMs           = InpRetryDelayMs;
   tc.tpMode                 = InpTPMode;
   tc.singleR                = InpSingleTP_R;
   tc.tp1Percent             = InpTP1ClosePercent;
   tc.tp2Percent             = InpTP2ClosePercent;
   tc.useBreakeven           = InpUseBreakeven;
   tc.beOffsetPoints         = InpBE_OffsetPoints;
   tc.trailMode              = InpTrailMode;
   tc.trailStartR            = InpTrailStartR;
   tc.trailPoints            = InpTrailFixedPoints;
   tc.trailATRMult           = InpTrailATRMultiplier;
   tc.trailStepPoints        = InpTrailStepPoints;
   tc.trailSwingBufferPoints = InpTrailSwingBufferPoints;
   tc.pendingExpiryBars      = InpPendingExpiryBars;
   tc.drawPlan               = true;
   if(!g_trade.Init(g_symbol, tc, GetPointer(g_risk)))
     {
      Print("Trade manager init failed for ", g_symbol);
      return(INIT_FAILED);
     }
   if(!g_trade.IsHedging())
      SMC_Log("WARNING: netting account - layers merge into one position and only one setup runs at a time. "
              "A hedging account is recommended.");

   g_dash.Init(InpShowDashboard, 10, 20, 9, InpDashBackground, InpDashText);

   g_hATR = iATR(g_symbol, InpEntryTF, 14);
   if(g_hATR == INVALID_HANDLE)
     {
      Print("Failed to create ATR handle, error ", GetLastError());
      return(INIT_FAILED);
     }

   LoadNewsTimes();
   g_trade.Recover();

   //--- history may still be downloading: OnTick retries until it succeeds
   g_ready    = RebuildEntryHistory();
   g_htfReady = RebuildHTFHistory();
   g_prevZone = -2;
   PrintStartupSummary();
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Expert deinitialization: release the indicator, remove objects.   |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_hATR != INVALID_HANDLE)
     {
      IndicatorRelease(g_hATR);
      g_hATR = INVALID_HANDLE;
     }
   g_dash.Destroy();
   ObjectsDeleteAll(0, SMCKZ_PREFIX);
   ChartRedraw(0);
   SMC_Log("Stopped, reason code " + IntegerToString(reason));
  }

//+------------------------------------------------------------------+
//| Every tick: protection, trade management (24/5), then detection   |
//| once per new bar.                                                 |
//+------------------------------------------------------------------+
void OnTick()
  {
   datetime now = SMC_ServerNow();

   if(!g_ready || !g_htfReady)
     {
      if(!g_ready)
         g_ready = RebuildEntryHistory();
      if(!g_htfReady)
         g_htfReady = RebuildHTFHistory();
      if(!g_ready || !g_htfReady)
        {
         if(now - g_lastWaitLog >= 60)
           {
            SMC_Log("Waiting for price/ATR history to load...");
            g_lastWaitLog = now;
           }
         //--- open trades are still managed while history loads
        }
     }

   g_risk.Update(now);
   bool marketOpen = g_risk.IsMarketOpen(now);

   //--- max drawdown: stop for good (until ResetDrawdownLock)
   if(g_risk.TakeJustStopped())
     {
      string msg = StringFormat("SMC_KillZone_EA %s: max drawdown %.1f%% reached - EA STOPPED", g_symbol, g_risk.DrawdownPct());
      SMC_Log(msg);
      if(!SMC_IsTester())
         Alert(msg);
      if(InpCloseAllOnMaxDrawdown && marketOpen)
         g_trade.CloseAllPositions("max drawdown");
     }
   if(marketOpen)
     {
      if(g_risk.Stopped() || g_risk.DailyLimitHit())
         g_trade.CancelAllPendings(g_risk.Stopped() ? "EA stopped" : "daily loss limit");
      if(g_risk.WeekendPendingsCutoff(now))
         g_trade.CancelAllPendings("weekend");
      datetime newsTime = 0;
      if(InpNewsCancelPendings && g_risk.NewsBlocked(now, newsTime))
         g_trade.CancelAllPendings("news window");
     }

   //--- kill zone transitions
   int zone = g_sessions.ActiveZone(now, true);
   if(g_prevZone >= 0 && zone != g_prevZone && InpClosePendingsAtKZEnd)
      g_kzCancelDue = true;
   g_prevZone = zone;
   if(g_kzCancelDue && marketOpen)
     {
      g_trade.CancelAllPendings("kill zone ended");
      g_kzCancelDue = false;
     }

   //--- trade management runs every tick
   SManageInput mi;
   SSwing lo, hi;
   g_structure.LastLow(lo);
   g_structure.LastHigh(hi);
   mi.now            = now;
   mi.atr            = g_lastATR;
   mi.swingLowValid  = lo.valid;
   mi.swingLow       = lo.price;
   mi.swingHighValid = hi.valid;
   mi.swingHigh      = hi.price;
   mi.marketOpen     = marketOpen;
   g_trade.Manage(mi);

   //--- detection once per new bar
   if(g_htfReady)
      ProcessNewHTFBars();
   if(g_ready && g_htfReady)
      ProcessNewEntryBars();

   UpdateDashboard(now, zone);
  }

//+------------------------------------------------------------------+
//| Strategy Tester custom criterion:                                 |
//|   profit factor x recovery factor, scaled down below the minimum  |
//|   trade count so tiny samples cannot win an optimisation.         |
//+------------------------------------------------------------------+
double OnTester()
  {
   double trades = TesterStatistics(STAT_TRADES);
   if(trades <= 0.0)
      return(0.0);
   double pf = TesterStatistics(STAT_PROFIT_FACTOR);
   double rf = TesterStatistics(STAT_RECOVERY_FACTOR);
   if(pf > 10.0)
      pf = 10.0;                                   // no-loss runs report huge values
   double score = (rf > 0.0) ? pf * rf : rf;       // losing runs stay negative
   if(InpMinTradesForScore > 0 && trades < InpMinTradesForScore)
     {
      if(score > 0.0)
         score *= trades / InpMinTradesForScore;
      else
         score -= (InpMinTradesForScore - trades);
     }
   return(score);
  }
//+------------------------------------------------------------------+
