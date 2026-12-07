# SMC Adaptive Breakout EA

Expert Advisor for MetaTrader 5. It keeps buy-stop and sell-stop ladders close to the current price, trades breakouts on the entry timeframe (XAUUSD M5 by default), and scales into a move with five layers. A separate RSI module can average down. That is the only place this EA adds to a loser, and it can be switched off. The breakout module never does. It does not modify `SMC_KillZone_EA` or `SMC_StopLayer_EA`.

Breakout magic `20261209`, comment `SMCAB|S0012|B|L3` (signal, side, layer). RSI magic `20261210`, comment `SMCAB|RSI|B|L3`. Chart objects use the prefix `SMCAB_`.

## What it does

On each new entry bar the EA rebuilds structure, ATR, RSI, EMAs and the closed-bar levels. On every tick, and once a second from `OnTimer`, it only uses those cached values to trail pending entries, re-arm a stale side, cancel the opposite side when one fills (OCO), move the stop to break-even, and trail the stop.

Default behaviour on XAUUSD M5:

- Level is the high and low of the last 6 closed bars plus the live bar (`MICRO_RANGE`).
- Both sides are armed. M15 EMA 21/50 plus M15 structure is the bias (`FAST`). The counter-bias side is still placed, but only layers 1–3 at half size (`REDUCE_COUNTER`).
- While nothing on that side has filled, the pending stops sit 0.6×ATR from price and never further out than the level. They only move toward price. A momentum burst tightens that distance to 0.3×ATR. Momentum never blocks a new order.
- Five stop orders in the breakout direction: 0.10, 0.20, 0.30, 0.40, 0.90. Layer 1 is the closest to price. The largest lot is the furthest.
- One shared stop, 1.2×ATR from layer 1. Targets are 1R, 1R, 2R, 2R, 3R measured from layer 1.
- Break-even at 1R, then an ATR trail. Unfilled orders expire after 4 entry bars.
- At most 8 signals a day, one filled signal per direction, daily loss stop 6%, drawdown stop 20% from the equity peak.

## How this differs from SMC_StopLayer_EA

| StopLayer behaviour | What this EA does |
| --- | --- |
| H1 "Bearish" blocked every buy stop, so sell stops sat far under a rally | Default bias is M15. A counter-bias side is reduced, not deleted. `NONE` arms both sides and lets OCO decide. `STRUCTURE_OVERRIDE` lets an M5 break flip an H1 bias for 12 bars. |
| Swings confirmed 3 bars late and levels updated once per bar | Default level is a 6-bar micro range plus the live high/low. `EvaluateIntrabar` arms when price crosses a level inside the bar. Structure itself still uses closed bars. |
| Pending orders sat until expiry | Trailing entry follows a pullback. If a side is more than 1.5×ATR away, or already on the wrong side of price, it is deleted and replaced under the same signal id (up to 6 times). |
| Risk-scaled lots came out 0.66 / 0.22 / 0.29 / 0.07 / 0.14, largest on layer 1 | Weights are 1, 2, 3, 4, 9. Lots are floored to the volume step and forced non-decreasing. `SelfTest` checks this at startup. |

## Assumptions

1. Session windows are New York clock times. Pepperstone winter is GMT+2 and the server follows US DST. The Strategy Tester always uses the manual offset (default +2) plus that DST rule. A live auto-measured offset outside −12..+14 hours is ignored.
2. The trading day, the daily-loss reset, and the signal counter use server midnight.
3. `MaxSignalsPerDay` counts signals, not layers. An expired unfilled signal does not consume the budget.
4. R and the take-profits are measured from layer 1. A deeper layer whose own entry is already beyond its target is not placed.
5. Break-even moves every remaining layer to layer 1 plus `BE_OffsetPoints`. A layer that filled further out can still lose money at that stop. This is not an average-price break-even.
6. Broker `ORDER_TIME_SPECIFIED` is used when the symbol allows it. Otherwise orders are GTC and the EA deletes them.
7. A netting account is forced to one breakout layer, OCO, and only one pending side at a time. The RSI ladder also refuses a market order when the symbol already has a position or a pending, and the breakout will not arm a new ladder while an RSI basket is open.
8. Daily loss and drawdown use account equity, so other EAs on the same account count.
9. News times are a manual list. New York times are converted to server time once, at init.
10. The range-width filter applies to micro range, Donchian and fast swing. It does not apply to the previous day or a session range.
11. Donchian uses closed bars only. The micro range includes the forming bar. Trailing entry handles live distance.
12. The breakout-candle momentum check uses the range that excludes the bar which just closed. Tick velocity uses live prices.
13. With trailing entry on, a closer price is a modify. Delete-and-replace (re-arm) runs when the pending is stale. A new order is not placed until the old tickets are gone, and the signal id is not consumed until at least one order is accepted.
14. An equal OCO race (both sides filled, same loss-at-stop) closes the sell side.
15. `SelfTest` is on by default. A failure aborts `OnInit`. The test uses a fixed 0.01 volume step, not the live symbol.
16. Objects and the dashboard are off in the non-visual tester.
17. `ModifyMinStep` is an ATR multiple (default 0.10), so the same input works on any symbol.
18. After `TRADE_RETCODE_MARKET_CLOSED` the EA sends nothing for one hour. When the symbol publishes trade sessions, those sessions are the gate. If it publishes none, Saturday and Sunday before 22:00 server are blocked.
19. Existing pending orders (this EA and any other) are subtracted from free margin before the next ladder is sized, because many brokers do not reserve stop-order margin until the fill.
20. Counter-bias size is `InpCounterLayers` (3) and `InpCounterSizeFactor` (0.5), not hard-coded.

## Layout

```
SMC_AdaptiveBreakout_EA.mq5    OnInit, OnTick, OnTimer, OnTradeTransaction, OnTester
AB_Config.mqh                  enums, inputs' structs, weights 1,2,3,4,9
AB_Utils.mqh                   prices, logs, trailing-entry math
AB_Sessions.mqh                New York sessions, DST, rollover, Friday
AB_Structure.mqh               fractal swings, BOS, CHoCH (closed bars)
AB_Levels.mqh                  micro range, swing, Donchian, session, previous day
AB_Bias.mqh                    FAST / OVERRIDE / SLOW and the counter-bias action
AB_Momentum.mqh                candle body and tick velocity
AB_Signals.mqh                 presets and the layer price plan
AB_OrderManager.mqh            CTrade, filling mode, expiry, retries
AB_RiskManager.mqh             ladder math, margin, daily loss, drawdown
AB_TradeManager.mqh            state machine, OCO, re-arm, break-even, trail
AB_RSILadder.mqh               RSI scale-in. The only averaging-down module
AB_State.mqh                   global variables for restart recovery
AB_Dashboard.mqh               draggable panel (starts top-right)
AB_Tests.mqh                   OnInit self-test
```

Per tick (and the 1-second timer): quote, distance, trailing entry, re-arm, OCO, break-even, trailing stop, risk gate. Cached ATR, RSI and EMAs only.

Per new bar: `CopyRates`, structure replay, ATR/RSI/EMA refresh, closed levels, bias. `EvaluateIntrabar` still allows an arm inside the bar when live price crosses the level.

State of one side: `IDLE → ARMED → TRAILING_ENTRY → PARTIAL_FILL → ACTIVE → BREAKEVEN → TRAILING → CLOSED`, or `EXPIRED` / `CANCELLED`.

Order life: arm both sides → trail the pending toward price → a fill deletes the other side → shared stop to break-even at 1R → ATR trail → target, stop, or time stop.

## Install

1. In MetaTrader 5 choose **File → Open Data Folder**.
2. Copy this folder to `MQL5/Experts/SMC_AdaptiveBreakout_EA/` (the `.mq5` and every `AB_*.mqh` stay together; the includes are relative).
3. Open `SMC_AdaptiveBreakout_EA.mq5` in MetaEditor and press **F7**. The compile must report 0 errors and 0 warnings.
4. Attach it to a chart. Default is XAUUSD M5. Enable **Algo Trading**.
5. On the Experts tab, confirm `SelfTest PASS` and the startup lines (symbol, timeframes, GMT offset, preset, lots, dollars per 1.0 move, risk).

The EA manages only orders and positions with its own magic **and** its own symbol. Removing it from the chart leaves pending orders in place so a restart can recover them. `OnDeinit` deletes the `SMCAB_` objects.

## Three EAs on one account

| EA | Magic | Comment prefix |
| --- | --- | --- |
| SMC_KillZone_EA | 26120701 | its own |
| SMC_StopLayer_EA | 20261208 | `SMCSL` |
| SMC_AdaptiveBreakout_EA breakout | 20261209 | `SMCAB\|S` |
| SMC_AdaptiveBreakout_EA RSI ladder | 20261210 | `SMCAB\|RSI` |

Use a separate chart for each. They will not modify each other's tickets. They do share equity: this EA's daily-loss and drawdown stops see the whole account, and its margin check counts other pending orders. Keep the combined open volume inside the broker limit. Do not run two copies of this EA on the same symbol.

## Inputs

Timeframe values in a `.set` file are the MQL5 constants (`M5 = 5`, `M15 = 15`, `H1 = 16385`). Enums are the integers in the tables below.

### General

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpMagic | 20261209 | non-zero | Magic number |
| InpEntryTF | M5 | any TF | Entry and level timeframe |
| InpBiasTF | M15 | ≥ entry | FAST bias timeframe |
| InpHTF | H1 | ≥ bias | Slow / override structure |
| InpATRPeriod | 14 | ≥ 1 | ATR period |
| InpRSIPeriod | 9 | ≥ 1 | RSI period for the breakout guard. The ladder has its own period |
| InpEmaFast | 21 | ≥ 1 | Fast EMA |
| InpEmaSlow | 50 | > fast | Slow EMA |
| InpHistoryBars | 800 | ≥ 100 | Bars replayed at start and on each new bar |
| InpTimerSeconds | 1 | ≥ 0 | OnTimer backup; 0 disables it |
| InpEvaluateIntrabar | true | bool | Arm on a live cross |
| InpVerbose | true | bool | Extra Experts-tab lines |
| InpSelfTest | true | bool | Ladder and trail checks at start |
| InpPerfLogMinutes | 5 | ≥ 0 | Log tick time; 0 disables it |

### Sessions and clock

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpUseSessionFilter | false | bool | Arm only inside the sessions below |
| InpAsiaEnabled | true | bool | Asia allowed |
| InpAsiaStart / End | 20:00 / 00:00 | HH:MM New York | Asia window |
| InpLondonEnabled | true | bool | London allowed |
| InpLondonStart / End | 02:00 / 05:00 | HH:MM New York | London window |
| InpNYEnabled | true | bool | New York allowed |
| InpNYStart / End | 07:00 / 10:00 | HH:MM New York | New York window |
| InpClosePendingsAtSessionEnd | true | bool | Delete pendings when a session ends |
| InpUseManualOffset | false | bool | Force the manual GMT offset live |
| InpServerGMTOffsetManual | 2 | −12..14 | Winter server offset (Pepperstone = 2) |
| InpServerFollowsUSDST | true | bool | Server +1h during US DST |
| InpUseRolloverFilter | true | bool | Block the daily rollover |
| InpDayStartBlockMinutes | 20 | ≥ 0 | Minutes after server midnight |
| InpDayEndBlockMinutes | 20 | ≥ 0 | Minutes before server midnight |
| InpDeletePendingsInRollover | true | bool | Delete pendings in the rollover window |
| InpUseFridayCutoff | true | bool | Weekend protection |
| InpFridayCutoffHour | 21 | 0..23 | Friday server hour |
| InpClosePositionsAtFridayCutoff | false | bool | Also close positions on Friday |

### Levels

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpLevelMode | 0 MICRO_RANGE | 0..4 | 0 micro, 1 fast swing, 2 Donchian, 3 session, 4 previous day |
| InpRangeBars | 6 | ≥ 2 | Closed bars in the micro range |
| InpSwingLength | 2 | 1..20 | Fractal length |
| InpDonchianBars | 10 | ≥ 2 | Donchian length |
| InpSessionSource | 0 Asia | 0..1 | 1 = most recent completed session |
| InpEntryBufferATR | 0.10 | ≥ 0 | Buffer beyond the level, × ATR |
| InpAddSpreadToBuyStop | true | bool | Add the spread to buy stops |
| InpMaxDistanceATR | 1.5 | > 0 | Re-arm a side further than this |
| InpMinRangeATR | 0.30 | ≥ 0 | Skip a narrower range; 0 = off |
| InpMaxRangeATR | 3.0 | ≥ 0 | Skip a wider range; 0 = off |

### Bias, momentum, filters

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpPreset | 1 BALANCED | 0..2 | 0 aggressive, 1 balanced, 2 strict |
| InpUseCustomFilters | false | bool | Toggles below replace the preset |
| InpBiasMode | 1 FAST | 0..3 | 0 none, 1 fast, 2 structure override, 3 slow H1 |
| InpBiasAction | 1 REDUCE | 0..2 | 0 block counter, 1 reduce, 2 ignore |
| InpOverrideBars | 12 | ≥ 0 | M5 break window that can flip H1 |
| InpUseMomentum | true | bool | Tighten the trail; never blocks an arm |
| InpMinBodyATR | 0.50 | ≥ 0 | Breakout candle body, × ATR |
| InpVelocityATR | 0.40 | ≥ 0 | Tick burst, × ATR |
| InpVelocitySeconds | 60 | ≥ 1 | Tick burst window |
| InpUseRSIGuard | true | bool | Block a buy above the RSI cap unless momentum is on |
| InpRSIBuyMax | 80 | 0..100 | No new buy stop above this |
| InpRSISellMin | 20 | 0..100 | No new sell stop below this |
| InpRequireFVG / OB / Sweep / BOS | false | bool | Optional SMC filters |
| InpFilterLookback | 30 | ≥ 1 | Bars those filters search |
| InpFVGMinATR | 0.30 | ≥ 0 | Minimum FVG size |
| InpCounterLayers | 3 | 1..5 | Layers kept on a reduced side |
| InpCounterSizeFactor | 0.50 | (0, 1] | Size multiplier on a reduced side |

`AGGRESSIVE` (unless custom filters are on): bias none, action ignore, momentum off, RSI off, SMC filters off. `BALANCED`: FAST, reduce, momentum on, RSI on, SMC off. `STRICT`: structure override, block counter, momentum on, RSI on, FVG, order block, sweep and BOS all on.

### Orders

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpSides | 0 both | 0..2 | 1 buy only, 2 sell only |
| InpUseOCO | true | bool | First fill cancels the other side |
| InpUseTrailingEntry | true | bool | Keep pendings near price |
| InpTrailEntryDistanceATR | 0.60 | > 0 | Normal distance, × ATR |
| InpTightDistanceATR | 0.30 | > 0 | Distance when momentum confirms |
| InpMaxRearmsPerSignal | 6 | ≥ 0 | Re-arms per side |
| InpModifyMinStepATR | 0.10 | ≥ 0 | Minimum move before a modify |
| InpModifyCooldownSec | 3 | ≥ 0 | Minimum seconds between modifies |
| InpLayerStepATR | 0.20 | ≥ 0 | Gap between layers, × ATR |
| InpUseLayer1..5 | true | bool | Enable each layer |
| InpLot1..5 | 0.10, 0.20, 0.30, 0.40, 0.90 | ≥ 0 | Fixed lots. In risk-scaled mode the weights are always 1, 2, 3, 4, 9 |
| InpMaxOpenPositions | 5 | ≥ 1 | Max layers of one signal |
| InpMaxSignalsPerDay | 8 | ≥ 0 | 0 = no daily cap |
| InpPendingExpiryBars | 4 | ≥ 0 | 0 = leave them until the re-arm cap |

### Stop, target, trail

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpSLMode | 1 ATR | 0..2 | 0 opposite level, 1 ATR, 2 fixed points |
| InpSL_ATR_Multiplier | 1.2 | > 0 | ATR multiple from layer 1 |
| InpSL_FixedPoints | 500 | > 0 | Fixed stop distance |
| InpSL_OppositeBufferATR | 0.10 | ≥ 0 | Buffer beyond the far level |
| InpTPMode | 0 per layer | 0..1 | 1 = every layer at `InpAllSameR` |
| InpTP_L1_R .. L5_R | 1, 1, 2, 2, 3 | > 0 | Target in R from layer 1 |
| InpAllSameR | 2 | 1..3 | Target when every layer shares one R |
| InpUseBreakeven | true | bool | Move stop to layer 1 + offset at 1R |
| InpBE_TriggerR | 1.0 | > 0 | Break-even trigger |
| InpBE_OffsetPoints | 10 | ≥ 0 | Points beyond layer 1 |
| InpTrailMode | 1 ATR | 0..3 | 0 none, 2 swing, 3 chandelier |
| InpTrailStartR | 1.0 | ≥ 0 | Start trailing after this R |
| InpTrailATRMultiplier | 1.0 | > 0 | ATR / chandelier distance |
| InpTrailSwingBufferPoints | 30 | ≥ 0 | Buffer behind the swing |
| InpChandelierBars | 22 | ≥ 1 | Chandelier lookback |
| InpTrailStepPoints | 20 | ≥ 0 | Minimum stop improvement |
| InpTrailOncePerBar | true | bool | At most one trail move per bar |
| InpUseTimeStop | true | bool | Close a trade still under `InpTimeStopMinR` |
| InpMaxTradeBars | 36 | ≥ 1 | Bars before the time stop |
| InpTimeStopMinR | 0.5 | ≥ 0 | Close when still under this R |

### Risk

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpLotMode | 0 fixed | 0..1 | 1 = risk-scaled ladder |
| InpRiskPercentPerSignal | 2.0 | > 0 in scaled mode | Combined risk target, % equity |
| InpMaxRiskPercentPerSignal | 5.0 | (0, 100] | Hard cap. The ladder is scaled down to fit |
| InpMaxMarginUsePercent | 80 | (0, 100] | Share of free margin for one signal |
| InpMaxDailyLossPercent | 6 | ≥ 0 | Stop for the day; 0 = off |
| InpMaxDrawdownPercent | 20 | ≥ 0 | Stop the EA from the equity peak; 0 = off |
| InpCloseAllOnMaxDrawdown | true | bool | Close positions when the drawdown stop hits |
| InpResetDrawdownLock | false | bool | Clear a saved drawdown stop on the next start |
| InpSendPushNotifications | false | bool | Push on the drawdown stop |
| InpMaxSpreadPoints | 50 | ≥ 0 | 0 = off. 50 points is 0.50 on a 2-digit gold quote |
| InpUseNewsFilter | false | bool | Manual blackout |
| InpNewsTimes | empty | `yyyy.mm.dd hh:mi; ...` | Event list |
| InpNewsTimeZone | 0 New York | 0..1 | 1 = server time |
| InpNewsBlockMinutes | 30 | ≥ 0 | Minutes before and after |
| InpNewsDeletePendings | true | bool | Delete pendings in a news window |

### Broker and chart

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpDeviationPoints | 30 | ≥ 0 | Slippage for closes |
| InpMaxRetries | 3 | ≥ 0 | Retries on requote, off quotes, timeout, too many requests |
| InpRetryDelayMs | 300 | ≥ 0 | Delay between retries |
| InpDrawObjects | true | bool | Levels, stops, targets |
| InpDrawStructure | true | bool | Swings and BOS/CHoCH |
| InpShowDashboard | true | bool | Panel. Drag the title bar. `[–]` collapses, `[□]` expands, `[Rst]` returns to the top-right |
| InpDashFontSize | 8 | ≥ 6 | Panel font |
| InpDashTransparency | 0 | 0..100 | Darkens the panel. Label objects have no alpha channel |
| InpBuyColor / Sell / SL / TP / background / text | blue, red-orange, red, green, dark, white | colour | Chart colours |
| InpMinTradesForScore | 80 | ≥ 1 | OnTester penalty below this many trades |
| InpMaxDDForScore | 25 | > 0 | OnTester penalty above this equity DD % |

`OnTester` returns `min(profit factor, 10) × recovery factor`. Fewer than 80 trades scales a positive score down. Equity drawdown above 25% scales it down. A losing run stays negative.

### RSI scale-in ladder

This module buys the market as RSI(9) falls through 35, 30, 25, 20 and 10, and sells as it rises through 60, 65, 70, 75 and 90. Default lots are 0.01, 0.03, 0.09, 0.27, 0.81 (weights 1 : 3 : 9 : 27 : 81). Each level fires once per cycle. A cycle re-arms only after RSI has crossed back through 50 and every position on that side is closed.

The breakout module is still forbidden from averaging down. `InpUseRSILadder` (default on) is the switch. `InpUseBreakout` turns the stop-order module off without abandoning a basket that is already open: existing breakout legs keep being managed. On a netting account the ladder will not send a market order while any position or pending exists on the symbol, and a new breakout arm is refused while an RSI basket is open. A netting account cannot hold both.

| Input | Default | Range | Description |
| --- | --- | --- | --- |
| InpUseBreakout | true | bool | Stop-order module |
| InpUseRSILadder | true | bool | RSI scale-in module |
| InpRSIMagic | 20261210 | ≠ breakout magic | Separate magic |
| InpRSITimeframe | current | any TF, 0 in a .set | Timeframe of the ladder RSI |
| InpLadderRSIPeriod | 9 | ≥ 2 | RSI period |
| InpRSIPrice | 1 close | applied price | 1 = `PRICE_CLOSE` |
| InpAttachRSIToChart | true | bool | Same RSI in a subwindow, with a line at each level. Only when the RSI timeframe is the chart timeframe |
| InpRSITriggerMode | 0 bar close | 0..1 | 1 = live RSI after `InpRSIIntrabarConfirmSec` (default 10). Bar close does not repaint |
| InpRSIBuy1On .. Buy5On | true | bool | Each buy level |
| InpRSIBuyLevel1 .. 5 | 35, 30, 25, 20, 10 | 0..100, strictly falling | Cross down to buy |
| InpRSIBuyLot1 .. 5 | 0.01, 0.03, 0.09, 0.27, 0.81 | > 0 if enabled | Fixed lots |
| InpRSISell1On .. Sell5On | true | bool | Each sell level |
| InpRSISellLevel1 .. 5 | 60, 65, 70, 75, 90 | 0..100, strictly rising | Cross up to sell |
| InpRSISellLot1 .. 5 | same as buy | > 0 if enabled | Fixed lots |
| InpRSIBuyReset / SellReset | 50 / 50 | 0..100 | Cycle reset level |
| InpRSILotMode | 0 fixed | 0..1 | 1 = risk-scaled, same 1:3:9:27:81 ratio |
| InpRSIRiskPercent | 3 | (0, max] | Full-ladder loss at the basket stop, % equity, in scaled mode |
| InpRSIMaxRiskPercent | 5 | (0, 100] | Hard cap. A layer past this is skipped and the reason is on the panel |
| InpRSITrendGuard | false | bool | Block buys when M15 EMA and structure are both bearish, and sells when both are bullish |
| InpConflictPolicy | 0 hedge | 0..2 | 0 allow both, 1 block the opposite side, 2 breakout wins (RSI will not open against a working breakout) |
| InpRSISLBars | 20 | ≥ 1 | Closed bars for the basket extreme |
| InpRSISLATR | 1.0 | > 0 | ATR beyond that extreme. Never closer than 1×ATR to the newest fill |
| InpRSITPMode | 0 per layer | 0..1 | 1 = basket: close down to 2/3 at 1R, to 1/3 at 2R, the rest at 3R. No per-layer broker target. 1R stays the dollar risk of the structural stop, including after break-even |
| InpRSITP1 .. 5 | 1, 1, 2, 2, 3 | > 0 | R multiple from that layer's own entry |
| InpRSIUseExit | true | bool | Close a profitable buy basket at `InpRSIExitBuy` (60) and a profitable sell basket at `InpRSIExitSell` (40) |

Spread, the manual news blackout, Friday cutoff, rollover, the daily-loss stop and the drawdown stop apply to both modules. The session filter does not block the RSI ladder. Break-even and the ATR trail use the same trigger, distance and throttle as the breakout module, and they only move the stop toward profit. A new RSI fill is allowed to move the shared stop further away, because that is the basket stop. Invalid level order refuses to start the module.

The panel shows the RSI the EA is actually using, the next level each side, how many levels have fired, basket lots, average entry, stop, floating profit in money and in R, risk used, the cycle, and the last skip. The basket stop, each layer's target, and an arrow at the fill (labelled with the RSI level) are drawn on the chart. Drag the title bar. The position is saved per symbol and breakout magic and restored after a restart or a timeframe change.

## Presets

| File | Use |
| --- | --- |
| `presets/XAUUSD_50k_demo_full_ladder.set` | $50k demo. Fixed lots 0.10–0.90. BALANCED. |
| `presets/XAUUSD_100_live_risk_scaled.set` | About $100. Risk-scaled, 2% target, 5% cap. Expect layer 1 at the symbol minimum (0.01 on Pepperstone XAUUSD) until equity can fund the later weights. |
| `presets/XAUUSD_strict.set` | STRICT filters, layer 5 off, session filter on, 4% daily loss, 12% drawdown stop. |
| `presets/XAUUSD_aggressive.set` | Both sides, no bias, no SMC filters, 12 signals a day, sessions off. Both modules on. |
| `presets/XAUUSD_breakout_only.set` | $50k demo ladder with the RSI module off. |
| `presets/XAUUSD_rsi_ladder_only.set` | RSI module only. Breakout stops are not armed. |
| `presets/XAUUSD_both.set` | Breakout ladder and RSI ladder together. Hedge conflict policy. |

The fixed lot inputs are ignored for sizing when `InpLotMode` is risk-scaled. The weights are always 1, 2, 3, 4, 9. The $100 preset sets the RSI module to risk-scaled as well, so it does not load a 1.21-lot ladder on a $100 account. The other presets leave the RSI lots at 0.01 / 0.03 / 0.09 / 0.27 / 0.81.

## Worked examples (not a backtest)

Assumptions: ATR 3.00, point 0.01, $100 per $1 per 1.00 lot, spread 0.20. Buy level + buffer puts layer 1 at 2652.00. Stop is 1.2×ATR under layer 1.

| Layer | Entry | Lots | Stop | Target | Risk |
| --- | --- | --- | --- | --- | --- |
| L1 | 2652.00 | 0.10 | 2648.40 | 2655.60 (1R) | $36 |
| L2 | 2652.60 | 0.20 | 2648.40 | 2655.60 (1R) | $84 |
| L3 | 2653.20 | 0.30 | 2648.40 | 2659.20 (2R) | $144 |
| L4 | 2653.80 | 0.40 | 2648.40 | 2659.20 (2R) | $216 |
| L5 | 2654.40 | 0.90 | 2648.40 | 2662.80 (3R) | $540 |

R = 3.60. Combined risk $1,020, which is 2.04% of $50,000. The ratio of lots is 1 : 2 : 3 : 4 : 9.

**(a) Price rallies $30 while H1 is still bearish.** FAST bias looks at M15. If M15 has turned up, the buy side is full size and the sell side is the reduced ladder (0.05 / 0.10 / 0.15, about $18 + $42 + $72). The buy stop sits 0.6×ATR (about $1.80) above the ask, capped at the micro-range high, so a $30 rally fills it instead of leaving it behind. The sell stop trails up with the bid and does not stay $30 under the market. The buy fill deletes every sell pending of that signal. Layer 1 can exit at 2655.60, layers 3–4 at 2659.20, layer 5 at 2662.80. If M15 is also bearish, the buy side is the reduced three-layer ladder and the sell side is full size, still close to price.

**(b) Fake-out.** Layer 1 and layer 2 fill, then price returns to 2648.40. Loss is $36 + $84 = $120. The stop-out deletes the unfilled layers. The breakout module does not average down and does not send a market order.

### RSI ladder (the averaging-down exception)

Same assumptions: ATR 3.00, $100 per $1 per 1.00 lot, $50,000. The basket stop is the 20-bar extreme minus 1×ATR, and it is not pulled closer than 1×ATR to the newest fill. R and the target are measured from each layer's own entry to that shared stop. Dollar risk is `lots × distance × 100`.

**(a) Three buy layers, then the targets.** RSI prints 40, then 34, then 29, then 24. Fills: 0.01 at 2650, 0.03 at 2647, 0.09 at 2644. The 20-bar low is 2642, so the basket stop is 2639. The newest fill is 5.00 away, which is more than 1×ATR, so 2639 stands.

| Layer | RSI | Entry | Lots | Stop | Target | Risk |
| --- | --- | --- | --- | --- | --- | --- |
| BL1 | 35 | 2650 | 0.01 | 2639 | 2661 (1R) | $11 |
| BL2 | 30 | 2647 | 0.03 | 2639 | 2655 (1R) | $24 |
| BL3 | 25 | 2644 | 0.09 | 2639 | 2654 (2R) | $45 |

Combined risk $80, which is 0.16% of $50,000. A bounce that reaches each target pays $11 + $24 + $90 = $125. BL1's R is 11, BL2's R is 8, BL3's R is 5, so the 2R target is 2644 + 10.

**(b) All five buy layers, then the basket stop.** RSI falls through 35, 30, 25, 20 and 10 in one sell-off. Fills: 0.01 at 2650, 0.03 at 2646, 0.09 at 2642, 0.27 at 2636, 0.81 at 2620. Lots sum to 1.21. After the last fill the 20-bar low is 2618, so the stop is 2615. The newest fill (2620) is 5.00 away, more than 1×ATR.

| Layer | RSI | Entry | Lots | Stop | Target | Risk at 2615 |
| --- | --- | --- | --- | --- | --- | --- |
| BL1 | 35 | 2650 | 0.01 | 2615 | 2685 (1R) | $35 |
| BL2 | 30 | 2646 | 0.03 | 2615 | 2677 (1R) | $93 |
| BL3 | 25 | 2642 | 0.09 | 2615 | 2696 (2R) | $243 |
| BL4 | 20 | 2636 | 0.27 | 2615 | 2678 (2R) | $567 |
| BL5 | 10 | 2620 | 0.81 | 2615 | 2635 (3R) | $405 |

The stop-out loses $1,343, which is 2.69% of $50,000. That is under the 5% cap ($2,500). A wider stop that would push the basket through 5% is not sent: that layer is skipped and the panel shows the reason. The same 1.21 lots lose about $121 for every $1.00 of adverse movement on this contract. A $10 extension past the stop is about $1,210, which is 2.42% of $50,000 and 1,210% of a $100 account. Do not run the fixed ladder on a small account. Use `RISK_SCALED` or the $100 preset.

**(c) Stale side.** With trailing entry off, or after a gap that leaves a pending more than 1.5×ATR away, that side is deleted and placed again at the fresh level under the same signal id. Each success counts as one of the 6 re-arms and resets the expiry window. A price that did not move at least 0.1×ATR does not cause a delete. Three failed replaces pause that side for one bar.

`SelfTest` also checks the risk-scaled path: $50,000 at 2% with a $4.50 stop per lot produces 0.11, 0.23, 0.35, 0.46, 1.05. A $100 account with a $5 cap and a stop that costs $20 per 0.01 lot is skipped. A $100 account that can afford one 0.01 lot keeps only that lot.

## Backtest and optimization

Use **Every tick based on real ticks**, XAUUSD (or the broker's gold symbol), M5, at least two years. Model "1 minute OHLC" is not a substitute for the decision you will trade.

Split the history. Optimize on the first two thirds, then run the last third once with those inputs and do not change them afterwards. A second untouched window is better than one forward slice of an already-tuned range.

`OnTester` is there so the optimizer can rank runs. It is not a forecast.

Safer inputs to optimize, one group at a time, with a trade count high enough that 80 trades is not the whole sample:

- `InpSL_ATR_Multiplier` (0.8–2.0, step 0.2)
- `InpLayerStepATR` (0.1–0.4, step 0.1)
- `InpTrailATRMultiplier` (0.6–1.6, step 0.2)
- `InpBE_TriggerR` (0.8–1.5, step 0.1)
- `InpLevelMode` (the five modes, not a numeric sweep)
- `InpPreset` (the three presets)

Leave magic, lot weights, the risk cap, the daily-loss stop and the drawdown stop fixed. Do not optimize `InpLot1`..`InpLot5` on a risk-scaled account; the weights are the point of that mode. A result with fewer than 80 trades or an equity drawdown above 25% is penalised by `OnTester` and should be discarded even if the profit factor looks large.

Run the comparison three times and read the Experts log by magic, because one report mixes both modules:

1. `presets/XAUUSD_breakout_only.set` — magic 20261209 only.
2. `presets/XAUUSD_rsi_ladder_only.set` — magic 20261210 only.
3. `presets/XAUUSD_both.set` — count `ARMED` / `FILL` / `OCO` for the breakout and `RSI FILL` for the ladder separately.

The RSI path needs a move that actually crosses 35 or 60. A flat sample can pass `SelfTest` and still print no RSI fills. That is a property of the data, not a disabled module. Confirm `RSI ladder ON` in the startup lines.

## Side-by-side test against SMC_StopLayer_EA

Same symbol, same dates, same deposit, same "every tick based on real ticks" model, each EA on its own tester run (they must not share a chart in the comparison). Use each EA's default preset. Record:

| Metric | Why |
| --- | --- |
| Trades per day | This EA should take several XAUUSD M5 setups a day. StopLayer was the sparse one. |
| Average distance of pending orders from price, in $ and in ATR | This is the StopLayer failure mode. Stops should stay near 0.6×ATR, not tens of dollars away. |
| Fill rate | Filled layers / placed layers. |
| Win rate | Closed deals, not pending orders. |
| Average R | Result of each signal divided by that signal's initial R. |
| Profit factor | Gross profit / gross loss. |
| Max equity drawdown | Percent and money. |

Also count, from the Experts log, how often a buy stop was absent while price rallied and H1 was bearish. That count should be zero here when bias is FAST or NONE, and should be the reduced ladder (not an empty side) when M15 agrees with the bearish H1.

## Demo forward test (4–8 weeks)

Run the $50k preset on a Pepperstone demo, XAUUSD M5, Algo Trading on. Once a week write down:

1. Startup line shows `SelfTest PASS`, GMT offset +2 or +3, and the lot ladder you loaded.
2. Both a buy stop and a sell stop exist most of the London and New York sessions, unless a side was blocked for a reason printed on the dashboard.
3. Pending distance stays well under 1.5×ATR. Screenshot one rally of $10 or more and confirm the buy stop moved with it.
4. A fill prints `OCO` and the other side's pendings disappear.
5. Lots on a fixed ladder are exactly the inputs, smallest on layer 1. A risk-scaled test account shows non-decreasing lots.
6. Spread above the cap, a news window, and the Friday cutoff each leave a skip reason and do not send.
7. Restart the terminal once with orders still working. The same signal ids come back and no second ladder appears.
8. Daily loss stop deletes pendings and does not arm again until the next server day. Do not force a drawdown stop on purpose with size you cannot afford; if it trips, confirm the alert and that new orders stop.
9. No order with another EA's magic is modified.
10. At the end of the window, compare the table in the previous section with a StopLayer demo over the same days.

Stop the test if live lots do not match the log, if a pending sits more than 1.5×ATR away for more than one bar while trailing entry is on, or if `SelfTest` ever prints FAIL.

## Verification already done

MetaEditor compiled `SMC_AdaptiveBreakout_EA.mq5` version 1.11 with **0 errors and 0 warnings**. Version 1.11 keeps basket R on the structural stop, closes a basket stage only after every open layer is reduced, arms a closed-bar cross only when the RSI bar changes, and refuses a second symbol position on a netting account.

A synthetic custom symbol (`XAUSIM`, M5, 15 Jan 2026–31 Mar 2026, 1-minute OHLC, $50,000) is a mechanics check only. The balance is not a performance number and the symbol is not Pepperstone.

- `SelfTest PASS` on every run below, including the RSI ordering, jump, 1:3:9:27:81 and basket SL/TP checks.
- Breakout module only (`InpUseRSILadder=false`): same path as the earlier default run. 743 arms, 1,410 fills, 328 OCO cancels, final balance 138,366.45. No `RSI FILL` lines. The balance is not a performance number.
- RSI module only (`InpUseBreakout=false`): startup warning printed 1.21 lots per side and 121.00 per 1.0 move. 279 `RSI FILL` lines, lots 0.01 / 0.03 / 0.09 / 0.27 / 0.81, including full five-layer baskets. Layer 5 targets are 3R from that layer's own entry. Cycles reset and the same level fires again only after the reset. Final balance 39,986.53. No breakout arms.
- Both modules on: 742 arms, 328 OCO cancels, 743 `RSI FILL` lines, final balance 109,953.41. The RSI-only run filled less often because it hit the 20% drawdown stop on 13 Feb 2026 and stopped opening. Hedge mode let both modules hold a position at once. The balance is not a performance number.
- Trailing entry off, max distance 0.8 ATR, expiry 48 bars: re-arm logged repeatedly under the same signal id, and it stopped at the cap rather than looping every tick.
- $100, risk-scaled, 2% target, 5% cap: each arm was a single 0.01 lot. The minimum lot did not get inverted into a large first layer.
- AGGRESSIVE and STRICT presets both completed and passed the self-test.

Not verified on a live Pepperstone feed: restart recovery with the terminal fully closed, real-tick slippage, broker expiry flags, and partial fills. The code paths exist; the synthetic tester did not exercise a process restart.

## Review fixes

A read-only review of this EA produced the following, and each one is fixed in this version:

- A failed cancel or close is not stored as a finished signal. A live ticket whose saved state says cancelled is put back to armed or active.
- `OnTradeTransaction` only queues the deal. The queue is processed from `OnTick` and `OnTimer`. A deal that cannot be selected yet is retried.
- Re-arm deletes the old tickets first and does not update the stored price unless the new ladder is accepted. A failed place does not consume a new signal id.
- The trail cannot be pushed through the breakout level by the stops or freeze distance.
- Outer layers are not moved away from price when ATR rises. A rejected stop modify does not delete the pending entry, and break-even is recorded only after the modify succeeds.
- The breakout-candle check uses the range that excludes the bar which just closed.
- A netting account cannot arm the opposite side while one side is working. Pending margin is reserved before the next ladder is sized.
- An auto GMT offset outside −12..+14 hours falls back to the manual offset.
- `MARKET_CLOSED` pauses new orders for one hour.
- BOS/CHoCH lookback counts the requested number of closed bars. Session clock strings that are not `HH:MM` fail `OnInit`.

## Risks and limitations

This is a breakout ladder. Gold can run through every layer and then reverse through the shared stop. The combined risk of the default $50k ladder in the example above is about 2% only when the stop is near 1.2×ATR and the tick value matches the assumption. A wider spread, a larger ATR, or a different contract size changes the dollar risk. Read the startup line `$ per 1.0 move` on your symbol before leaving it running.

Break-even is not safe for the outer layers. Layer 5 can be stopped at layer 1's entry and still lose the distance between them.

The fixed breakout ladder does not shrink when equity falls. Use risk-scaled mode, or lower the lots, after a drawdown. The breakout module does not add to a loser.

The RSI module does. Fixed mode is 1.21 lots on each side. On XAUUSD that is about $121 per $1 of adverse movement, and a trend can fill every level before the basket stop. The 5% cap skips a layer that would take the side through that line, but the layers already filled stay open. Losses count toward the same daily-loss and drawdown stops as the breakout. Turn `InpUseRSILadder` off if you do not want this. Do not point the fixed ladder at a $100 account.

The daily-loss and drawdown stops use whole-account equity. Another EA's loss can halt this one.

Sessions, news and the Friday cutoff are filters, not a data feed. The news list is whatever you type. It does not move if DST changes while the EA is running; reload the EA after a DST change if you use that list.

Structure does not repaint. The micro-range high and low do include the forming bar, so a level can widen during the bar and then shrink when that bar falls out of the window. Trailing entry is not allowed to follow a level away from price.

`MaxSpreadPoints = 50` assumes a point of 0.01. On a 3-digit gold symbol that cap is 0.050. Set the points to match `SYMBOL_POINT`.

The synthetic test does not predict live fill rate, slippage, or profit.

## v2 ideas

- A news calendar API instead of the manual list.
- One EA process scanning several symbols, each with its own magic and risk budget.
- An equity-curve filter that stops arming after a run of losing signals without waiting for the drawdown stop.
- Telegram alerts for fills, OCO, the daily-loss stop and the drawdown stop. Push notifications already exist for the drawdown stop.

## Licence of the numbers

Nothing in this folder is a promise of return. Past tester output, including the synthetic run above, is not a track record.
