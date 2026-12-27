//+------------------------------------------------------------------+
//|                                      SMC_AdaptiveBreakout_EA.mq5 |
//|  Unattended edition. Live giveback exit, and no daily signal cap,  |
//|  so a finished trade can be followed by the next setup at any hour.|
//|  Install to: MQL5/Experts/SMC_AdaptiveBreakout_EA_v130/            |
//+------------------------------------------------------------------+
#property copyright "drin-tech-tools"
#property version   "1.30"
#property description "Unattended breakout. Banks a live reversal, then keeps looking for the next setup."

#include "AB_Sessions.mqh"
#include "AB_Structure.mqh"
#include "AB_Levels.mqh"
#include "AB_Momentum.mqh"
#include "AB_TradeManager.mqh"
#include "AB_RSILadder.mqh"
#include "AB_Dashboard.mqh"
#include "AB_Tests.mqh"

//--- 1. General
input ulong              InpMagic              = 20261213;       // Magic number (1.20 uses 20261211; do not share a symbol)
input ENUM_TIMEFRAMES    InpEntryTF            = PERIOD_M5;      // Entry timeframe
input ENUM_TIMEFRAMES    InpBiasTF             = PERIOD_M15;     // FAST bias timeframe
input ENUM_TIMEFRAMES    InpHTF                = PERIOD_H1;      // Slow / override structure timeframe
input int                InpATRPeriod          = 14;             // ATR period
input int                InpRSIPeriod          = 9;              // RSI period
input int                InpEmaFast            = 21;             // Fast EMA period (bias TF)
input int                InpEmaSlow            = 50;             // Slow EMA period (bias TF)
input int                InpHistoryBars        = 800;            // Bars replayed at start
input int                InpTimerSeconds       = 1;              // OnTimer backup (seconds, 0 = off)
input bool               InpEvaluateIntrabar   = true;           // Arm on a live cross, not only on bar close
input bool               InpVerbose            = true;           // Extra Experts-tab logging
input bool               InpSelfTest           = true;           // Run the ladder / trailing self-test at start
input int                InpPerfLogMinutes     = 5;              // Log tick time every N minutes (0 = off)

//--- 2. Sessions (off = trade 24/5)
input bool               InpUseSessionFilter   = false;          // Only arm inside the sessions below
input bool               InpAsiaEnabled        = true;           // Asia allowed
input string             InpAsiaStart          = "20:00";        // Asia start (New York, HH:MM)
input string             InpAsiaEnd            = "00:00";        // Asia end (New York)
input bool               InpLondonEnabled      = true;           // London allowed
input string             InpLondonStart        = "02:00";        // London start (New York)
input string             InpLondonEnd          = "05:00";        // London end (New York)
input bool               InpNYEnabled          = true;           // New York allowed
input string             InpNYStart            = "07:00";        // New York start
input string             InpNYEnd              = "10:00";        // New York end
input bool               InpClosePendingsAtSessionEnd = true;    // Delete pendings when a session ends
input bool               InpUseManualOffset    = false;          // Force the manual GMT offset live
input int                InpServerGMTOffsetManual = 2;           // Server GMT offset in winter (Pepperstone = 2)
input bool               InpServerFollowsUSDST = true;           // Server +1h during US DST (Pepperstone = true)

//--- 3. Safety windows
input bool               InpUseRolloverFilter  = true;           // Block the daily rollover
input int                InpDayStartBlockMinutes = 20;           // Minutes after server midnight
input int                InpDayEndBlockMinutes = 20;             // Minutes before server midnight
input bool               InpDeletePendingsInRollover = true;     // Delete pendings during rollover
input bool               InpUseFridayCutoff    = true;           // Weekend protection
input int                InpFridayCutoffHour   = 21;             // Friday server hour
input bool               InpClosePositionsAtFridayCutoff = false;// Also close positions on Friday

//--- 4. Levels
input ENUM_AB_LEVEL_MODE InpLevelMode          = LVL_MICRO_RANGE;// Level mode
input int                InpRangeBars          = 6;              // MICRO_RANGE closed bars
input int                InpSwingLength        = 2;              // FAST_SWING fractal length
input int                InpDonchianBars       = 10;             // DONCHIAN length
input ENUM_AB_SESSION_SOURCE InpSessionSource  = SSRC_ASIA;      // SESSION_RANGE source
input double             InpEntryBufferATR     = 0.10;           // Entry buffer beyond the level (x ATR)
input bool               InpAddSpreadToBuyStop = true;           // Add the spread to buy stops
input double             InpMaxDistanceATR     = 1.5;            // Re-arm a side further than this (x ATR)
input double             InpMinRangeATR        = 0.30;           // Skip ranges narrower than this (0 = off)
input double             InpMaxRangeATR        = 3.0;            // Skip ranges wider than this (0 = off, not PREV_DAY)

//--- 5. Bias and filters
input ENUM_AB_PRESET     InpPreset             = PRE_BALANCED;   // Filter preset
input bool               InpUseCustomFilters   = false;          // Use the toggles below instead of the preset
input ENUM_AB_BIAS_MODE  InpBiasMode           = BIAS_FAST;      // [custom] Bias mode
input ENUM_AB_BIAS_ACTION InpBiasAction        = BA_BLOCK;       // [custom] What to do with the counter-bias side
input int                InpOverrideBars       = 12;             // M5 BOS/CHoCH override window (bars)
input bool               InpUseMomentum        = true;           // [custom] Momentum tightens the trailing entry
input double             InpMinBodyATR         = 0.50;           // Breakout candle body (x ATR)
input double             InpVelocityATR        = 0.40;           // Tick burst size (x ATR)
input int                InpVelocitySeconds    = 60;             // Tick burst window (seconds)
input bool               InpUseRSIGuard        = true;           // [custom] Block exhausted RSI unless momentum is on
input double             InpRSIBuyMax          = 80.0;           // No new buy stops above this RSI
input double             InpRSISellMin         = 20.0;           // No new sell stops below this RSI
input bool               InpRequireFVG         = false;          // [custom] Fresh FVG required
input bool               InpRequireOB          = false;          // [custom] Order block required
input bool               InpRequireSweep       = false;          // [custom] Liquidity sweep required
input bool               InpRequireBOS         = false;          // [custom] BOS/CHoCH required
input int                InpFilterLookback     = 30;             // SMC filter lookback (bars)
input double             InpFVGMinATR          = 0.30;           // Minimum FVG size (x ATR)
input int                InpCounterLayers      = 3;              // Layers kept on a reduced counter-bias side
input double             InpCounterSizeFactor  = 0.50;           // Size multiplier for a reduced side

//--- 6. Orders / trailing entry
input ENUM_AB_SIDES      InpSides              = SIDE_BOTH;      // Sides to arm
input bool               InpUseOCO             = true;           // First fill cancels the other side
input bool               InpUseTrailingEntry   = true;           // Keep pendings close to price
input double             InpTrailEntryDistanceATR = 0.60;        // Normal distance from price (x ATR)
input double             InpTightDistanceATR   = 0.30;           // Distance when momentum confirms (x ATR)
input int                InpMaxRearmsPerSignal = 6;              // Re-arms per side before it is left to expire
input double             InpModifyMinStepATR   = 0.10;           // Minimum price change before a modify (x ATR)
input int                InpModifyCooldownSec  = 3;              // Minimum seconds between modifies
input double             InpLayerStepATR       = 0.20;           // Distance between layers (x ATR)
input bool               InpUseLayer1          = true;           // Layer 1
input double             InpLot1               = 0.10;           // Layer 1 lots (or weight 1)
input bool               InpUseLayer2          = true;           // Layer 2
input double             InpLot2               = 0.20;           // Layer 2 lots (or weight 2)
input bool               InpUseLayer3          = true;           // Layer 3
input double             InpLot3               = 0.30;           // Layer 3 lots (or weight 3)
input bool               InpUseLayer4          = false;          // Layer 4
input double             InpLot4               = 0.40;           // Layer 4 lots (or weight 4)
input bool               InpUseLayer5          = false;          // Layer 5
input double             InpLot5               = 0.90;           // Layer 5 lots (or weight 9)
input int                InpMaxOpenPositions   = 5;              // Max layers of one signal
input int                InpMaxSignalsPerDay   = 0;              // Filled signals per server day (0 = keep trading)
input int                InpPendingExpiryBars  = 4;              // Drop an unfilled side after N entry bars

//--- 7. Stop loss / take profit
input ENUM_AB_SL_MODE    InpSLMode             = SLM_ATR;        // Shared stop
input double             InpSL_ATR_Multiplier  = 1.2;            // ATR multiple from Layer 1
input int                InpSL_FixedPoints     = 500;            // FIXED_POINTS distance
input double             InpSL_OppositeBufferATR = 0.10;         // OPPOSITE_LEVEL buffer (x ATR)
input ENUM_AB_TP_MODE    InpTPMode             = TPM_PER_LAYER;  // Take-profit mode
input double             InpTP_L1_R            = 1.0;            // Layer 1 target (R)
input double             InpTP_L2_R            = 1.0;            // Layer 2 target (R)
input double             InpTP_L3_R            = 2.0;            // Layer 3 target (R)
input double             InpTP_L4_R            = 2.0;            // Layer 4 target (R)
input double             InpTP_L5_R            = 3.0;            // Layer 5 target (R)
input ENUM_AB_SAME_R     InpAllSameR           = SAMER_2R;       // ALL_SAME_R target

//--- 8. Break-even, trailing stop, time stop
input bool               InpUseBreakeven       = true;           // Move SL to Layer 1 + offset at 1R
input double             InpBE_TriggerR        = 1.0;            // Break-even trigger (R)
input int                InpBE_OffsetPoints    = 10;             // Points beyond Layer 1
input ENUM_AB_TRAIL      InpTrailMode          = TRM_ATR;        // Trailing stop
input double             InpTrailStartR        = 1.0;            // Start trailing after this R
input double             InpTrailATRMultiplier = 1.0;           // ATR / chandelier distance
input int                InpTrailSwingBufferPoints = 30;         // SWING buffer (points)
input int                InpChandelierBars     = 22;             // CHANDELIER lookback
input int                InpTrailStepPoints    = 20;             // Minimum SL improvement (points)
input bool               InpTrailOncePerBar    = true;           // At most one trail move per bar
input bool               InpUseTimeStop        = true;           // Close a stale trade
input int                InpMaxTradeBars       = 36;             // Bars before the time stop
input double             InpTimeStopMinR       = 0.5;            // Close when still under this R
input bool               InpUseReversalTP      = true;           // Bank a reversal from the best price
input double             InpReversalTPMinPips  = 17.0;           // Arm the exit after this many pips
input double             InpReversalGivebackATR = 0.50;          // Giveback distance (x ATR)
input double             InpReversalGivebackMinPips = 10.0;      // Smallest giveback (pips)
input double             InpReversalGivebackMaxPips = 25.0;      // Largest giveback (pips)
input int                InpReversalStallBars  = 2;              // Quiet candles after the best price

//--- 9. Risk
input ENUM_AB_LOT_MODE   InpLotMode            = LOTM_FIXED_LADDER; // Lot mode
input double             InpRiskPercentPerSignal = 2.0;          // RISK_SCALED combined risk (% equity)
input double             InpMaxRiskPercentPerSignal = 1.0;       // Hard cap (% equity)
input double             InpMaxMarginUsePercent = 80.0;          // Free margin share per signal (%)
input double             InpMaxDailyLossPercent = 2.0;           // Stop for the day (0 = off)
input double             InpMaxDrawdownPercent = 6.0;            // Stop the EA from the equity peak (0 = off)
input bool               InpCloseAllOnMaxDrawdown = true;        // Close positions on the drawdown stop
input bool               InpClosePositionsOnDailyLoss = true;    // Also close open trades when the daily loss is hit
input bool               InpResetDrawdownLock  = false;          // Clear a saved drawdown stop
input bool               InpSendPushNotifications = false;       // Push notification on the drawdown stop
input int                InpMaxSpreadPoints    = 50;             // Max spread (points, 0 = off)

//--- 10. News
input bool               InpUseNewsFilter      = false;          // Manual news blackout
input string             InpNewsTimes          = "";             // "yyyy.mm.dd hh:mi; ..."
input ENUM_AB_NEWS_TZ    InpNewsTimeZone       = NTZ_NEWYORK;    // Time zone of the list
input int                InpNewsBlockMinutes   = 30;             // Minutes before and after
input bool               InpNewsDeletePendings = true;           // Delete pendings in a news window

//--- 11. Execution
input int                InpDeviationPoints    = 30;             // Slippage for closes (points)
input int                InpMaxRetries         = 3;              // Retries on requote / off quotes
input int                InpRetryDelayMs       = 300;            // Delay between retries (ms)

//--- 12. Visuals
input bool               InpDrawObjects        = true;           // Chart levels (off in the non-visual tester)
input bool               InpDrawStructure      = true;           // Swings, BOS/CHoCH
input bool               InpShowDashboard      = true;           // Top-right panel
input int                InpDashFontSize       = 8;              // Dashboard font size
input int                InpDashTransparency   = 0;              // Panel darkening 0..100 (labels have no alpha)
input color              InpBuyColor           = clrDodgerBlue;  // Buy colour
input color              InpSellColor          = clrOrangeRed;   // Sell colour
input color              InpSLColor            = clrRed;         // Stop colour
input color              InpTPColor            = clrLimeGreen;   // Target colour
input color              InpDashBackground     = C'18,18,24';    // Panel background
input color              InpDashText           = clrWhite;       // Panel text

//--- 13. Tester score
input int                InpMinTradesForScore  = 80;             // OnTester penalises fewer trades
input double             InpMaxDDForScore      = 25.0;           // OnTester penalises a larger equity DD (%)

//--- 14. RSI scale-in ladder (the only averaging-down module)
input bool               InpUseBreakout        = true;           // Breakout module
input bool               InpUseRSILadder       = false;          // RSI scale-in ladder
input ulong              InpRSIMagic           = 20261214;       // RSI magic (breakout is InpMagic)
input ENUM_TIMEFRAMES    InpRSITimeframe       = PERIOD_CURRENT; // RSI timeframe
input int                InpLadderRSIPeriod    = 9;              // RSI ladder period
input ENUM_APPLIED_PRICE InpRSIPrice           = PRICE_CLOSE;    // RSI price
input bool               InpAttachRSIToChart   = true;           // Draw the same RSI in a subwindow
input ENUM_AB_RSI_TRIGGER InpRSITriggerMode    = RSI_TRIG_BAR_CLOSE; // RSI trigger
input int                InpRSIIntrabarConfirmSec = 10;          // Seconds the live RSI must hold
input bool               InpRSIBuy1On          = true;           // Buy level 1
input double             InpRSIBuyLevel1       = 35.0;           // Buy level 1 RSI
input double             InpRSIBuyLot1         = 0.01;           // Buy level 1 lots
input bool               InpRSIBuy2On          = true;           // Buy level 2
input double             InpRSIBuyLevel2       = 30.0;           // Buy level 2 RSI
input double             InpRSIBuyLot2         = 0.03;           // Buy level 2 lots
input bool               InpRSIBuy3On          = true;           // Buy level 3
input double             InpRSIBuyLevel3       = 25.0;           // Buy level 3 RSI
input double             InpRSIBuyLot3         = 0.09;           // Buy level 3 lots
input bool               InpRSIBuy4On          = true;           // Buy level 4
input double             InpRSIBuyLevel4       = 20.0;           // Buy level 4 RSI
input double             InpRSIBuyLot4         = 0.27;           // Buy level 4 lots
input bool               InpRSIBuy5On          = true;           // Buy level 5
input double             InpRSIBuyLevel5       = 10.0;           // Buy level 5 RSI
input double             InpRSIBuyLot5         = 0.81;           // Buy level 5 lots
input bool               InpRSISell1On         = true;           // Sell level 1
input double             InpRSISellLevel1      = 60.0;           // Sell level 1 RSI
input double             InpRSISellLot1        = 0.01;           // Sell level 1 lots
input bool               InpRSISell2On         = true;           // Sell level 2
input double             InpRSISellLevel2      = 65.0;           // Sell level 2 RSI
input double             InpRSISellLot2        = 0.03;           // Sell level 2 lots
input bool               InpRSISell3On         = true;           // Sell level 3
input double             InpRSISellLevel3      = 70.0;           // Sell level 3 RSI
input double             InpRSISellLot3        = 0.09;           // Sell level 3 lots
input bool               InpRSISell4On         = true;           // Sell level 4
input double             InpRSISellLevel4      = 75.0;           // Sell level 4 RSI
input double             InpRSISellLot4        = 0.27;           // Sell level 4 lots
input bool               InpRSISell5On         = true;           // Sell level 5
input double             InpRSISellLevel5      = 90.0;           // Sell level 5 RSI
input double             InpRSISellLot5        = 0.81;           // Sell level 5 lots
input double             InpRSIBuyReset        = 50.0;           // Buy cycle resets above this RSI
input double             InpRSISellReset       = 50.0;           // Sell cycle resets below this RSI
input ENUM_AB_RSI_LOT    InpRSILotMode         = RSI_LOT_FIXED;  // RSI lot mode
input double             InpRSIRiskPercent     = 3.0;            // RISK_SCALED full-ladder risk (% equity)
input double             InpRSIMaxRiskPercent  = 5.0;            // Hard cap for one RSI side (% equity)
input bool               InpRSITrendGuard      = false;          // Block a ladder against a strong M15 bias
input ENUM_AB_CONFLICT   InpConflictPolicy     = AB_CONFLICT_HEDGE; // Breakout vs RSI
input int                InpRSISLBars          = 20;             // Bars for the basket stop extreme
input double             InpRSISLATR           = 1.0;            // ATR beyond that extreme
input ENUM_AB_RSI_TP     InpRSITPMode          = RSI_TP_PER_LAYER; // RSI take-profit mode
input double             InpRSITP1             = 1.0;            // RSI layer 1 target (R)
input double             InpRSITP2             = 1.0;            // RSI layer 2 target (R)
input double             InpRSITP3             = 2.0;            // RSI layer 3 target (R)
input double             InpRSITP4             = 2.0;            // RSI layer 4 target (R)
input double             InpRSITP5             = 3.0;            // RSI layer 5 target (R)
input bool               InpRSIUseExit         = true;           // Close a profitable basket on RSI
input double             InpRSIExitBuy         = 60.0;           // Close buy basket at or above this RSI
input double             InpRSIExitSell        = 40.0;           // Close sell basket at or below this RSI

//+------------------------------------------------------------------+
string               g_symbol;
bool                 g_busy = false;
bool                 g_netting = false;
int                  g_hATR = INVALID_HANDLE;
int                  g_hRSI = INVALID_HANDLE;
int                  g_hEmaF = INVALID_HANDLE;
int                  g_hEmaS = INVALID_HANDLE;
double               g_atr = 0.0;
double               g_rsi = 50.0;
double               g_emaFast = 0.0;
double               g_emaSlow = 0.0;
double               g_emaSlope = 0.0;
datetime             g_entryBar = 0;
datetime             g_biasBar = 0;
datetime             g_htfBar = 0;
bool                 g_entryReady = false;
bool                 g_biasReady = false;
bool                 g_htfReady = false;
long                 g_seq = 0;
ulong                g_lastUs = 0;
ulong                g_maxUs = 0;
datetime             g_lastPerfLog = 0;
datetime             g_lastArmBuy = 0;
datetime             g_lastArmSell = 0;
int                  g_prevZone = -2;
string               g_levelWhy = "starting";
string               g_statusWhy = "";
ulong                g_deferred[];

CABSessions          g_sessions;
CABStructure         g_m5;
CABStructure         g_m15;
CABStructure         g_h1;
CABLevels            g_levels;
CABMomentum          g_mom;
CABRiskManager       g_risk;
CABOrderManager      g_om;
CABOrderManager      g_omRsi;
CABTradeManager      g_trade;
CABRSILadder         g_ladder;
CABDashboard         g_dash;
bool                 g_mouseMoveWas = false;
bool                 g_mouseHooked = false;
CABSkipStats         g_skips;
SABLevelSet          g_lv;
SABFilterSet         g_filters;
bool                 g_override = false;
ENUM_AB_TREND        g_effective = ABT_UNDEFINED;

//+------------------------------------------------------------------+
bool LayerOn(const int i)
  {
   if(i == 0) return(InpUseLayer1);
   if(i == 1) return(InpUseLayer2);
   if(i == 2) return(InpUseLayer3);
   if(i == 3) return(InpUseLayer4);
   return(InpUseLayer5);
  }

double LayerLot(const int i)
  {
   if(i == 0) return(InpLot1);
   if(i == 1) return(InpLot2);
   if(i == 2) return(InpLot3);
   if(i == 3) return(InpLot4);
   return(InpLot5);
  }

double LayerTPR(const int i)
  {
   if(i == 0) return(InpTP_L1_R);
   if(i == 1) return(InpTP_L2_R);
   if(i == 2) return(InpTP_L3_R);
   if(i == 3) return(InpTP_L4_R);
   return(InpTP_L5_R);
  }

void FillRSIConfig(SABRSIConfig &c)
  {
   c.enabled = InpUseRSILadder;
   c.magic = InpRSIMagic;
   c.tf = InpRSITimeframe;
   c.period = InpLadderRSIPeriod;
   c.applied = InpRSIPrice;
   c.trigger = InpRSITriggerMode;
   c.confirmSec = InpRSIIntrabarConfirmSec;
   c.attach = InpAttachRSIToChart;
   c.buyLevel[0] = InpRSIBuyLevel1; c.buyLevel[1] = InpRSIBuyLevel2; c.buyLevel[2] = InpRSIBuyLevel3;
   c.buyLevel[3] = InpRSIBuyLevel4; c.buyLevel[4] = InpRSIBuyLevel5;
   c.sellLevel[0] = InpRSISellLevel1; c.sellLevel[1] = InpRSISellLevel2; c.sellLevel[2] = InpRSISellLevel3;
   c.sellLevel[3] = InpRSISellLevel4; c.sellLevel[4] = InpRSISellLevel5;
   c.buyLot[0] = InpRSIBuyLot1; c.buyLot[1] = InpRSIBuyLot2; c.buyLot[2] = InpRSIBuyLot3;
   c.buyLot[3] = InpRSIBuyLot4; c.buyLot[4] = InpRSIBuyLot5;
   c.sellLot[0] = InpRSISellLot1; c.sellLot[1] = InpRSISellLot2; c.sellLot[2] = InpRSISellLot3;
   c.sellLot[3] = InpRSISellLot4; c.sellLot[4] = InpRSISellLot5;
   c.buyOn[0] = InpRSIBuy1On; c.buyOn[1] = InpRSIBuy2On; c.buyOn[2] = InpRSIBuy3On;
   c.buyOn[3] = InpRSIBuy4On; c.buyOn[4] = InpRSIBuy5On;
   c.sellOn[0] = InpRSISell1On; c.sellOn[1] = InpRSISell2On; c.sellOn[2] = InpRSISell3On;
   c.sellOn[3] = InpRSISell4On; c.sellOn[4] = InpRSISell5On;
   c.buyReset = InpRSIBuyReset;
   c.sellReset = InpRSISellReset;
   c.lotMode = InpRSILotMode;
   c.riskPercent = InpRSIRiskPercent;
   c.maxRiskPercent = InpRSIMaxRiskPercent;
   c.trendGuard = InpRSITrendGuard;
   c.conflict = InpConflictPolicy;
   c.slBars = InpRSISLBars;
   c.slAtr = InpRSISLATR;
   c.minSlAtr = 1.0;
   c.tpMode = InpRSITPMode;
   c.tpR[0] = InpRSITP1; c.tpR[1] = InpRSITP2; c.tpR[2] = InpRSITP3; c.tpR[3] = InpRSITP4; c.tpR[4] = InpRSITP5;
   c.useBE = InpUseBreakeven;
   c.beTriggerR = InpBE_TriggerR;
   c.beOffsetPoints = InpBE_OffsetPoints;
   c.useTrail = (InpTrailMode != TRM_NONE);
   c.trailStartR = InpTrailStartR;
   c.trailAtr = InpTrailATRMultiplier;
   c.trailStepPoints = InpTrailStepPoints;
   c.trailOncePerBar = InpTrailOncePerBar;
   c.modifyCooldownSec = InpModifyCooldownSec;
   c.modifyMinAtr = InpModifyMinStepATR;
   c.useRsiExit = InpRSIUseExit;
   c.exitBuy = InpRSIExitBuy;
   c.exitSell = InpRSIExitSell;
  }

//+------------------------------------------------------------------+
bool ValidateInputs()
  {
   bool ok = true;
   if(InpMagic == 0)              { Print("Magic must be non-zero"); ok = false; }
   if(InpATRPeriod < 1 || InpRSIPeriod < 1 || InpEmaFast < 1 || InpEmaSlow <= InpEmaFast)
     { Print("ATR, RSI and EMA periods are invalid"); ok = false; }
   if(InpHistoryBars < 100)       { Print("HistoryBars must be >= 100"); ok = false; }
   if(InpRangeBars < 2 || InpDonchianBars < 2 || InpSwingLength < 1 || InpSwingLength > 20)
     { Print("Range, Donchian or SwingLength is out of range"); ok = false; }
   if(InpEntryBufferATR < 0.0 || InpMaxDistanceATR <= 0.0 || InpMinRangeATR < 0.0 || InpMaxRangeATR < 0.0)
     { Print("Distance and range inputs must be >= 0 (MaxDistance > 0)"); ok = false; }
   if(InpMaxRangeATR > 0.0 && InpMinRangeATR >= InpMaxRangeATR)
     { Print("MinRangeATR must be below MaxRangeATR"); ok = false; }
   if(InpTrailEntryDistanceATR <= 0.0 || InpTightDistanceATR <= 0.0 || InpLayerStepATR < 0.0)
     { Print("Trailing distances must be > 0"); ok = false; }
   if(InpModifyCooldownSec < 0 || InpModifyMinStepATR < 0.0 || InpMaxRearmsPerSignal < 0)
     { Print("Modify throttle inputs must be >= 0"); ok = false; }
   if(InpSL_ATR_Multiplier <= 0.0 || InpSL_FixedPoints <= 0 || InpBE_TriggerR <= 0.0)
     { Print("SL multiple, fixed SL and BE trigger must be > 0"); ok = false; }
   if(InpTP_L1_R <= 0.0 || InpTP_L2_R <= 0.0 || InpTP_L3_R <= 0.0 || InpTP_L4_R <= 0.0 || InpTP_L5_R <= 0.0)
     { Print("TP R targets must be > 0"); ok = false; }
   if(InpUseReversalTP && (InpReversalTPMinPips <= 0.0 || InpReversalGivebackATR <= 0.0 ||
                           InpReversalGivebackMinPips <= 0.0 || InpReversalGivebackMaxPips < InpReversalGivebackMinPips ||
                           InpReversalStallBars < 1))
     { Print("Reversal exit needs arm pips > 0, giveback ATR > 0, 0 < min <= max, stall bars >= 1"); ok = false; }
   if(InpMaxRiskPercentPerSignal <= 0.0 || InpMaxRiskPercentPerSignal > 100.0)
     { Print("MaxRiskPercentPerSignal must be in (0, 100]"); ok = false; }
   if(InpLotMode == LOTM_RISK_SCALED && InpRiskPercentPerSignal <= 0.0)
     { Print("RiskPercentPerSignal must be > 0 in RISK_SCALED mode"); ok = false; }
   if(InpCounterLayers < 1 || InpCounterLayers > AB_LAYERS || InpCounterSizeFactor <= 0.0 || InpCounterSizeFactor > 1.0)
     { Print("CounterLayers must be 1..5 and CounterSizeFactor in (0, 1]"); ok = false; }
   if(InpMaxMarginUsePercent <= 0.0 || InpMaxMarginUsePercent > 100.0)
     { Print("MaxMarginUsePercent must be in (0, 100]"); ok = false; }
   if(InpServerGMTOffsetManual < -12 || InpServerGMTOffsetManual > 14)
     { Print("Server GMT offset must be -12..14"); ok = false; }
   if(InpFridayCutoffHour < 0 || InpFridayCutoffHour > 23)
     { Print("FridayCutoffHour must be 0..23"); ok = false; }
   bool any = false;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(LayerLot(i) < 0.0) { Print("Lots must be >= 0"); ok = false; }
      if(LayerOn(i) && LayerLot(i) > 0.0) any = true;
     }
   if(!any) { Print("Enable at least one layer with lots > 0"); ok = false; }
   if(ParseHHMM(InpAsiaStart) < 0 || ParseHHMM(InpAsiaEnd) < 0 || ParseHHMM(InpLondonStart) < 0 ||
      ParseHHMM(InpLondonEnd) < 0 || ParseHHMM(InpNYStart) < 0 || ParseHHMM(InpNYEnd) < 0)
     { Print("Session times must be HH:MM"); ok = false; }
   if(PeriodSeconds(InpBiasTF) < PeriodSeconds(InpEntryTF) || PeriodSeconds(InpHTF) < PeriodSeconds(InpBiasTF))
     { Print("Timeframes must be entry <= bias <= HTF"); ok = false; }
   if(InpDashTransparency < 0 || InpDashTransparency > 100)
     { Print("Dashboard transparency must be 0..100"); ok = false; }
   if(InpUseRSILadder)
     {
      if(InpRSIMagic == 0 || InpRSIMagic == InpMagic)
        { Print("RSI magic must be non-zero and different from the breakout magic"); ok = false; }
      if(InpLadderRSIPeriod < 2)
        { Print("RSI ladder period must be >= 2"); ok = false; }
      if(InpRSIIntrabarConfirmSec < 0 || InpRSISLBars < 1 || InpRSISLATR <= 0.0)
        { Print("RSI confirm seconds, SL bars and SL ATR are invalid"); ok = false; }
      if(InpRSIRiskPercent <= 0.0 || InpRSIMaxRiskPercent <= 0.0 || InpRSIMaxRiskPercent > 100.0 ||
         InpRSIRiskPercent > InpRSIMaxRiskPercent)
        { Print("RSI risk percent must be in (0, max] and max in (0, 100]"); ok = false; }
      if(InpRSITP1 <= 0.0 || InpRSITP2 <= 0.0 || InpRSITP3 <= 0.0 || InpRSITP4 <= 0.0 || InpRSITP5 <= 0.0)
        { Print("RSI TP multiples must be > 0"); ok = false; }
      double buyLv[AB_LAYERS], sellLv[AB_LAYERS], buyLot[AB_LAYERS], sellLot[AB_LAYERS];
      bool buyOn[AB_LAYERS], sellOn[AB_LAYERS];
      buyLv[0] = InpRSIBuyLevel1; buyLv[1] = InpRSIBuyLevel2; buyLv[2] = InpRSIBuyLevel3; buyLv[3] = InpRSIBuyLevel4; buyLv[4] = InpRSIBuyLevel5;
      sellLv[0] = InpRSISellLevel1; sellLv[1] = InpRSISellLevel2; sellLv[2] = InpRSISellLevel3; sellLv[3] = InpRSISellLevel4; sellLv[4] = InpRSISellLevel5;
      buyLot[0] = InpRSIBuyLot1; buyLot[1] = InpRSIBuyLot2; buyLot[2] = InpRSIBuyLot3; buyLot[3] = InpRSIBuyLot4; buyLot[4] = InpRSIBuyLot5;
      sellLot[0] = InpRSISellLot1; sellLot[1] = InpRSISellLot2; sellLot[2] = InpRSISellLot3; sellLot[3] = InpRSISellLot4; sellLot[4] = InpRSISellLot5;
      buyOn[0] = InpRSIBuy1On; buyOn[1] = InpRSIBuy2On; buyOn[2] = InpRSIBuy3On; buyOn[3] = InpRSIBuy4On; buyOn[4] = InpRSIBuy5On;
      sellOn[0] = InpRSISell1On; sellOn[1] = InpRSISell2On; sellOn[2] = InpRSISell3On; sellOn[3] = InpRSISell4On; sellOn[4] = InpRSISell5On;
      string rsiWhy = "";
      if(!AB_RSILevelsValid(buyLv, sellLv, buyOn, sellOn, InpRSIBuyReset, InpRSISellReset, rsiWhy))
        { Print(rsiWhy); ok = false; }
      bool rsiAny = false;
      for(int i = 0; i < AB_LAYERS; i++)
        {
         if((buyOn[i] && buyLot[i] <= 0.0) || (sellOn[i] && sellLot[i] <= 0.0))
           { Print("Enabled RSI ladder lots must be > 0"); ok = false; }
         if(buyOn[i] || sellOn[i])
            rsiAny = true;
        }
      if(!rsiAny)
        { Print("Enable at least one RSI ladder level"); ok = false; }
     }
   return(ok);
  }

//+------------------------------------------------------------------+
int ParseHHMM(const string text)
  {
   return(AB_ParseHHMM(text));
  }

void LoadNews(datetime &times[])
  {
   ArrayResize(times, 0);
   if(!InpUseNewsFilter || InpNewsTimes == "")
      return;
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
         AB_Log("Ignoring news time '" + s + "'");
         continue;
        }
      if(InpNewsTimeZone == NTZ_NEWYORK)
         t = g_sessions.NYToServer(t);
      int m = ArraySize(times);
      ArrayResize(times, m + 1);
      times[m] = t;
     }
   AB_Log(StringFormat("News filter: %d event(s)", ArraySize(times)));
  }

//+------------------------------------------------------------------+
bool CopyOne(const int handle, const int shift, double &value)
  {
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(handle, 0, shift, 1, buf) != 1)
      return(false);
   value = buf[0];
   return(true);
  }

bool UpdateIndicators()
  {
   double atr = 0.0, rsi = 0.0;
   if(!CopyOne(g_hATR, 1, atr) || atr <= 0.0)
      return(false);
   if(!CopyOne(g_hRSI, 1, rsi))
      return(false);
   double fast[], slow[];
   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);
   if(CopyBuffer(g_hEmaF, 0, 0, 6, fast) < 6 || CopyBuffer(g_hEmaS, 0, 1, 1, slow) < 1)
      return(false);
   g_atr = atr;
   g_rsi = rsi;
   g_emaFast = fast[1];
   g_emaSlow = slow[0];
   g_emaSlope = fast[1] - fast[4];
   return(true);
  }

//+------------------------------------------------------------------+
bool RebuildTF(const ENUM_TIMEFRAMES tf, CABStructure &st, const bool withSessions, long &seqOut)
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int n = CopyRates(g_symbol, tf, 0, InpHistoryBars, rates);
   if(n < st.MinBars() + 5)
      return(false);
   bool draw = g_AB_Draw;
   g_AB_Draw = false;
   st.Reset();
   if(withSessions)
      g_sessions.Reset();
   for(int k = n - 1; k >= 1; k--)
     {
      SABSwing nh, nl;
      SABBreak ev;
      nh.Reset();
      nl.Reset();
      ev.Reset();
      long seq = (long)(n - k);
      g_AB_Draw = (draw && k <= 40);
      st.ProcessBar(rates, k, seq, nh, nl, ev);
      if(withSessions)
         g_sessions.ProcessBar(rates[k]);
     }
   g_AB_Draw = draw;
   seqOut = (long)n - 1;
   return(true);
  }

bool RefreshClosedLevels()
  {
   SABSwing hi, lo;
   g_m5.LastHigh(hi);
   g_m5.LastLow(lo);
   double sh = 0.0, sl = 0.0;
   bool sok = false;
   SABSessionRange rng;
   rng.Reset();
   if(InpSessionSource == SSRC_ASIA)
      sok = g_sessions.LastRange(AB_KZ_ASIA, rng);
   else
     {
      int zone = -1;
      sok = g_sessions.MostRecentRange(rng, zone);
     }
   if(sok)
     {
      sh = rng.high;
      sl = rng.low;
     }
   string why = "";
   bool ok = g_levels.UpdateClosed(hi.price, hi.valid && !hi.broken, lo.price, lo.valid && !lo.broken, sh, sl, sok, why);
   if(!ok)
      g_levelWhy = why;
   return(ok);
  }

//+------------------------------------------------------------------+
//| 0 = arm, 1 = waiting, 2 = paused (delete pendings), 3 = stopped.  |
//+------------------------------------------------------------------+
int TradingGate(const datetime now, string &why)
  {
   why = "";
   if(g_risk.Stopped())
     {
      why = StringFormat("max drawdown %.1f%%", g_risk.DrawdownPct());
      return(3);
     }
   if(!g_risk.IsMarketOpen(now))
     {
      why = "market closed";
      return(2);
     }
   if(g_risk.DailyLimitHit())
     {
      why = StringFormat("daily loss %.1f%%", g_risk.DailyLossPct());
      return(2);
     }
   if(InpUseFridayCutoff && g_sessions.FridayCutoff(now, InpFridayCutoffHour))
     {
      why = "Friday cut-off";
      return(2);
     }
   if(InpUseRolloverFilter && g_sessions.InRolloverWindow(now, InpDayStartBlockMinutes, InpDayEndBlockMinutes))
     {
      why = "rollover window";
      return(2);
     }
   datetime news = 0;
   if(g_risk.NewsBlocked(now, news))
     {
      why = "news window " + TimeToString(news, TIME_DATE | TIME_MINUTES);
      return(2);
     }
   if(!g_risk.SpreadOk())
     {
      why = StringFormat("spread %d", g_risk.SpreadPoints());
      return(1);
     }
   if(InpUseSessionFilter && g_sessions.ActiveZone(now, true) < 0)
     {
      why = "outside sessions";
      return(1);
     }
   if(g_atr <= 0.0)
     {
      why = "ATR not ready";
      return(1);
     }
   return(0);
  }

//+------------------------------------------------------------------+
bool SideAllowed(const int dir)
  {
   if(dir > 0 && InpSides == SIDE_SELL_ONLY)
      return(false);
   if(dir < 0 && InpSides == SIDE_BUY_ONLY)
      return(false);
   return(true);
  }

bool ArmFilters(const int dir, const bool momentum, string &why, ENUM_AB_SKIP &cat)
  {
   why = "";
   int perm = AB_SidePermission(g_effective, dir, g_filters.action);
   if(perm == AB_SIDE_BLOCK)
     {
      why = AB_DirText(dir) + " blocked by bias " + AB_TrendText(g_effective);
      cat = AB_SKIP_BIAS;
      return(false);
     }
   if(g_filters.rsi && !momentum)
     {
      if(dir > 0 && g_rsi > InpRSIBuyMax)
        {
         why = StringFormat("RSI %.1f > %.0f", g_rsi, InpRSIBuyMax);
         cat = AB_SKIP_RSI;
         return(false);
        }
      if(dir < 0 && g_rsi < InpRSISellMin)
        {
         why = StringFormat("RSI %.1f < %.0f", g_rsi, InpRSISellMin);
         cat = AB_SKIP_RSI;
         return(false);
        }
     }
   if(g_filters.bos && !g_m5.BreakWithin(dir, g_seq, InpFilterLookback))
     {
      why = "no recent BOS/CHoCH";
      cat = AB_SKIP_FILTER;
      return(false);
     }
   if(g_filters.fvg && !AB_HasFreshFVG(g_symbol, InpEntryTF, dir, InpFilterLookback, InpFVGMinATR * g_atr))
     {
      why = "no fresh FVG";
      cat = AB_SKIP_FILTER;
      return(false);
     }
   if(g_filters.ob && !AB_HasOrderBlock(g_symbol, InpEntryTF, dir, InpFilterLookback))
     {
      why = "no order block";
      cat = AB_SKIP_FILTER;
      return(false);
     }
   if(g_filters.sweep && !AB_HasSweep(g_symbol, InpEntryTF, dir, InpFilterLookback))
     {
      why = "no liquidity sweep";
      cat = AB_SKIP_FILTER;
      return(false);
     }
   return(true);
  }

void TryArmSide(const int dir, const datetime now, const double bid, const double ask, const bool force)
  {
   if(!InpUseBreakout)
      return;
   if(!SideAllowed(dir))
      return;
   if(g_ladder.BlocksBreakout(dir))
     {
      string held = (!g_om.IsHedging() ? "RSI basket is open on this netting account"
                                       : "RSI ladder holds the other side");
      g_skips.Record(AB_SKIP_FILTER, AB_DirText(dir) + ": " + held, now);
      return;
     }
   datetime last = (dir > 0) ? g_lastArmBuy : g_lastArmSell;
   if(!force && (long)now - (long)last < 1)
      return;
   if(dir > 0)
      g_lastArmBuy = now;
   else
      g_lastArmSell = now;
   if(!g_trade.CanArm(dir, AB_DayStart(now)))
      return;
   bool levelOk = (dir > 0) ? g_lv.buyValid : g_lv.sellValid;
   double level = (dir > 0) ? g_lv.buyLevel : g_lv.sellLevel;
   if(!levelOk || level <= 0.0)
      return;
   bool mom = (dir > 0) ? g_mom.BuyActive(g_atr) : g_mom.SellActive(g_atr);
   string why = "";
   ENUM_AB_SKIP cat = AB_SKIP_BIAS;
   if(!ArmFilters(dir, mom, why, cat))
     {
      g_skips.Record(cat, AB_DirText(dir) + ": " + why, now);
      return;
     }
   int perm = AB_SidePermission(g_effective, dir, g_filters.action);
   bool reduced = (perm == AB_SIDE_REDUCE);
   double other = (dir > 0) ? g_lv.sellLevel : g_lv.buyLevel;
   bool otherOk = (dir > 0) ? g_lv.sellValid : g_lv.buyValid;
   double trail = InpTrailEntryDistanceATR * g_atr;
   if(mom && g_filters.momentum)
      trail = InpTightDistanceATR * g_atr;
   if(!InpUseTrailingEntry)
      trail = MathMax(g_atr * 5.0, MathAbs(level - ((dir > 0) ? ask : bid)) + g_atr);
   if(!g_trade.TryArm(dir, level, other, otherOk, g_atr, bid, ask, reduced, trail, now, why, cat))
      g_skips.Record(cat, AB_DirText(dir) + ": " + why, now);
  }

//+------------------------------------------------------------------+
void DrawPlans(const datetime now)
  {
   if(!g_AB_Draw || (!g_lv.buyValid && !g_lv.sellValid))
      return;
   datetime t1 = (g_lv.fromTime > 0) ? g_lv.fromTime : (datetime)((long)now - 3600);
   datetime t2 = (datetime)((long)now + PeriodSeconds(InpEntryTF) * 4);
   if(g_lv.buyValid)
      AB_DrawLevel(SMCAB_PREFIX + "LV_BUY", t1, t2, g_lv.buyLevel, "BUY level", InpBuyColor, STYLE_DOT);
   if(g_lv.sellValid)
      AB_DrawLevel(SMCAB_PREFIX + "LV_SELL", t1, t2, g_lv.sellLevel, "SELL level", InpSellColor, STYLE_DOT);
  }

void UpdateDashboard(const datetime now, const int gate, const string why, const double bid, const double ask)
  {
   if(!InpShowDashboard || (AB_IsTester() && !MQLInfoInteger(MQL_VISUAL_MODE)))
      return;
   string status = "ARMED";
   color stClr = clrDeepSkyBlue;
   if(gate == 3)      { status = "STOPPED - " + why; stClr = clrTomato; }
   else if(gate == 2) { status = "PAUSED - " + why;  stClr = clrOrange; }
   else if(g_trade.OpenLayers() > 0) { status = "IN TRADE"; stClr = clrLimeGreen; }
   else if(g_trade.PendingLayers() > 0) { status = "ARMED"; stClr = clrDeepSkyBlue; }
   else if(gate == 1) { status = "WAITING - " + why; stClr = clrSilver; }
   else { status = "ACTIVE - " + (g_lv.buyValid || g_lv.sellValid ? "watching" : g_levelWhy); stClr = clrSilver; }

   double bMoney = 0.0, bAtr = 0.0, sMoney = 0.0, sAtr = 0.0;
   string bState = "-", sState = "-";
   g_trade.SideDistance(1, bid, ask, g_atr, bMoney, bAtr, bState);
   g_trade.SideDistance(-1, bid, ask, g_atr, sMoney, sAtr, sState);
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   int zone = g_sessions.ActiveZone(now, true);

   g_dash.Begin();
   g_dash.Add(StringFormat("SMC AdaptiveBreakout  %s %s  #%I64u", g_symbol, AB_TFText(InpEntryTF), InpMagic), clrGold);
   g_dash.Add("Status   : " + status, stClr);
   g_dash.Add("Preset   : " + (InpUseCustomFilters ? "CUSTOM" : EnumToString(InpPreset)) + "  " + AB_FilterText(g_filters));
   g_dash.Add(StringFormat("Bias     : %s   M15 %s   H1 %s   override %s",
                           AB_TrendText(g_effective), AB_TrendText(g_m15.Trend()), AB_TrendText(g_h1.Trend()),
                           g_override ? "Y" : "N"),
              g_effective == ABT_BULLISH ? clrLimeGreen : (g_effective == ABT_BEARISH ? clrTomato : clrSilver));
   g_dash.Add("Levels   : " + g_levels.ModeText() + "  " +
              (g_lv.buyValid ? DoubleToString(g_lv.buyLevel, _Digits) : "-") + " / " +
              (g_lv.sellValid ? DoubleToString(g_lv.sellLevel, _Digits) : "-"));
   g_dash.Add(StringFormat("Distance : BUY %s %.2f (%.2f ATR)  SELL %s %.2f (%.2f ATR)",
                           bState, bMoney, bAtr, sState, sMoney, sAtr));
   g_dash.Add(StringFormat("Re-arms  : BUY %d  SELL %d   (max %d)", g_trade.RearmsOf(1), g_trade.RearmsOf(-1), InpMaxRearmsPerSignal));
   g_dash.Add(StringFormat("Pending  : %d  %.2f lots    Open : %d  %.2f lots",
                           g_trade.PendingLayers(), g_trade.PendingLots(), g_trade.OpenLayers(), g_trade.OpenLots()));
   for(int i = 0; i < g_trade.LegCount() && i < 4; i++)
      g_dash.Add("  " + g_trade.LegLine(i), clrDeepSkyBlue);
   g_dash.Add(StringFormat("Floating : %+.2f %s    Today : %+.2f", g_trade.FloatingPL(), cur, g_risk.DayPL()),
              g_trade.FloatingPL() >= 0.0 ? clrLimeGreen : clrTomato);
   g_dash.Add(StringFormat("Signals  : %d / %s    Day loss %.1f/%.1f%%    DD %.1f/%.1f%%",
                           g_trade.SignalsToday(AB_DayStart(now)),
                           (InpMaxSignalsPerDay <= 0 ? "off" : IntegerToString(InpMaxSignalsPerDay)),
                           g_risk.DailyLossPct(), InpMaxDailyLossPercent, g_risk.DrawdownPct(), InpMaxDrawdownPercent));
   g_dash.Add(StringFormat("Spread %d/%d   Momentum %s   RSI %.1f   tick %I64u us (max %I64u)",
                           g_risk.SpreadPoints(), InpMaxSpreadPoints, g_mom.Text(g_atr), g_rsi, g_lastUs, g_maxUs),
              g_risk.SpreadOk() ? clrNONE : clrOrange);
   g_dash.Add("Session  : " + (InpUseSessionFilter ? (zone >= 0 ? g_sessions.ZoneName(zone) : "outside") : "off") +
              StringFormat("  GMT%+d", g_sessions.CurrentServerOffsetHours()));
   g_dash.Add("Last skip: " + g_skips.LastReason(), clrSilver);
   g_dash.Add("Skips    : " + g_skips.CountersText(0), clrSilver);
   g_dash.Add("           " + g_skips.CountersText(1), clrSilver);
   g_dash.Add("           " + g_skips.CountersText(2), clrSilver);
   if(g_levelWhy != "" && !g_lv.buyValid && !g_lv.sellValid)
      g_dash.Add("Range    : " + g_levelWhy, clrOrange);
   g_dash.Add(g_ladder.ValueText(), g_ladder.ZoneColor());
   g_dash.Add(g_ladder.NextText());
   g_dash.Add(g_ladder.FiredText());
   g_dash.Add(g_ladder.BasketText());
   g_dash.Add(g_ladder.RiskText(), clrSilver);
   g_dash.Add(g_ladder.CycleText());
   g_dash.Add(g_ladder.SkipText(), clrOrange);
   g_dash.Render();
   g_dash.DrawBias(AB_TFText(InpBiasTF) + " " + AB_TrendText(g_effective),
                   g_effective == ABT_BULLISH ? clrLimeGreen : (g_effective == ABT_BEARISH ? clrTomato : clrSilver));
  }

//+------------------------------------------------------------------+
void OnPulse(const bool newEntryBar)
  {
   datetime now = AB_ServerNow();
   g_risk.Update(now);
   if(g_risk.TakeJustStopped())
     {
      string msg = StringFormat("SMC_AdaptiveBreakout_EA %s: max drawdown %.1f%% - STOPPED", g_symbol, g_risk.DrawdownPct());
      AB_Log(msg);
      if(!AB_IsTester())
        {
         Alert(msg);
         if(InpSendPushNotifications)
            SendNotification(msg);
        }
      g_trade.DeleteAllPendings("max drawdown");
      if(InpCloseAllOnMaxDrawdown)
        {
         g_trade.CloseAllPositions("max drawdown");
         g_ladder.CloseAll("max drawdown");
        }
     }

   double bid = 0.0, ask = 0.0;
   if(!g_om.Quote(bid, ask))
      return;
   g_mom.OnTick(now, (bid + ask) * 0.5);

   string why = "";
   int gate = TradingGate(now, why);
   g_statusWhy = why;
   bool hasPos  = (g_trade.OpenLayers() > 0) || g_ladder.HasOpen(1) || g_ladder.HasOpen(-1);
   bool hasPend = (g_trade.PendingLayers() > 0);
   if(AB_DailyLossShouldFlatten(g_risk.DailyLimitHit(), InpClosePositionsOnDailyLoss, hasPos, hasPend))
     {
      g_trade.CloseAllPositions("daily loss");
      g_ladder.CloseAll("daily loss");
      g_trade.DeleteAllPendings("daily loss");
     }
   else
   if(gate >= 2 && g_trade.PendingLayers() > 0)
     {
      bool drop = (gate == 3) || g_risk.DailyLimitHit() ||
                  (InpUseFridayCutoff && g_sessions.FridayCutoff(now, InpFridayCutoffHour)) ||
                  (InpDeletePendingsInRollover && InpUseRolloverFilter &&
                   g_sessions.InRolloverWindow(now, InpDayStartBlockMinutes, InpDayEndBlockMinutes));
      datetime news = 0;
      if(InpNewsDeletePendings && g_risk.NewsBlocked(now, news))
         drop = true;
      if(drop)
         g_trade.DeleteAllPendings(why);
     }
   if(InpUseFridayCutoff && InpClosePositionsAtFridayCutoff && g_sessions.FridayCutoff(now, InpFridayCutoffHour))
     {
      g_trade.CloseAllPositions("Friday cut-off");
      g_ladder.CloseAll("Friday cut-off");
     }

   int zone = g_sessions.ActiveZone(now, true);
   if(InpUseSessionFilter && InpClosePendingsAtSessionEnd && g_prevZone >= 0 && zone != g_prevZone)
      g_trade.DeleteAllPendings("session ended");
   g_prevZone = zone;

   string lvWhy = "";
   if(!g_levels.Compute(g_atr, g_lv, lvWhy))
     {
      g_levelWhy = lvWhy;
      g_skips.Record(AB_SKIP_RANGE, lvWhy, now);
     }
   else
      g_levelWhy = "";

   SABSwing swLo, swHi;
   g_m5.LastLow(swLo);
   g_m5.LastHigh(swHi);
   bool momBuy = g_filters.momentum && g_mom.BuyActive(g_atr);
   bool momSell = g_filters.momentum && g_mom.SellActive(g_atr);
   g_trade.Manage(g_atr, bid, ask, g_lv, momBuy, momSell, swLo.valid ? swLo.price : 0.0, swHi.valid ? swHi.price : 0.0,
                  now, iTime(g_symbol, InpEntryTF, 0));

   if(InpUseBreakout && gate == 0 && g_entryReady && (InpEvaluateIntrabar || newEntryBar))
     {
      TryArmSide(1, now, bid, ask, newEntryBar);
      TryArmSide(-1, now, bid, ask, newEntryBar);
     }

   bool blockBuy = false;
   bool blockSell = false;
   if(InpUseBreakout && InpConflictPolicy == AB_CONFLICT_BLOCK)
     {
      blockBuy = g_trade.HasFilledDirection(-1);
      blockSell = g_trade.HasFilledDirection(1);
     }
   else
      if(InpUseBreakout && InpConflictPolicy == AB_CONFLICT_BREAKOUT)
        {
         blockBuy = g_trade.HasWorkingDirection(-1);
         blockSell = g_trade.HasWorkingDirection(1);
        }
   bool rsiOpen = (gate == 0 || (gate == 1 && StringFind(why, "outside sessions") >= 0));
   ENUM_AB_TREND strong = AB_FastBias(g_emaFast, g_emaSlow, g_emaSlope, g_m15.Trend());
   g_ladder.Manage(g_atr, bid, ask, now, iTime(g_symbol, InpEntryTF, 0),
                   rsiOpen, blockBuy, blockSell, strong);

   DrawPlans(now);
   UpdateDashboard(now, gate, why, bid, ask);

   if(InpPerfLogMinutes > 0 && (g_lastPerfLog == 0 || (long)now - (long)g_lastPerfLog >= InpPerfLogMinutes * 60))
     {
      AB_Log(StringFormat("Tick time %I64u us (max %I64u)", g_lastUs, g_maxUs));
      g_lastPerfLog = now;
      g_maxUs = g_lastUs;
     }
  }

void FlushDeals()
  {
   for(int pass = 0; pass < 20 && ArraySize(g_deferred) > 0; pass++)
     {
      ulong deal = g_deferred[0];
      int n = ArraySize(g_deferred);
      for(int i = 1; i < n; i++)
         g_deferred[i - 1] = g_deferred[i];
      ArrayResize(g_deferred, n - 1);
      if(!g_trade.OnDeal(deal))
        {
         int m = ArraySize(g_deferred);
         ArrayResize(g_deferred, m + 1);
         g_deferred[m] = deal;
         break;
        }
     }
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   g_symbol = _Symbol;
   if(!ValidateInputs())
      return(INIT_PARAMETERS_INCORRECT);
   g_AB_Verbose = InpVerbose;
   bool visual = (!AB_IsTester() || MQLInfoInteger(MQL_VISUAL_MODE));
   g_AB_Draw = InpDrawObjects && visual;

   g_hATR  = iATR(g_symbol, InpEntryTF, InpATRPeriod);
   g_hRSI  = iRSI(g_symbol, InpEntryTF, InpRSIPeriod, PRICE_CLOSE);
   g_hEmaF = iMA(g_symbol, InpBiasTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   g_hEmaS = iMA(g_symbol, InpBiasTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   if(g_hATR == INVALID_HANDLE || g_hRSI == INVALID_HANDLE || g_hEmaF == INVALID_HANDLE || g_hEmaS == INVALID_HANDLE)
     {
      Print("Indicator handle failed, error ", GetLastError());
      return(INIT_FAILED);
     }

   SABFilterSet custom;
   custom.mode = InpBiasMode;
   custom.action = InpBiasAction;
   custom.momentum = InpUseMomentum;
   custom.rsi = InpUseRSIGuard;
   custom.fvg = InpRequireFVG;
   custom.ob = InpRequireOB;
   custom.sweep = InpRequireSweep;
   custom.bos = InpRequireBOS;
   g_filters = AB_ResolveFilters(InpPreset, InpUseCustomFilters, custom);

   SABSessionConfig sc;
   sc.enabled[AB_KZ_ASIA] = InpAsiaEnabled;
   sc.enabled[AB_KZ_LONDON] = InpLondonEnabled;
   sc.enabled[AB_KZ_NEWYORK] = InpNYEnabled;
   sc.startMin[AB_KZ_ASIA] = ParseHHMM(InpAsiaStart);
   sc.endMin[AB_KZ_ASIA] = ParseHHMM(InpAsiaEnd);
   sc.startMin[AB_KZ_LONDON] = ParseHHMM(InpLondonStart);
   sc.endMin[AB_KZ_LONDON] = ParseHHMM(InpLondonEnd);
   sc.startMin[AB_KZ_NEWYORK] = ParseHHMM(InpNYStart);
   sc.endMin[AB_KZ_NEWYORK] = ParseHHMM(InpNYEnd);
   sc.colors[AB_KZ_ASIA] = C'25,35,60';
   sc.colors[AB_KZ_LONDON] = C'25,55,40';
   sc.colors[AB_KZ_NEWYORK] = C'60,35,25';
   sc.drawShading = false;
   sc.useManualOffset = InpUseManualOffset;
   sc.manualOffsetHours = InpServerGMTOffsetManual;
   sc.serverFollowsUSDST = InpServerFollowsUSDST;
   g_sessions.Init(sc, InpEntryTF);

   g_m5.Init(InpSwingLength, true, InpDrawStructure, "M5");
   g_m15.Init(2, true, false, "M15");
   g_h1.Init(3, true, false, "H1");

   SABLevelConfig lc;
   lc.mode = InpLevelMode;
   lc.rangeBars = InpRangeBars;
   lc.donchianBars = InpDonchianBars;
   lc.sessionSource = InpSessionSource;
   lc.minRangeATR = InpMinRangeATR;
   lc.maxRangeATR = InpMaxRangeATR;
   g_levels.Init(g_symbol, InpEntryTF, lc);

   SABMomentumConfig mc;
   mc.enabled = g_filters.momentum;
   mc.minBodyATR = InpMinBodyATR;
   mc.velocityATR = InpVelocityATR;
   mc.velocitySeconds = InpVelocitySeconds;
   g_mom.Init(mc);

   SABRiskConfig rc;
   rc.magic = InpMagic;
   rc.lotMode = InpLotMode;
   rc.riskPercent = InpRiskPercentPerSignal;
   rc.maxRiskPercent = InpMaxRiskPercentPerSignal;
   rc.maxMarginPercent = InpMaxMarginUsePercent;
   rc.maxDailyLossPct = InpMaxDailyLossPercent;
   rc.maxDrawdownPct = InpMaxDrawdownPercent;
   rc.resetDrawdownLock = InpResetDrawdownLock;
   rc.maxSpreadPoints = InpMaxSpreadPoints;
   rc.useNews = InpUseNewsFilter;
   rc.newsBlockMinutes = InpNewsBlockMinutes;
   rc.newsTz = InpNewsTimeZone;
   for(int i = 0; i < AB_LAYERS; i++)
      rc.fixedLots[i] = LayerLot(i);
   g_risk.Init(g_symbol, rc);
   datetime newsTimes[];
   LoadNews(newsTimes);
   g_risk.SetNewsTimes(newsTimes);

   SABOrderConfig oc;
   oc.magic = InpMagic;
   oc.deviationPoints = InpDeviationPoints;
   oc.maxRetries = InpMaxRetries;
   oc.retryDelayMs = InpRetryDelayMs;
   if(!g_om.Init(g_symbol, oc, &g_risk))
     {
      Print("Order manager init failed");
      return(INIT_FAILED);
     }
   g_netting = !g_om.IsHedging();

   SABPlanConfig pc;
   pc.entryBufferATR = InpEntryBufferATR;
   pc.addSpreadToBuy = InpAddSpreadToBuyStop;
   pc.layerStepATR = InpLayerStepATR;
   pc.slMode = InpSLMode;
   pc.slAtrMult = InpSL_ATR_Multiplier;
   pc.slFixedPoints = InpSL_FixedPoints;
   pc.slOppBufferATR = InpSL_OppositeBufferATR;
   pc.tpMode = InpTPMode;
   pc.sameR = (int)InpAllSameR;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      pc.tpR[i] = LayerTPR(i);
      pc.layerOn[i] = LayerOn(i);
     }

   SABTradeConfig tc;
   tc.magic = InpMagic;
   tc.tf = InpEntryTF;
   tc.useOCO = InpUseOCO || g_netting;
   tc.useTrailEntry = InpUseTrailingEntry;
   tc.trailEntryATR = InpTrailEntryDistanceATR;
   tc.tightATR = InpTightDistanceATR;
   tc.maxDistanceATR = InpMaxDistanceATR;
   tc.maxRearms = InpMaxRearmsPerSignal;
   tc.modifyMinATR = InpModifyMinStepATR;
   tc.modifyCooldownSec = InpModifyCooldownSec;
   tc.expiryBars = InpPendingExpiryBars;
   tc.maxOpenPositions = g_netting ? 1 : InpMaxOpenPositions;
   tc.maxSignalsPerDay = InpMaxSignalsPerDay;
   tc.useBE = InpUseBreakeven;
   tc.beTriggerR = InpBE_TriggerR;
   tc.beOffsetPoints = InpBE_OffsetPoints;
   tc.trailMode = InpTrailMode;
   tc.trailStartR = InpTrailStartR;
   tc.trailAtrMult = InpTrailATRMultiplier;
   tc.trailSwingBufferPts = InpTrailSwingBufferPoints;
   tc.chandelierBars = InpChandelierBars;
   tc.trailStepPoints = InpTrailStepPoints;
   tc.trailOncePerBar = InpTrailOncePerBar;
   tc.useTimeStop = InpUseTimeStop;
   tc.maxTradeBars = InpMaxTradeBars;
   tc.timeStopMinR = InpTimeStopMinR;
   tc.useReversalTP = InpUseReversalTP;
   tc.reversalMinPips = InpReversalTPMinPips;
   tc.reversalGivebackATR = InpReversalGivebackATR;
   tc.reversalGivebackMin = InpReversalGivebackMinPips;
   tc.reversalGivebackMax = InpReversalGivebackMaxPips;
   tc.reversalStallBars = InpReversalStallBars;
   double point = SymbolInfoDouble(g_symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(g_symbol, SYMBOL_DIGITS);
   tc.pipSize = (point > 0.0 && (digits == 2 || digits == 3 || digits == 5)) ? point * 10.0 : point;
   tc.counterLayers = g_netting ? 1 : InpCounterLayers;
   tc.counterFactor = InpCounterSizeFactor;
   g_trade.Init(g_symbol, tc, pc, &g_om, &g_risk);

   SABOrderConfig ocRsi = oc;
   ocRsi.magic = InpRSIMagic;
   if(!g_omRsi.Init(g_symbol, ocRsi, &g_risk))
     {
      Print("RSI order manager init failed");
      return(INIT_FAILED);
     }
   SABRSIConfig rsiCfg;
   FillRSIConfig(rsiCfg);
   int rsiCode = g_ladder.Init(g_symbol, rsiCfg, &g_omRsi, &g_risk);
   if(rsiCode == 1)
      return(INIT_PARAMETERS_INCORRECT);
   if(rsiCode == 2)
      return(INIT_FAILED);

   if(InpSelfTest)
     {
      string report = "";
      int fails = AB_RunSelfTests(report);
      AB_Log("SelfTest " + (fails == 0 ? "PASS" : "FAIL"));
      if(InpVerbose || fails > 0)
         Print(report);
      if(fails > 0)
         return(INIT_FAILED);
     }

   g_dash.Init(InpShowDashboard && visual, InpDashFontSize, InpDashBackground, InpDashText,
               g_symbol, InpMagic, InpDashTransparency);
   if(InpShowDashboard && visual)
     {
      g_mouseMoveWas = (ChartGetInteger(0, CHART_EVENT_MOUSE_MOVE) != 0);
      ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
      g_mouseHooked = true;
     }
   if(InpTimerSeconds > 0)
      EventSetTimer(InpTimerSeconds);

   double ladder = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
      if(LayerOn(i))
         ladder += LayerLot(i);
   AB_Log("================ SMC_AdaptiveBreakout_EA v1.11 ================");
   AB_Log(StringFormat("Symbol %s | entry %s | bias %s | HTF %s | magic %I64u | %s",
                       g_symbol, AB_TFText(InpEntryTF), AB_TFText(InpBiasTF), AB_TFText(InpHTF), InpMagic,
                       g_netting ? "NETTING (layer 1, OCO forced)" : "hedging"));
   AB_Log(StringFormat("GMT%+d (%s) | preset %s | levels %s | trailing entry %s",
                       g_sessions.CurrentServerOffsetHours(), g_sessions.UsingManualOffset() ? "manual" : "auto",
                       AB_FilterText(g_filters), g_levels.ModeText(), InpUseTrailingEntry ? "on" : "off"));
   AB_Log(StringFormat("Lots %s | L %.2f/%.2f/%.2f/%.2f/%.2f | ladder %.2f = %.2f per 1.0 move",
                       EnumToString(InpLotMode), InpLot1, InpLot2, InpLot3, InpLot4, InpLot5, ladder,
                       g_risk.MoneyPerPriceUnit(ladder)));
   AB_Log(StringFormat("Risk target %.1f%% | cap %.1f%% | daily %.1f%% | DD %.1f%% | spread <= %d",
                       InpRiskPercentPerSignal, InpMaxRiskPercentPerSignal, InpMaxDailyLossPercent,
                       InpMaxDrawdownPercent, InpMaxSpreadPoints));
   AB_Log("Breakout module " + (InpUseBreakout ? "ON" : "OFF") + " | " + g_ladder.StartupText());
   if(InpUseRSILadder && InpRSILotMode == RSI_LOT_FIXED)
      AB_Log("WARNING: FIXED RSI ladder defaults are 1.21 lots per side, about $121 per $1 move on XAUUSD. This module averages down. The breakout module does not.");
   g_trade.Recover(AB_ServerNow());
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   g_ladder.Deinit();
   if(g_mouseHooked)
      ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, g_mouseMoveWas);
   if(g_hATR != INVALID_HANDLE)  IndicatorRelease(g_hATR);
   if(g_hRSI != INVALID_HANDLE)  IndicatorRelease(g_hRSI);
   if(g_hEmaF != INVALID_HANDLE) IndicatorRelease(g_hEmaF);
   if(g_hEmaS != INVALID_HANDLE) IndicatorRelease(g_hEmaS);
   g_dash.Destroy();
   ObjectsDeleteAll(0, SMCAB_PREFIX);
   AB_Log("Deinit reason " + IntegerToString(reason) + " - pending orders left in place for recovery");
  }

void OnTick()
  {
   if(g_busy)
      return;
   g_busy = true;
   ulong t0 = GetMicrosecondCount();
   bool newEntry = false;
   datetime eBar = iTime(g_symbol, InpEntryTF, 0);
   datetime bBar = iTime(g_symbol, InpBiasTF, 0);
   datetime hBar = iTime(g_symbol, InpHTF, 0);
   if(!g_entryReady || (eBar > 0 && eBar != g_entryBar))
     {
      long seq = 0;
      if(RebuildTF(InpEntryTF, g_m5, true, seq))
        {
         g_entryReady = true;
         g_entryBar = eBar;
         g_seq = seq;
         newEntry = true;
         RefreshClosedLevels();
         UpdateIndicators();
         g_levels.Compute(g_atr, g_lv, g_levelWhy);
         MqlRates bar[];
         ArraySetAsSeries(bar, true);
         if(CopyRates(g_symbol, InpEntryTF, 1, 1, bar) == 1)
           {
            double priorHi = 0.0, priorLo = 0.0;
            bool prior = g_levels.PriorRange(priorHi, priorLo);
            g_mom.OnClosedBar(bar[0].open, bar[0].close, g_atr, priorHi, priorLo,
                              prior && priorHi > 0.0, prior && priorLo > 0.0);
           }
        }
     }
   if(!g_biasReady || (bBar > 0 && bBar != g_biasBar))
     {
      long seq = 0;
      if(RebuildTF(InpBiasTF, g_m15, false, seq))
        {
         g_biasReady = true;
         g_biasBar = bBar;
         UpdateIndicators();
        }
     }
   if(!g_htfReady || (hBar > 0 && hBar != g_htfBar))
     {
      long seq = 0;
      if(RebuildTF(InpHTF, g_h1, false, seq))
        {
         g_htfReady = true;
         g_htfBar = hBar;
        }
     }
   if(g_entryReady)
     {
      int recent = g_m5.LatestBreakDir(g_seq, InpOverrideBars);
      g_effective = AB_EffectiveBias(g_filters.mode, AB_FastBias(g_emaFast, g_emaSlow, g_emaSlope, g_m15.Trend()),
                                     g_h1.Trend(), recent, g_override);
      OnPulse(newEntry);
     }
   FlushDeals();
   ulong spent = GetMicrosecondCount() - t0;
   g_lastUs = spent;
   if(spent > g_maxUs)
      g_maxUs = spent;
   g_busy = false;
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_MOUSE_MOVE)
      g_dash.OnMouse((int)lparam, (int)dparam, (int)StringToInteger(sparam));
   else
      if(id == CHARTEVENT_CHART_CHANGE)
         g_dash.OnChartChange();
  }

void OnTimer()
  {
   if(g_busy || !g_entryReady)
      return;
   g_busy = true;
   ulong t0 = GetMicrosecondCount();
   OnPulse(false);
   FlushDeals();
   ulong spent = GetMicrosecondCount() - t0;
   g_lastUs = spent;
   if(spent > g_maxUs)
      g_maxUs = spent;
   g_busy = false;
  }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;
   int n = ArraySize(g_deferred);
   ArrayResize(g_deferred, n + 1);
   g_deferred[n] = trans.deal;
  }

double OnTester()
  {
   double trades = TesterStatistics(STAT_TRADES);
   if(trades <= 0.0)
      return(0.0);
   double pf = TesterStatistics(STAT_PROFIT_FACTOR);
   double rf = TesterStatistics(STAT_RECOVERY_FACTOR);
   double dd = TesterStatistics(STAT_EQUITY_DDREL_PERCENT);
   if(pf > 10.0)
      pf = 10.0;
   double score = (rf > 0.0) ? pf * rf : rf;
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
