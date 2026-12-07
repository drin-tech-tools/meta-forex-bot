//+------------------------------------------------------------------+
//|                                             SMC_StopLayer_EA.mq5 |
//|  Layered breakout EA: up to 5 BUY STOP / SELL STOP layers beyond  |
//|  a breakout level, shared stop loss, per-layer 1R/2R/3R targets,  |
//|  break-even and trailing. SMC filters are optional; defaults      |
//|  trade 24/5 so the EA places orders regularly.                    |
//|                                                                   |
//|  Install: copy the whole folder to                                |
//|           MQL5/Experts/SMC_StopLayer_EA/  and compile this file.  |
//|  Independent of SMC_KillZone_EA (own includes, own magic number). |
//+------------------------------------------------------------------+
#property copyright "drin-tech-tools"
#property link      "https://github.com/drin-tech-tools/meta-forex-bot"
#property version   "1.00"
#property description "SMC StopLayer: up to 5 layered BUY STOP / SELL STOP orders beyond a breakout level,"
#property description "shared stop loss, per-layer 1R/2R/3R targets, break-even, trailing and account protection."

#include "SL_Config.mqh"
#include "SL_Utils.mqh"
#include "SL_Sessions.mqh"
#include "SL_Structure.mqh"
#include "SL_Zones.mqh"
#include "SL_Liquidity.mqh"
#include "SL_Filters.mqh"
#include "SL_Levels.mqh"
#include "SL_RiskManager.mqh"
#include "SL_OrderManager.mqh"
#include "SL_Signal.mqh"
#include "SL_TradeManager.mqh"
#include "SL_Dashboard.mqh"

#define SL_LIVE_BARS 400   // bars copied per new bar (gap larger than this = full rebuild)

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group "=== 1. General ==="
input ulong           InpMagic                 = 20261208;      // Magic number (SMC_KillZone_EA uses 26120701)
input ENUM_TIMEFRAMES InpEntryTF               = PERIOD_M5;     // Entry / signal timeframe
input ENUM_TIMEFRAMES InpBiasTF                = PERIOD_H1;     // Higher timeframe for the bias filter
input int             InpATRPeriod             = 14;            // ATR period (entry timeframe)
input int             InpHistoryBars           = 1000;          // Entry-TF bars replayed at start-up
input int             InpHTFHistoryBars        = 500;           // HTF bars replayed at start-up
input bool            InpVerbose               = true;          // Extra logging in the Experts tab

input group "=== 2. Sessions (optional - OFF = trade 24/5) ==="
input bool            InpUseSessionFilter      = false;         // Only place new orders inside the sessions below
input bool            InpAsiaEnabled           = true;          // Asia session allowed
input string          InpAsiaStart             = "20:00";       // Asia start (New York time, HH:MM)
input string          InpAsiaEnd               = "00:00";       // Asia end (New York time)
input bool            InpLondonEnabled         = true;          // London session allowed
input string          InpLondonStart           = "02:00";       // London start (New York time)
input string          InpLondonEnd             = "05:00";       // London end (New York time)
input bool            InpNYEnabled             = true;          // New York session allowed
input string          InpNYStart               = "07:00";       // New York start (New York time)
input string          InpNYEnd                 = "10:00";       // New York end (New York time)
input bool            InpClosePendingsAtSessionEnd = true;      // Delete pendings when a session ends (filter ON only)
input bool            InpUseManualOffset       = false;         // Force the manual server GMT offset (tester always uses it)
input int             InpServerGMTOffsetManual = 2;             // Server GMT offset in winter (Pepperstone = 2)
input bool            InpServerFollowsUSDST    = true;          // Server adds +1h during US DST (Pepperstone = true)

input group "=== 3. Safety windows (always on unless disabled) ==="
input bool            InpUseRolloverFilter     = true;          // No new orders around the daily rollover
input int             InpDayStartBlockMinutes  = 20;            // Minutes blocked after server midnight
input int             InpDayEndBlockMinutes    = 20;            // Minutes blocked before server midnight
input bool            InpDeletePendingsInRollover = true;       // Delete pendings during the rollover window (spread spikes)
input bool            InpUseFridayCutoff       = true;          // Weekend protection
input int             InpFridayCutoffHour      = 21;            // Friday server hour: no new orders, pendings deleted
input bool            InpClosePositionsAtFridayCutoff = false;  // Also close open positions at the Friday cut-off

input group "=== 4. Breakout levels ==="
input ENUM_SL_LEVEL_MODE     InpLevelMode      = LVL_SWING_LEVELS; // Where the stop orders go
input int                    InpSwingLength    = 3;             // Fractal swing length (bars each side)
input int                    InpRangeBars      = 12;            // RANGE_BOX: closed bars in the box
input ENUM_SL_SESSION_SOURCE InpSessionSource  = SSRC_ASIA;     // SESSION_RANGE: which session
input ENUM_SL_BUFFER_MODE    InpEntryBufferMode = BUFM_ATR;     // Entry offset beyond the level
input int                    InpEntryBufferPoints = 20;         // Entry offset in points (POINTS mode)
input double                 InpEntryBuffer_ATR = 0.10;         // Entry offset as ATR multiple (ATR mode)
input bool                   InpAddSpreadToBuyStop = true;      // Add the spread to buy stops (they trigger on Ask)
input double                 InpMinDistanceATR = 0.20;          // Skip if the level is closer than this x ATR
input double                 InpMinRangeATR    = 0.50;          // Skip ranges narrower than this x ATR (0 = off, not PREV_DAY)
input double                 InpMaxRangeATR    = 25.0;          // Skip ranges wider than this x ATR (0 = off, not PREV_DAY)

input group "=== 5. Signal filters (optional) ==="
input ENUM_SL_STRICTNESS InpSignalStrictness   = STR_BALANCED;  // Filter preset
input bool            InpUseCustomFilters      = false;         // Use the toggles below instead of the preset
input bool            InpUseHTFBias            = true;          // [custom] HTF bias must agree (Undefined = both sides)
input bool            InpRequireBOSorCHoCH     = false;         // [custom] BOS/CHoCH in the trade direction required
input int             InpBOSLookbackBars       = 20;            // BOS/CHoCH must be within N bars
input bool            InpRequireFVG            = false;         // [custom] fresh FVG in the trade direction required
input double          InpFVGMinSizeATR         = 0.30;          // Minimum FVG height x ATR
input int             InpFVGLookbackBars       = 30;            // FVG must be within N bars
input bool            InpRequireOrderBlock     = false;         // [custom] valid order block required
input int             InpOBLookbackBars        = 30;            // Order block must be within N bars
input bool            InpOB_BodyOnly           = false;         // Order block = candle body only
input bool            InpRequireLiquiditySweep = false;         // [custom] opposite-side liquidity sweep required
input int             InpSweepLookbackBars     = 30;            // Sweep must be within N bars
input bool            InpBOS_ConfirmByClose    = true;          // Structure breaks need a candle close
input bool            InpDrawStructure         = true;          // Draw swings, BOS/CHoCH, FVG and OB objects

input group "=== 6. Orders / layers ==="
input ENUM_SL_SIDES   InpSides                 = SIDE_BOTH;     // Which sides to trade
input bool            InpUseOCO                = true;          // First fill cancels the opposite side
input ENUM_SL_SPACING InpLayerSpacing          = SPC_STAGGERED; // Layer spacing
input double          InpLayerStep_ATR         = 0.25;          // STAGGERED step x ATR
input int             InpLayerStepPoints       = 0;             // STAGGERED step in points (> 0 overrides ATR)
input bool            InpUseLayer1             = true;          // Layer 1 enabled
input double          InpLot1                  = 0.10;          // Layer 1 lots
input bool            InpUseLayer2             = true;          // Layer 2 enabled
input double          InpLot2                  = 0.20;          // Layer 2 lots
input bool            InpUseLayer3             = true;          // Layer 3 enabled
input double          InpLot3                  = 0.30;          // Layer 3 lots
input bool            InpUseLayer4             = true;          // Layer 4 enabled
input double          InpLot4                  = 0.40;          // Layer 4 lots
input bool            InpUseLayer5             = true;          // Layer 5 enabled
input double          InpLot5                  = 0.90;          // Layer 5 lots
input int             InpMaxOpenPositions      = 5;             // Max open positions of this EA on this symbol
input int             InpMaxSignalsPerDay      = 4;             // Max filled signals per server day (0 = no limit)
input int             InpPendingExpiryBars     = 12;            // Delete unfilled layers after N entry bars (0 = off)

input group "=== 7. Stop loss / take profit ==="
input ENUM_SL_SL_MODE InpSLMode                = SLM_ATR;       // Shared stop loss mode
input double          InpSL_ATR_Multiplier     = 1.5;           // ATR mode: SL = Layer1 entry -/+ this x ATR
input int             InpSL_FixedPoints        = 500;           // FIXED_POINTS mode: SL distance from Layer 1
input double          InpSL_OppositeBuffer_ATR = 0.10;          // OPPOSITE_LEVEL mode: buffer beyond the range x ATR
input ENUM_SL_TP_MODE InpTPMode                = TPM_PER_LAYER; // Take-profit mode
input double          InpTP_L1_R               = 1.0;           // PER_LAYER: Layer 1 target (R)
input double          InpTP_L2_R               = 1.0;           // PER_LAYER: Layer 2 target (R)
input double          InpTP_L3_R               = 2.0;           // PER_LAYER: Layer 3 target (R)
input double          InpTP_L4_R               = 2.0;           // PER_LAYER: Layer 4 target (R)
input double          InpTP_L5_R               = 3.0;           // PER_LAYER: Layer 5 target (R)
input ENUM_SL_SAME_R  InpAllSameR              = SAMER_2R;      // ALL_SAME_R: target for every layer

input group "=== 8. Break-even ==="
input bool            InpUseBreakeven          = true;          // Move the shared SL to break-even
input double          InpBE_TriggerR           = 1.0;           // Trigger: price moved this many R from the reference
input int             InpBE_OffsetPoints       = 10;            // SL = reference + offset (points)
input ENUM_SL_BE_REF  InpBE_Reference          = BER_LAYER1;    // Break-even reference price

input group "=== 9. Trailing stop ==="
input ENUM_SL_TRAIL   InpTrailMode             = TRM_ATR;       // Trailing mode
input double          InpTrailStartR           = 1.0;           // Start trailing after this many R
input int             InpTrailFixedPoints      = 300;           // FIXED_POINTS distance
input double          InpTrailATRMultiplier    = 1.0;           // ATR distance multiple
input int             InpTrailSwingBufferPoints = 30;           // SWING mode buffer beyond the swing (points)
input int             InpTrailStepPoints       = 20;            // Minimum SL improvement per modification (points)
input bool            InpTrailOncePerBar       = true;          // At most one trailing move per entry bar

input group "=== 10. Risk management ==="
input ENUM_SL_LOT_MODE InpLotMode              = LOTM_FIXED_LADDER; // Lot mode
input double          InpRiskPercentPerSignal  = 2.0;           // RISK_SCALED: combined risk of all layers (% equity)
input double          InpMaxRiskPercentPerSignal = 5.0;         // Hard cap on combined risk (% equity) - scales lots down
input double          InpMaxMarginUsePercent   = 80.0;          // Max share of free margin one signal may need (%)
input double          InpMaxDailyLossPercent   = 6.0;           // Stop for the day at this loss (% of day-start equity, 0 = off)
input double          InpMaxDrawdownPercent    = 20.0;          // Stop the EA at this drawdown from the equity peak (0 = off)
input bool            InpCloseAllOnMaxDrawdown = true;          // Close positions when the drawdown stop triggers
input bool            InpResetDrawdownLock     = false;         // Clear a saved drawdown stop at start-up
input bool            InpSendPushNotifications = false;         // Push notification on the drawdown stop
input int             InpMaxSpreadPoints       = 50;            // No new orders above this spread (points, 0 = off)

input group "=== 11. News filter (manual list) ==="
input bool            InpUseNewsFilter         = false;         // Block new orders around listed news times
input string          InpNewsTimes             = "";            // "yyyy.mm.dd hh:mi; yyyy.mm.dd hh:mi; ..."
input ENUM_SL_NEWS_TZ InpNewsTimeZone          = NTZ_NEWYORK;   // Time zone of the list
input int             InpNewsBlockMinutes      = 30;            // Minutes blocked before and after each event
input bool            InpNewsDeletePendings    = true;          // Delete pendings inside a news window

input group "=== 12. Execution ==="
input int             InpDeviationPoints       = 30;            // Max slippage for closes (points)
input int             InpMaxRetries            = 3;             // Retries on requote / price changed / timeout
input int             InpRetryDelayMs          = 300;           // Delay between retries (ms)

input group "=== 13. Visuals ==="
input bool            InpDrawObjects           = true;          // Draw levels, layers, SL/TP and structure
input bool            InpDrawInFastTester      = false;         // Also draw in non-visual tester runs (slower)
input bool            InpShowDashboard         = true;          // Show the dashboard (top-right)
input int             InpDashFontSize          = 9;             // Dashboard font size
input int             InpVisualHistoryBars     = 1500;          // Delete drawings older than N entry bars
input bool            InpDrawSessions          = true;          // Shade sessions (filter ON only)
input color           InpAsiaColor             = C'25,35,60';   // Asia shading
input color           InpLondonColor           = C'25,55,40';   // London shading
input color           InpNYColor               = C'60,35,25';   // New York shading
input color           InpBuyColor              = clrDodgerBlue; // Buy plan colour
input color           InpSellColor             = clrOrangeRed;  // Sell plan colour
input color           InpSLColor               = clrRed;        // Stop-loss line colour
input color           InpTPColor               = clrLimeGreen;  // Take-profit lines colour
input color           InpDashBackground        = C'18,18,24';   // Dashboard background
input color           InpDashText              = clrWhite;      // Dashboard text

input group "=== 14. Strategy Tester ==="
input int             InpMinTradesForScore     = 50;            // OnTester: fewer trades are penalised
input double          InpMaxDDForScore         = 25.0;          // OnTester: equity DD above this % is penalised

//+------------------------------------------------------------------+
//| Modules and state                                                 |
//+------------------------------------------------------------------+
CSLSessions      g_sessions;
CSLStructure     g_structure;       // entry timeframe
CSLStructure     g_htf;             // bias timeframe
CSLZones         g_zones;
CSLLiquidity     g_liq;
CSLFilters       g_filters;
CSLLevels        g_levels;
CSLRiskManager   g_risk;
CSLOrderManager  g_om;
CSLPlanner       g_planner;
CSLTradeManager  g_trade;
CSLDashboard     g_dash;
CSLSkipStats     g_skips;

string      g_symbol          = "";
int         g_hATR            = INVALID_HANDLE;
bool        g_inited          = false;
bool        g_ready           = false;
bool        g_htfReady        = false;
bool        g_netting         = false;
datetime    g_lastBarTime     = 0;
datetime    g_lastHTFBarTime  = 0;
long        g_seq             = 0;
double      g_lastATR         = 0.0;
SSLLevelSet g_lv;
bool        g_levelsOk        = false;
string      g_levelWhy        = "";
int         g_prevZone        = -2;
datetime    g_lastWaitLog     = 0;
uint        g_lastDashMs      = 0;
string      g_lastArm         = "-";
bool        g_layerOn[SL_LAYERS];

//+------------------------------------------------------------------+
//| Helpers                                                           |
//+------------------------------------------------------------------+
int ParseZoneTime(const string name, const string value)
  {
   int m = SL_ParseHHMM(value);
   if(m < 0)
      PrintFormat("Input %s = '%s' is not a valid HH:MM time", name, value);
   return(m);
  }

double InputLot(const int i)
  {
   switch(i)
     {
      case 0: return(InpLot1);
      case 1: return(InpLot2);
      case 2: return(InpLot3);
      case 3: return(InpLot4);
      default: return(InpLot5);
     }
  }

bool InputLayerOn(const int i)
  {
   switch(i)
     {
      case 0: return(InpUseLayer1);
      case 1: return(InpUseLayer2);
      case 2: return(InpUseLayer3);
      case 3: return(InpUseLayer4);
      default: return(InpUseLayer5);
     }
  }

bool SideEnabled(const int dir)
  {
   if(dir > 0 && InpSides == SIDE_SELL_ONLY)
      return(false);
   if(dir < 0 && InpSides == SIDE_BUY_ONLY)
      return(false);
   return(g_risk.DirectionAllowed(dir));
  }

//--- Without OCO both sides can fill: each side gets half of the risk budget.
double BudgetFraction()
  {
   return((!InpUseOCO && InpSides == SIDE_BOTH && !g_netting) ? 0.5 : 1.0);
  }

void RecordSkip(const ENUM_SL_SKIP cat, const string why)
  {
   g_skips.Record(cat, why, SL_ServerNow());
   SL_LogV("Skip [" + g_skips.CategoryName(cat) + "]: " + why);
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
   if(InpRangeBars < 2 || InpRangeBars > 300)
     {
      Print("RangeBars must be 2..300");
      ok = false;
     }
   if(InpATRPeriod < 1 || InpATRPeriod > 500)
     {
      Print("ATRPeriod must be 1..500");
      ok = false;
     }
   bool anyLayer = false;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(InputLot(i) < 0.0)
        {
         PrintFormat("Lot%d must be >= 0", i + 1);
         ok = false;
        }
      if(InputLayerOn(i) && InputLot(i) > 0.0)
         anyLayer = true;
     }
   if(!anyLayer)
     {
      Print("At least one layer must be enabled with a lot > 0");
      ok = false;
     }
   if(InpTP_L1_R <= 0.0 || InpTP_L2_R <= 0.0 || InpTP_L3_R <= 0.0 || InpTP_L4_R <= 0.0 || InpTP_L5_R <= 0.0)
     {
      Print("TP_Lx_R targets must be > 0");
      ok = false;
     }
   if(InpSL_ATR_Multiplier <= 0.0 || InpSL_FixedPoints <= 0 || InpSL_OppositeBuffer_ATR < 0.0)
     {
      Print("SL_ATR_Multiplier and SL_FixedPoints must be > 0, SL_OppositeBuffer_ATR >= 0");
      ok = false;
     }
   if(InpEntryBufferPoints < 0 || InpEntryBuffer_ATR < 0.0 || InpMinDistanceATR < 0.0 ||
      InpMinRangeATR < 0.0 || InpMaxRangeATR < 0.0 || InpLayerStep_ATR < 0.0 || InpLayerStepPoints < 0)
     {
      Print("Buffers, distances, range limits and layer steps must be >= 0");
      ok = false;
     }
   if(InpMaxRangeATR > 0.0 && InpMinRangeATR >= InpMaxRangeATR)
     {
      Print("MinRangeATR must be below MaxRangeATR");
      ok = false;
     }
   if(InpMaxRiskPercentPerSignal <= 0.0 || InpMaxRiskPercentPerSignal > 100.0)
     {
      Print("MaxRiskPercentPerSignal must be in (0, 100]");
      ok = false;
     }
   if(InpLotMode == LOTM_RISK_SCALED && InpRiskPercentPerSignal <= 0.0)
     {
      Print("RiskPercentPerSignal must be > 0 in RISK_SCALED_LADDER mode");
      ok = false;
     }
   if(InpMaxMarginUsePercent <= 0.0 || InpMaxMarginUsePercent > 100.0)
     {
      Print("MaxMarginUsePercent must be in (0, 100]");
      ok = false;
     }
   if(InpMaxDailyLossPercent < 0.0 || InpMaxDrawdownPercent < 0.0 || InpMaxSpreadPoints < 0)
     {
      Print("Loss limits and MaxSpreadPoints must be >= 0");
      ok = false;
     }
   if(InpMaxOpenPositions < 0 || InpMaxSignalsPerDay < 0 || InpPendingExpiryBars < 0)
     {
      Print("MaxOpenPositions, MaxSignalsPerDay and PendingExpiryBars must be >= 0");
      ok = false;
     }
   if(InpServerGMTOffsetManual < -12 || InpServerGMTOffsetManual > 14)
     {
      Print("ServerGMTOffsetManual must be between -12 and +14");
      ok = false;
     }
   if(InpFridayCutoffHour < 0 || InpFridayCutoffHour > 23)
     {
      Print("FridayCutoffHour must be 0..23");
      ok = false;
     }
   if(InpDayStartBlockMinutes < 0 || InpDayEndBlockMinutes < 0 || InpDayStartBlockMinutes + InpDayEndBlockMinutes >= 1440)
     {
      Print("Rollover block minutes must be >= 0 and leave part of the day open");
      ok = false;
     }
   if(InpHistoryBars < 100 || InpHTFHistoryBars < 50)
     {
      Print("HistoryBars must be >= 100 and HTFHistoryBars >= 50");
      ok = false;
     }
   if(InpBOSLookbackBars < 1 || InpFVGLookbackBars < 1 || InpOBLookbackBars < 1 || InpSweepLookbackBars < 1 || InpFVGMinSizeATR < 0.0)
     {
      Print("Filter look-backs must be >= 1 and FVGMinSizeATR >= 0");
      ok = false;
     }
   if(InpBE_TriggerR <= 0.0 || InpBE_OffsetPoints < 0)
     {
      Print("BE_TriggerR must be > 0 and BE_OffsetPoints >= 0");
      ok = false;
     }
   if(InpTrailStartR < 0.0 || InpTrailATRMultiplier <= 0.0 || InpTrailFixedPoints <= 0 ||
      InpTrailStepPoints < 0 || InpTrailSwingBufferPoints < 0)
     {
      Print("Trailing settings must be positive");
      ok = false;
     }
   if(InpMaxRetries < 0 || InpMaxRetries > 10 || InpRetryDelayMs < 0 || InpDeviationPoints < 0)
     {
      Print("MaxRetries must be 0..10, RetryDelayMs and DeviationPoints >= 0");
      ok = false;
     }
   if(InpNewsBlockMinutes < 0)
     {
      Print("NewsBlockMinutes must be >= 0");
      ok = false;
     }
   if(PeriodSeconds(InpBiasTF) < PeriodSeconds(InpEntryTF))
     {
      Print("BiasTF must be >= the entry timeframe");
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
         SL_Log("News time ignored (expected yyyy.mm.dd hh:mi): '" + s + "'");
         continue;
        }
      if(InpNewsTimeZone == NTZ_NEWYORK)
         t = g_sessions.NYToServer(t);
      int k = ArraySize(times);
      ArrayResize(times, k + 1);
      times[k] = t;
     }
   g_risk.SetNewsTimes(times);
   if(InpUseNewsFilter)
      SL_Log(StringFormat("News filter: %d time(s) loaded, blocking +/- %d min", ArraySize(times), InpNewsBlockMinutes));
  }

//+------------------------------------------------------------------+
//| Global gate for NEW orders.                                       |
//|   kind: 0 = OK, 1 = WAITING, 2 = PAUSED, 3 = STOPPED              |
//+------------------------------------------------------------------+
bool TradingGate(const datetime now, string &why, ENUM_SL_SKIP &cat, int &kind)
  {
   why  = "";
   kind = 0;
   cat  = SKIP_LIMITS;
   datetime newsTime = 0;
   if(g_risk.Stopped())
     {
      why  = StringFormat("max drawdown %.1f%% reached", InpMaxDrawdownPercent);
      kind = 3;
      return(false);
     }
   if(g_risk.DailyLimitHit())
     {
      why  = StringFormat("daily loss limit %.1f%% reached", InpMaxDailyLossPercent);
      kind = 2;
      return(false);
     }
   cat = SKIP_BROKER;
   if(!g_risk.TradingPermitted(why))
     {
      kind = 2;
      return(false);
     }
   if(!g_risk.IsMarketOpen(now))
     {
      why  = "market closed";
      kind = 2;
      return(false);
     }
   cat = SKIP_SESSION;
   if(InpUseFridayCutoff && g_sessions.FridayCutoff(now, InpFridayCutoffHour))
     {
      why  = StringFormat("Friday cut-off (%02d:00 server)", InpFridayCutoffHour);
      kind = 2;
      return(false);
     }
   if(InpUseRolloverFilter && g_sessions.InRolloverWindow(now, InpDayStartBlockMinutes, InpDayEndBlockMinutes))
     {
      why  = "daily rollover window";
      kind = 2;
      return(false);
     }
   cat = SKIP_NEWS;
   if(g_risk.NewsBlocked(now, newsTime))
     {
      why  = "news at " + TimeToString(newsTime, TIME_DATE | TIME_MINUTES);
      kind = 2;
      return(false);
     }
   cat = SKIP_SPREAD;
   if(!g_risk.SpreadOk())
     {
      why  = StringFormat("spread %d > %d points", g_risk.SpreadPoints(), InpMaxSpreadPoints);
      kind = 2;
      return(false);
     }
   cat = SKIP_SESSION;
   if(InpUseSessionFilter && g_sessions.ActiveZone(now, true) < 0)
     {
      why  = "outside the enabled sessions";
      kind = 1;
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Level lines on the chart (refreshed every bar).                   |
//+------------------------------------------------------------------+
void DrawLevels(const datetime barTime)
  {
   if(!g_SL_Draw)
      return;
   datetime t2 = barTime + 6 * PeriodSeconds(InpEntryTF);
   datetime t1 = (g_lv.fromTime > 0) ? g_lv.fromTime : barTime - 20 * PeriodSeconds(InpEntryTF);
   if(g_levelsOk && g_lv.buyValid)
      SL_DrawLevel(SMCSL_PREFIX + "LVL_BUY", t1, t2, g_lv.buyLevel, "Buy level (" + g_levels.ModeText() + ")", InpBuyColor, STYLE_DASHDOT);
   else
      SL_DeleteLevel(SMCSL_PREFIX + "LVL_BUY");
   if(g_levelsOk && g_lv.sellValid)
      SL_DrawLevel(SMCSL_PREFIX + "LVL_SELL", t1, t2, g_lv.sellLevel, "Sell level (" + g_levels.ModeText() + ")", InpSellColor, STYLE_DASHDOT);
   else
      SL_DeleteLevel(SMCSL_PREFIX + "LVL_SELL");
  }

//+------------------------------------------------------------------+
//| Signal logic for the newest closed bar (r[1]). Runs once per bar. |
//+------------------------------------------------------------------+
void OnNewClosedBar(const MqlRates &r[], const double atr)
  {
   datetime now      = SL_ServerNow();
   datetime dayStart = SL_DayStart(now);

   //--- trailing reference swings
   SSLSwing lo, hi;
   g_structure.LastLow(lo);
   g_structure.LastHigh(hi);
   g_trade.SetSwings(lo.valid ? lo.price : 0.0, hi.valid ? hi.price : 0.0);

   //--- 1) levels for this bar
   g_levelsOk = g_levels.Compute(r, g_lv, g_levelWhy);
   DrawLevels(r[0].time);

   //--- 2) unfilled legs: cancel sides that are no longer allowed, re-price the rest
   for(int s = 0; s < 2; s++)
     {
      int    dir = (s == 0) ? 1 : -1;
      string why = "";
      if(!g_trade.HasUnfilledLeg(dir))
         continue;
      if(!SideEnabled(dir))
         g_trade.CancelUnfilled(dir, "side disabled");
      else
         if(!g_filters.HTFAllows(dir, why))
            g_trade.CancelUnfilled(dir, why);
     }
   if(g_levelsOk && atr > 0.0)
      g_trade.UpdatePendingLegs(g_lv, r[1].close, atr, BudgetFraction());

   //--- 3) global gate for new orders
   string       why  = "";
   ENUM_SL_SKIP cat  = SKIP_LIMITS;
   int          kind = 0;
   if(!TradingGate(now, why, cat, kind))
     {
      RecordSkip(cat, why);
      return;
     }
   if(atr <= 0.0)
     {
      RecordSkip(SKIP_LEVEL, "ATR not ready");
      return;
     }
   if(!g_levelsOk)
     {
      RecordSkip(SKIP_LEVEL, g_levelWhy);
      return;
     }

   //--- 4) arm new legs
   for(int s = 0; s < 2; s++)
     {
      int dir = (s == 0) ? 1 : -1;
      if(!SideEnabled(dir) || g_trade.HasLiveLeg(dir))
         continue;
      if(g_netting && g_trade.OpenLayers() > 0)
        {
         RecordSkip(SKIP_LIMITS, "netting account: one signal at a time");
         return;
        }
      if(!g_trade.SignalBudgetAllows(dir, InpMaxSignalsPerDay, dayStart))
        {
         RecordSkip(SKIP_LIMITS, StringFormat("MaxSignalsPerDay (%d) reached", InpMaxSignalsPerDay));
         continue;
        }
      if(!g_filters.Check(dir, g_seq, why, cat))
        {
         RecordSkip(cat, SL_DirText(dir) + ": " + why);
         continue;
        }
      if(!g_trade.TryArm(dir, g_lv, r[1].close, atr, BudgetFraction(), why, cat))
        {
         RecordSkip(cat, SL_DirText(dir) + ": " + why);
         continue;
        }
      g_lastArm = StringFormat("%s %s STOP @ %s", TimeToString(now, TIME_MINUTES), SL_DirText(dir),
                               DoubleToString(dir > 0 ? g_lv.buyLevel : g_lv.sellLevel, _Digits));
     }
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

   //--- sessions first (Asia range), then sweeps against existing pools,
   //--- then FVG / OB states, then structure (which may add new pools)
   g_sessions.ProcessBar(r[k]);
   SSLSessionRange asia;
   asia.Reset();
   if(g_sessions.LastRange(SL_KZ_ASIA, asia))
      g_liq.SetAsiaRange(asia);
   g_liq.ProcessBar(r[k], g_seq);
   g_zones.ProcessBar(r, k, atrK, g_seq);

   SSLSwing newHigh, newLow;
   SSLBreak evt;
   g_structure.ProcessBar(r, k, g_seq, newHigh, newLow, evt);
   if(newHigh.valid)
      g_liq.AddSwing(newHigh, 1);
   if(newLow.valid)
      g_liq.AddSwing(newLow, -1);
   if(evt.valid)
      g_zones.OnStructureBreak(r, k, evt, g_seq);

   if(live)
      OnNewClosedBar(r, atrK);
  }

//+------------------------------------------------------------------+
//| Rebuild entry-TF state from history (start-up or after a gap).    |
//+------------------------------------------------------------------+
bool RebuildEntryHistory()
  {
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int minBars = MathMax(g_structure.MinBars(), InpRangeBars + 2) + InpATRPeriod + 10;
   int got = CopyRates(g_symbol, InpEntryTF, 0, MathMax(InpHistoryBars, minBars), r);
   if(got < minBars)
      return(false);
   double atr[];
   ArraySetAsSeries(atr, true);
   int gotAtr = CopyBuffer(g_hATR, 0, 0, got, atr);
   if(gotAtr <= 1)
      return(false);

   g_sessions.Reset();
   g_structure.Reset();
   g_liq.Reset();
   g_zones.Reset();
   g_seq = 0;
   for(int k = got - 1; k >= 1; k--)
      ProcessEntryBar(r, atr, gotAtr, k, false);
   g_lastBarTime = r[0].time;
   g_levelsOk    = g_levels.Compute(r, g_lv, g_levelWhy);
   DrawLevels(r[0].time);
   g_zones.ExtendDrawings(r[0].time + PeriodSeconds(InpEntryTF));
   SL_PruneOldObjects(r[0].time - InpVisualHistoryBars * PeriodSeconds(InpEntryTF));
   SL_Log(StringFormat("History rebuilt: %d %s bars, trend %s", got, SL_TFText(InpEntryTF), SL_TrendText(g_structure.Trend())));
   return(true);
  }

bool RebuildHTFHistory()
  {
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int minBars = g_htf.MinBars() + 10;
   int got = CopyRates(g_symbol, InpBiasTF, 0, MathMax(InpHTFHistoryBars, minBars), r);
   if(got < minBars)
      return(false);
   g_htf.Reset();
   SSLSwing h, l;
   SSLBreak e;
   for(int k = got - 1; k >= 1; k--)
      g_htf.ProcessBar(r, k, 0, h, l, e);
   g_lastHTFBarTime = r[0].time;
   SL_Log(StringFormat("HTF history rebuilt: %d %s bars, bias %s", got, SL_TFText(InpBiasTF), SL_TrendText(g_htf.Trend())));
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
   int got = CopyRates(g_symbol, InpEntryTF, 0, SL_LIVE_BARS, r);
   if(got < MathMax(g_structure.MinBars(), InpRangeBars + 2) + 5)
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
      SL_Log("Bar gap larger than the live window - rebuilding history.");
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
   g_zones.ExtendDrawings(r[0].time + PeriodSeconds(InpEntryTF));
   SL_PruneOldObjects(r[0].time - InpVisualHistoryBars * PeriodSeconds(InpEntryTF));
  }

void ProcessNewHTFBars()
  {
   datetime forming = iTime(g_symbol, InpBiasTF, 0);
   if(forming == 0 || forming == g_lastHTFBarTime)
      return;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int got = CopyRates(g_symbol, InpBiasTF, 0, 200, r);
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
   SSLSwing h, l;
   SSLBreak e;
   for(int k = j; k >= 1; k--)
      g_htf.ProcessBar(r, k, 0, h, l, e);
   g_lastHTFBarTime = r[0].time;
  }

//+------------------------------------------------------------------+
//| Dashboard                                                         |
//+------------------------------------------------------------------+
void UpdateDashboard(const datetime now)
  {
   if(!InpShowDashboard)
      return;
   uint ms = GetTickCount();
   if(g_lastDashMs != 0 && ms - g_lastDashMs < 500)
      return;
   g_lastDashMs = ms;

   string       why  = "";
   ENUM_SL_SKIP cat  = SKIP_LIMITS;
   int          kind = 0;
   bool         ok   = TradingGate(now, why, cat, kind);
   string status;
   color  stClr;
   if(kind == 3)
     {
      status = "STOPPED - " + why;
      stClr  = clrTomato;
     }
   else
      if(kind == 2)
        {
         status = "PAUSED - " + why;
         stClr  = clrOrange;
        }
      else
         if(!ok)
           {
            status = "WAITING - " + why;
            stClr  = clrSilver;
           }
         else
            if(g_trade.LegCount() > 0)
              {
               status = StringFormat("ACTIVE - %d pending / %d open", g_trade.PendingLayers(), g_trade.OpenLayers());
               stClr  = clrLimeGreen;
              }
            else
              {
               status = "WAITING - " + (g_levelsOk ? "next bar / setup" : g_levelWhy);
               stClr  = clrSilver;
              }

   SSLFilterSet fs;
   g_filters.Active(fs);
   string   cur      = AccountInfoString(ACCOUNT_CURRENCY);
   double   dayPL    = g_risk.DayPL();
   double   dayPct   = SL_SafeDiv(dayPL, g_risk.DayStartEquity(), 0.0) * 100.0;
   datetime dayStart = SL_DayStart(now);
   int      zone     = g_sessions.ActiveZone(now, true);
   ENUM_SL_TREND bias = g_htf.Trend();
   string   lvlText  = g_levelsOk ? StringFormat("buy %s  sell %s",
                                                 g_lv.buyValid ? DoubleToString(g_lv.buyLevel, _Digits) : "-",
                                                 g_lv.sellValid ? DoubleToString(g_lv.sellLevel, _Digits) : "-")
                                  : g_levelWhy;

   g_dash.Begin();
   g_dash.Add(StringFormat("SMC StopLayer EA  %s %s  #%I64u", g_symbol, SL_TFText(InpEntryTF), InpMagic), clrGold);
   g_dash.Add("Status   : " + status, stClr);
   g_dash.Add("Preset   : " + (InpUseCustomFilters ? "CUSTOM" : EnumToString(InpSignalStrictness)) + " (" + SL_FilterSetText(fs) + ")");
   g_dash.Add("HTF bias : " + SL_TrendText(bias) + " (" + SL_TFText(InpBiasTF) + ")" + (fs.htfBias ? "" : " [filter off]"),
              bias == SLT_BULLISH ? clrLimeGreen : (bias == SLT_BEARISH ? clrTomato : clrNONE));
   g_dash.Add("Levels   : " + g_levels.ModeText() + "  " + lvlText);
   g_dash.Add("Session  : " + (InpUseSessionFilter ? (zone >= 0 ? g_sessions.ZoneName(zone) : "outside sessions") : "filter off (24/5)") +
              StringFormat("  GMT%+d", g_sessions.CurrentServerOffsetHours()));
   g_dash.Add(StringFormat("Pending  : %d layer(s)  %.2f lots", g_trade.PendingLayers(), g_trade.PendingLots()));
   g_dash.Add(StringFormat("Open     : %d layer(s)  %.2f lots", g_trade.OpenLayers(), g_trade.OpenLots()));
   for(int i = 0; i < g_trade.LegCount() && i < 4; i++)
      g_dash.Add("  " + g_trade.LegLine(i), clrDeepSkyBlue);
   g_dash.Add(StringFormat("Floating : %+.2f %s", g_trade.FloatingPL(), cur), g_trade.FloatingPL() >= 0.0 ? clrLimeGreen : clrTomato);
   g_dash.Add(StringFormat("Today P/L: %+.2f %s (%+.2f%%)", dayPL, cur, dayPct), dayPL >= 0.0 ? clrLimeGreen : clrTomato);
   g_dash.Add(StringFormat("Signals  : %d today (max %d)", g_trade.SignalsFilledSince(dayStart), InpMaxSignalsPerDay));
   g_dash.Add(StringFormat("Day loss : %.2f%% used of %.1f%%", g_risk.DailyLossPct(), InpMaxDailyLossPercent));
   g_dash.Add(StringFormat("Drawdown : %.2f%% of %.1f%%", g_risk.DrawdownPct(), InpMaxDrawdownPercent));
   g_dash.Add(StringFormat("Spread   : %d pts (max %d)", g_risk.SpreadPoints(), InpMaxSpreadPoints),
              g_risk.SpreadOk() ? clrNONE : clrOrange);
   g_dash.Add("Last arm : " + g_lastArm);
   g_dash.Add("Last skip: " + g_skips.LastReason(), clrSilver);
   g_dash.Add("Skips    : " + g_skips.CountersText(0), clrSilver);
   g_dash.Add("           " + g_skips.CountersText(1), clrSilver);
   g_dash.Add("           " + g_skips.CountersText(2), clrSilver);
   g_dash.Render();
   g_dash.DrawBias(SL_TFText(InpBiasTF) + " BIAS: " + SL_TrendText(bias),
                   bias == SLT_BULLISH ? clrLimeGreen : (bias == SLT_BEARISH ? clrTomato : clrSilver));
  }

//+------------------------------------------------------------------+
//| Startup summary in the Experts log.                               |
//+------------------------------------------------------------------+
void PrintStartupSummary()
  {
   datetime now   = SL_ServerNow();
   datetime ny    = g_sessions.ServerToNY(now);
   datetime nyDay = ny - (datetime)(ny % 86400);
   string   cur   = AccountInfoString(ACCOUNT_CURRENCY);
   SSLFilterSet fs;
   g_filters.Active(fs);

   double ladder = 0.0;
   string lots   = "";
   for(int i = 0; i < SL_LAYERS; i++)
     {
      if(g_layerOn[i])
         ladder += InputLot(i);
      lots += StringFormat("L%d %.2f%s ", i + 1, InputLot(i), g_layerOn[i] ? "" : "(off)");
     }
   double perPoint = g_risk.MoneyPerPriceUnit(ladder) * SymbolInfoDouble(g_symbol, SYMBOL_POINT);

   SL_Log("================ SMC_StopLayer_EA v1.00 ================");
   SL_Log(StringFormat("Symbol %s | entry %s | bias %s | magic %I64u | comment tag %s",
                       g_symbol, SL_TFText(InpEntryTF), SL_TFText(InpBiasTF), InpMagic, SMCSL_COMMENT_TAG));
   SL_Log(StringFormat("Account %I64d | %s | leverage 1:%I64d | balance %.2f %s | %s",
                       AccountInfoInteger(ACCOUNT_LOGIN), AccountInfoString(ACCOUNT_COMPANY),
                       AccountInfoInteger(ACCOUNT_LEVERAGE), AccountInfoDouble(ACCOUNT_BALANCE), cur,
                       g_netting ? "NETTING (layer 1 only, OCO forced)" : "hedging"));
   SL_Log(StringFormat("Server offset GMT%+d (%s, follows US DST: %s) | US DST now: %s",
                       g_sessions.CurrentServerOffsetHours(), g_sessions.UsingManualOffset() ? "manual" : "auto",
                       InpServerFollowsUSDST ? "yes" : "no", g_sessions.IsUSDST(g_sessions.ServerToUTC(now)) ? "yes" : "no"));
   if(InpUseSessionFilter)
     {
      for(int z = 0; z < SL_KZ_COUNT; z++)
        {
         string startIn = (z == SL_KZ_ASIA) ? InpAsiaStart : (z == SL_KZ_LONDON ? InpLondonStart : InpNYStart);
         string endIn   = (z == SL_KZ_ASIA) ? InpAsiaEnd : (z == SL_KZ_LONDON ? InpLondonEnd : InpNYEnd);
         int s = SL_ParseHHMM(startIn);
         int e = SL_ParseHHMM(endIn);
         if(e <= s)
            e += 1440;
         datetime ss = g_sessions.NYToServer(nyDay + s * 60);
         datetime se = g_sessions.NYToServer(nyDay + e * 60);
         SL_Log(StringFormat("Session %-8s %s | NY %s-%s | server %s-%s", g_sessions.ZoneName(z),
                             g_sessions.ZoneEnabled(z) ? "ON " : "off", startIn, endIn,
                             TimeToString(ss, TIME_MINUTES), TimeToString(se, TIME_MINUTES)));
        }
     }
   else
      SL_Log("Session filter OFF - new orders 24/5 (rollover / Friday / spread / news safety still apply)");
   SL_Log(StringFormat("Levels %s | buffer %s | spacing %s | sides %s | OCO %s | expiry %d bars",
                       g_levels.ModeText(),
                       InpEntryBufferMode == BUFM_ATR ? StringFormat("%.2f x ATR", InpEntryBuffer_ATR) : StringFormat("%d pts", InpEntryBufferPoints),
                       InpLayerSpacing == SPC_SAME_PRICE ? "SAME_PRICE" :
                       (InpLayerStepPoints > 0 ? StringFormat("STAGGERED %d pts", InpLayerStepPoints) : StringFormat("STAGGERED %.2f x ATR", InpLayerStep_ATR)),
                       EnumToString(InpSides), (InpUseOCO || g_netting) ? "on" : "off", InpPendingExpiryBars));
   SL_Log(StringFormat("Filters: %s (%s)", InpUseCustomFilters ? "CUSTOM" : EnumToString(InpSignalStrictness), SL_FilterSetText(fs)));
   SL_Log(StringFormat("SL %s | TP %s | BE %s at %.1fR (%s) | trail %s from %.1fR",
                       EnumToString(InpSLMode), InpTPMode == TPM_PER_LAYER ?
                       StringFormat("per layer %.1f/%.1f/%.1f/%.1f/%.1f R", InpTP_L1_R, InpTP_L2_R, InpTP_L3_R, InpTP_L4_R, InpTP_L5_R) :
                       StringFormat("all %dR", (int)InpAllSameR),
                       InpUseBreakeven ? "on" : "off", InpBE_TriggerR, EnumToString(InpBE_Reference),
                       EnumToString(InpTrailMode), InpTrailStartR));
   SL_Log(StringFormat("Lots %s | %s| total ladder %.2f lots = %.2f %s per point (%.2f %s per 1.0 price move)",
                       EnumToString(InpLotMode), lots, ladder, perPoint, cur, g_risk.MoneyPerPriceUnit(ladder), cur));
   SL_Log(StringFormat("Risk: target %.1f%% (RISK_SCALED) | cap %.1f%%/signal | margin <= %.0f%% free | daily %.1f%% | DD %.1f%% | spread <= %d pts",
                       InpRiskPercentPerSignal, InpMaxRiskPercentPerSignal, InpMaxMarginUsePercent,
                       InpMaxDailyLossPercent, InpMaxDrawdownPercent, InpMaxSpreadPoints));
   SL_Log(StringFormat("Limits: %d open positions | %d signals/day | filling %s | broker expiry %s | stops level %I64d pts | freeze %I64d pts",
                       InpMaxOpenPositions, InpMaxSignalsPerDay, g_om.FillingText(), g_om.BrokerExpiry() ? "yes" : "no (EA-managed)",
                       SymbolInfoInteger(g_symbol, SYMBOL_TRADE_STOPS_LEVEL), SymbolInfoInteger(g_symbol, SYMBOL_TRADE_FREEZE_LEVEL)));
   SL_Log(StringFormat("Volume min %.2f / step %.2f / max %.2f / limit %.2f | tick value %.5f / tick size %.5f",
                       SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN), SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_STEP),
                       SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MAX), SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_LIMIT),
                       SymbolInfoDouble(g_symbol, SYMBOL_TRADE_TICK_VALUE), SymbolInfoDouble(g_symbol, SYMBOL_TRADE_TICK_SIZE)));
   SL_Log("========================================================");
  }

//+------------------------------------------------------------------+
//| Expert initialization                                             |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_symbol = _Symbol;
   g_inited = false;
   if(!ValidateInputs())
      return(INIT_PARAMETERS_INCORRECT);

   bool tester = SL_IsTester();
   bool visual = MQLInfoInteger(MQL_VISUAL_MODE) != 0;
   g_SL_Draw    = InpDrawObjects && (!tester || visual || InpDrawInFastTester);
   g_SL_Verbose = InpVerbose;

   if(!SymbolInfoInteger(g_symbol, SYMBOL_SELECT) && !SymbolSelect(g_symbol, true))
      SL_Log("Could not select " + g_symbol + " in Market Watch");

   //--- account type: netting merges layers into one position
   g_netting = ((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
   for(int i = 0; i < SL_LAYERS; i++)
      g_layerOn[i] = InputLayerOn(i) && InputLot(i) > 0.0;
   if(g_netting)
     {
      for(int i = 0; i < SL_LAYERS; i++)
         g_layerOn[i] = false;
      g_layerOn[0] = true;
      SL_Log(StringFormat("WARNING: netting account - only Layer 1 (%.2f lots) is used, OCO is forced and one signal runs at a time. "
                          "Use a hedging account for the full ladder.", InpLot1));
      if(InpLot1 <= 0.0)
        {
         Print("Netting account: Lot1 must be > 0");
         return(INIT_PARAMETERS_INCORRECT);
        }
     }

   //--- sessions
   SSLSessionConfig sc;
   sc.enabled[SL_KZ_ASIA]    = InpAsiaEnabled;
   sc.enabled[SL_KZ_LONDON]  = InpLondonEnabled;
   sc.enabled[SL_KZ_NEWYORK] = InpNYEnabled;
   sc.startMin[SL_KZ_ASIA]    = ParseZoneTime("AsiaStart", InpAsiaStart);
   sc.endMin[SL_KZ_ASIA]      = ParseZoneTime("AsiaEnd", InpAsiaEnd);
   sc.startMin[SL_KZ_LONDON]  = ParseZoneTime("LondonStart", InpLondonStart);
   sc.endMin[SL_KZ_LONDON]    = ParseZoneTime("LondonEnd", InpLondonEnd);
   sc.startMin[SL_KZ_NEWYORK] = ParseZoneTime("NYStart", InpNYStart);
   sc.endMin[SL_KZ_NEWYORK]   = ParseZoneTime("NYEnd", InpNYEnd);
   for(int z = 0; z < SL_KZ_COUNT; z++)
     {
      if(sc.startMin[z] < 0 || sc.endMin[z] < 0)
         return(INIT_PARAMETERS_INCORRECT);
      sc.startMin[z] %= 1440;
      sc.endMin[z]   %= 1440;
     }
   sc.colors[SL_KZ_ASIA]    = InpAsiaColor;
   sc.colors[SL_KZ_LONDON]  = InpLondonColor;
   sc.colors[SL_KZ_NEWYORK] = InpNYColor;
   sc.drawShading        = InpDrawSessions && InpUseSessionFilter;
   sc.useManualOffset    = InpUseManualOffset;
   sc.manualOffsetHours  = InpServerGMTOffsetManual;
   sc.serverFollowsUSDST = InpServerFollowsUSDST;
   g_sessions.Init(sc, InpEntryTF);

   //--- structure, zones, liquidity
   g_structure.Init(InpSwingLength, InpBOS_ConfirmByClose, InpDrawStructure, "E");
   g_htf.Init(InpSwingLength, InpBOS_ConfirmByClose, false, "H");

   SSLZoneConfig zc;
   zc.minFVGATR  = InpFVGMinSizeATR;
   zc.maxStored  = 30;
   zc.obBodyOnly = InpOB_BodyOnly;
   zc.obLookback = InpOBLookbackBars;
   zc.draw       = InpDrawStructure;
   g_zones.Init(InpEntryTF, zc);
   g_liq.Init(40, InpDrawStructure);

   //--- filters (preset or custom)
   SSLFilterSet fs = SL_ResolveFilters(InpSignalStrictness, InpUseCustomFilters, InpUseHTFBias, InpRequireBOSorCHoCH,
                                       InpRequireFVG, InpRequireOrderBlock, InpRequireLiquiditySweep);
   g_filters.Init(fs, InpBOSLookbackBars, InpFVGLookbackBars, InpOBLookbackBars, InpSweepLookbackBars,
                  GetPointer(g_structure), GetPointer(g_htf), GetPointer(g_zones), GetPointer(g_liq));

   //--- levels
   SSLLevelConfig lc;
   lc.mode          = InpLevelMode;
   lc.rangeBars     = InpRangeBars;
   lc.sessionSource = InpSessionSource;
   g_levels.Init(g_symbol, lc, GetPointer(g_structure), GetPointer(g_sessions));

   //--- risk
   SSLRiskConfig rc;
   rc.magic               = InpMagic;
   rc.lotMode             = InpLotMode;
   for(int i = 0; i < SL_LAYERS; i++)
      rc.lots[i] = g_layerOn[i] ? InputLot(i) : 0.0;
   rc.riskPercent         = InpRiskPercentPerSignal;
   rc.maxRiskPercent      = InpMaxRiskPercentPerSignal;
   rc.maxMarginUsePercent = InpMaxMarginUsePercent;
   rc.maxDailyLossPercent = InpMaxDailyLossPercent;
   rc.maxDrawdownPercent  = InpMaxDrawdownPercent;
   rc.resetDrawdownLock   = InpResetDrawdownLock;
   rc.maxSpreadPoints     = InpMaxSpreadPoints;
   rc.useNewsFilter       = InpUseNewsFilter;
   rc.newsBlockMinutes    = InpNewsBlockMinutes;
   if(!g_risk.Init(g_symbol, rc))
     {
      Print("Risk manager init failed for ", g_symbol);
      return(INIT_FAILED);
     }

   //--- orders
   SSLOrderConfig oc;
   oc.magic           = InpMagic;
   oc.deviationPoints = InpDeviationPoints;
   oc.maxRetries      = InpMaxRetries;
   oc.retryDelayMs    = InpRetryDelayMs;
   if(!g_om.Init(g_symbol, oc, GetPointer(g_risk)))
     {
      Print("Order manager init failed for ", g_symbol);
      return(INIT_FAILED);
     }

   //--- planner
   SSLPlannerConfig pc;
   pc.entryBufferMode    = InpEntryBufferMode;
   pc.entryBufferPoints  = InpEntryBufferPoints;
   pc.entryBufferATR     = InpEntryBuffer_ATR;
   pc.addSpreadToBuyStop = InpAddSpreadToBuyStop;
   pc.minDistanceATR     = InpMinDistanceATR;
   pc.minRangeATR        = InpMinRangeATR;
   pc.maxRangeATR        = InpMaxRangeATR;
   pc.spacing            = InpLayerSpacing;
   pc.layerStepATR       = InpLayerStep_ATR;
   pc.layerStepPoints    = InpLayerStepPoints;
   pc.slMode             = InpSLMode;
   pc.slATRMult          = InpSL_ATR_Multiplier;
   pc.slFixedPoints      = InpSL_FixedPoints;
   pc.slBufferATR        = InpSL_OppositeBuffer_ATR;
   pc.tpMode             = InpTPMode;
   pc.sameR              = InpAllSameR;
   pc.layerTPR[0]        = InpTP_L1_R;
   pc.layerTPR[1]        = InpTP_L2_R;
   pc.layerTPR[2]        = InpTP_L3_R;
   pc.layerTPR[3]        = InpTP_L4_R;
   pc.layerTPR[4]        = InpTP_L5_R;
   for(int i = 0; i < SL_LAYERS; i++)
      pc.layerOn[i] = g_layerOn[i];
   g_planner.Init(g_symbol, pc, GetPointer(g_om));

   //--- trade manager
   SSLTradeConfig tc;
   tc.magic                  = InpMagic;
   tc.tf                     = InpEntryTF;
   tc.useOCO                 = InpUseOCO || g_netting;
   tc.maxOpenPositions       = InpMaxOpenPositions;
   tc.pendingExpiryBars      = InpPendingExpiryBars;
   tc.useBE                  = InpUseBreakeven;
   tc.beTriggerR             = InpBE_TriggerR;
   tc.beOffsetPoints         = InpBE_OffsetPoints;
   tc.beRef                  = InpBE_Reference;
   tc.trailMode              = InpTrailMode;
   tc.trailStartR            = InpTrailStartR;
   tc.trailFixedPoints       = InpTrailFixedPoints;
   tc.trailATRMult           = InpTrailATRMultiplier;
   tc.trailSwingBufferPoints = InpTrailSwingBufferPoints;
   tc.trailStepPoints        = InpTrailStepPoints;
   tc.trailOncePerBar        = InpTrailOncePerBar;
   tc.drawPlan               = true;
   tc.clrBuy                 = InpBuyColor;
   tc.clrSell                = InpSellColor;
   tc.clrSL                  = InpSLColor;
   tc.clrTP                  = InpTPColor;
   if(!g_trade.Init(g_symbol, tc, GetPointer(g_om), GetPointer(g_risk), GetPointer(g_planner)))
     {
      Print("Trade manager init failed for ", g_symbol);
      return(INIT_FAILED);
     }

   g_dash.Init(InpShowDashboard && (!tester || visual), 10, 20, InpDashFontSize, InpDashBackground, InpDashText);
   g_skips.Reset();

   g_hATR = iATR(g_symbol, InpEntryTF, InpATRPeriod);
   if(g_hATR == INVALID_HANDLE)
     {
      Print("Failed to create the ATR handle, error ", GetLastError());
      return(INIT_FAILED);
     }

   LoadNewsTimes();
   g_trade.Recover();

   //--- history may still be downloading: OnTick retries until it succeeds
   g_ready    = RebuildEntryHistory();
   g_htfReady = RebuildHTFHistory();
   g_prevZone = -2;
   g_inited   = true;
   PrintStartupSummary();
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Expert deinitialization: release the indicator, remove objects.   |
//| Pending orders are left in place on purpose: a restart (chart /   |
//| timeframe change, terminal restart) recovers them by comment.     |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_hATR != INVALID_HANDLE)
     {
      IndicatorRelease(g_hATR);
      g_hATR = INVALID_HANDLE;
     }
   g_dash.Destroy();
   ObjectsDeleteAll(0, SMCSL_PREFIX);
   ChartRedraw(0);
   g_inited = false;
   SL_Log("Stopped, reason code " + IntegerToString(reason));
  }

//+------------------------------------------------------------------+
//| Every tick: protection, trade management, then signals once per   |
//| new bar.                                                          |
//+------------------------------------------------------------------+
void OnTick()
  {
   if(!g_inited)
      return;
   datetime now = SL_ServerNow();

   if(!g_ready || !g_htfReady)
     {
      if(!g_ready)
         g_ready = RebuildEntryHistory();
      if(!g_htfReady)
         g_htfReady = RebuildHTFHistory();
      if((!g_ready || !g_htfReady) && (long)now - (long)g_lastWaitLog >= 60)
        {
         SL_Log("Waiting for price / ATR history to load...");
         g_lastWaitLog = now;
        }
     }

   g_risk.Update(now);
   bool marketOpen = g_risk.IsMarketOpen(now);

   //--- max drawdown: stop for good (until ResetDrawdownLock)
   if(g_risk.TakeJustStopped())
     {
      string msg = StringFormat("SMC_StopLayer_EA %s: max drawdown %.1f%% reached - EA STOPPED", g_symbol, g_risk.DrawdownPct());
      SL_Log(msg);
      if(!SL_IsTester())
        {
         Alert(msg);
         if(InpSendPushNotifications && !SendNotification(msg))
            SL_Log("Push notification failed, error " + IntegerToString(GetLastError()));
        }
      if(marketOpen)
        {
         g_trade.DeleteAllPendings("max drawdown");
         if(InpCloseAllOnMaxDrawdown)
            g_trade.CloseAllPositions("max drawdown");
        }
     }

   //--- safety windows that remove pending orders
   if(marketOpen && g_trade.PendingLayers() > 0)
     {
      datetime newsTime = 0;
      if(g_risk.Stopped() || g_risk.DailyLimitHit())
         g_trade.DeleteAllPendings(g_risk.Stopped() ? "EA stopped" : "daily loss limit");
      else
         if(InpUseFridayCutoff && g_sessions.FridayCutoff(now, InpFridayCutoffHour))
            g_trade.DeleteAllPendings("Friday cut-off");
         else
            if(InpUseRolloverFilter && InpDeletePendingsInRollover &&
               g_sessions.InRolloverWindow(now, InpDayStartBlockMinutes, InpDayEndBlockMinutes))
               g_trade.DeleteAllPendings("daily rollover window");
            else
               if(InpNewsDeletePendings && g_risk.NewsBlocked(now, newsTime))
                  g_trade.DeleteAllPendings("news window");
     }
   if(marketOpen && InpUseFridayCutoff && InpClosePositionsAtFridayCutoff && g_trade.OpenLayers() > 0 &&
      g_sessions.FridayCutoff(now, InpFridayCutoffHour))
      g_trade.CloseAllPositions("Friday cut-off");

   //--- session end (filter ON only)
   int zone = g_sessions.ActiveZone(now, true);
   if(InpUseSessionFilter && InpClosePendingsAtSessionEnd && g_prevZone >= 0 && zone != g_prevZone && marketOpen)
      g_trade.DeleteAllPendings("session ended");
   g_prevZone = zone;

   //--- daily signal limit reached by a fill: remove other unfilled legs
   if(InpMaxSignalsPerDay > 0 && marketOpen &&
      g_trade.SignalsFilledSince(SL_DayStart(now)) >= InpMaxSignalsPerDay &&
      (g_trade.HasUnfilledLeg(1) || g_trade.HasUnfilledLeg(-1)))
      g_trade.CancelUnfilled(0, "MaxSignalsPerDay reached");

   //--- trade management every tick
   g_trade.Manage(g_lastATR, iTime(g_symbol, InpEntryTF, 0));

   //--- signals once per new bar
   if(g_htfReady)
      ProcessNewHTFBars();
   if(g_ready && g_htfReady)
      ProcessNewEntryBars();

   UpdateDashboard(now);
  }

//+------------------------------------------------------------------+
//| Instant fill / exit detection.                                    |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(!g_inited)
      return;
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD && trans.deal > 0)
      g_trade.OnDeal(trans.deal);
  }

//+------------------------------------------------------------------+
//| Strategy Tester custom criterion: profit factor x recovery factor.|
//| Fewer than MinTradesForScore trades or an equity drawdown above   |
//| MaxDDForScore % reduce the score, so tiny or reckless runs cannot |
//| win an optimisation.                                              |
//+------------------------------------------------------------------+
double OnTester()
  {
   double trades = TesterStatistics(STAT_TRADES);
   if(trades <= 0.0)
      return(0.0);
   double pf = TesterStatistics(STAT_PROFIT_FACTOR);
   double rf = TesterStatistics(STAT_RECOVERY_FACTOR);
   double dd = TesterStatistics(STAT_EQUITY_DDREL_PERCENT);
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
   if(InpMaxDDForScore > 0.0 && dd > InpMaxDDForScore)
     {
      if(score > 0.0)
         score *= InpMaxDDForScore / dd;
      else
         score -= (dd - InpMaxDDForScore);
     }
   return(score);
  }
//+------------------------------------------------------------------+
