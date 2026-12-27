# v1.30 dynamic reversal exit

## Problem statement

Version 1.30 banks a reversal only when a 5-minute candle closes and the open profit is still inside 17–25 pips. On 8 December 2026 the live XAUUSD M5 buy (magic 20261211, entries 0.10 at 3785.32 and 0.20 at 3786.33) reached about +$100 near 3789.30, about 40 pips on layer 1, then reversed to −$23.80 by 09:12 while the 1R target at 3791.35 was still open. The higher-timeframe panel stayed bullish the whole time. The profitable turn happened inside the open candle and after profit had left the 17–25 band, so the current rule would have held the loser. The trader runs this unattended and needs the EA to make that decision from price and volatility. The same afternoon, version 1.20 filled signals S0001 through S0008 and then placed nothing else. `InpMaxSignalsPerDay` defaults to 8 and counts closed signals until broker midnight, so the selloff after 10:54 broker time was not traded.

## Solution

Replace the v1.30 closed-candle band with one live rule. After layer 1 has reached 17 pips in favor, remember the best price. On every tick, close the whole signal when price gives back half of the current M5 ATR from that best price, clamped to 10–25 pips. On a normal gold day (ATR near $3.00, one pip = $0.10) the giveback is 15 pips, so a best price of 3789.30 closes near 3787.80, about +$55 on this basket. A new best price in favor updates the memory and leaves the 1R, 2R, and 3R targets in place. If the next two M5 candles both close without a better price, close on the first tick after that, so a tight range is banked too. Open profit may be above 25 pips, below 17 pips, or negative when the close fires. After a successful close the signal is finished and the next breakout can arm at any hour. `InpMaxSignalsPerDay` defaults to 0, which turns the daily count off. The 2% daily-loss pause and the 6% drawdown stop stay.

## User stories

As a trader away from the screen, I can have a filled breakout that has reached 17 pips close when price gives back a volatility-sized distance, so a quick reversal is banked while it is still green.

As a trader, I can have a trade that keeps making new favorable prices stay on its 1R target, so touching 17 pips does not cut a push that is still going.

As a trader, I can have a chop that never pulls back the full giveback close after two quiet M5 candles, so a range does not sit until 1R.

As a trader, I can have the basket closed and that signal finished, so the next breakout of the same kind can arm.

As a trader leaving the terminal on, I can have a ninth signal arm after eight have already filled, so the bot does not sit idle until broker midnight.

## Implementation decisions

Edit only `latest/SMC_AdaptiveBreakout_EA_v130/`. Leave version 1.11 and version 1.20 untouched.

The decision is two pure functions in `AB_Utils.mqh`, called without MetaTrader so `AB_Tests.mqh` can cover them. Remove `AB_ReversalScalpExit`. The closed-candle path in `CABTradeManager::Manage` (the `m_lastScalpBar` block) comes out.

`AB_ReversalGivebackPips(atr, pipSize, atrFraction, minPips, maxPips)` returns 0 when `pipSize <= 0`, `minPips <= 0`, or `maxPips < minPips`. The caller skips the exit on 0. When `atr <= 0` or `atrFraction <= 0`, it returns 15 clamped into `[minPips, maxPips]` (15 on the default clamp). Otherwise it returns `atrFraction * atr / pipSize` clamped into that same range.

`AB_DynamicReversalExit` returns 0 to hold, 1 for a giveback close, and 2 for a stall close. It holds when `dir == 0`, `pipSize <= 0`, `l1Entry <= 0`, `extreme <= 0`, `armPips <= 0`, or `givebackPips <= 0`. Favorable distance is `(extreme - l1Entry) * dir / pipSize`. Below `armPips` it holds. Giveback distance is `(extreme - px) * dir / pipSize`. Distance at or beyond `givebackPips` returns 1. A buy passes the bid as `px`. A sell passes the ask. The stall uses the open time of the trade-timeframe candle that last improved `extreme`. The preset timeframe is M5. It returns 2 when `(barTime - extremeBar) / PeriodSeconds(tf) >= stallBars + 1`. With `stallBars = 2`, a best price made on the 09:00 candle closes at 09:15 if 09:05 and 09:10 both failed to improve it. The exit uses `SABLeg.extreme` from the live bid or ask. It does not copy the chandelier trail's lookback high into that field. A new best price sets `extremeBar` to the current candle and the count starts over.

`SABLeg.extreme` remains the best favorable price. Add `SABLeg.extremeBar` and persist it beside the existing `EX` global variable as `EXB`, including in `AB_DeleteLegState`. `ManageFilled` already moves `extreme` to a better bid or ask before any stop logic. Immediately after that update, if the best price changed, set `extremeBar` to the current bar open and call `AB_SaveLeg`. Today `AB_SaveLeg` runs only when a stop moves, so a peak would be lost on a terminal restart. Saving on a new extreme fixes that. If a restart finds `extreme > 0` and `extremeBar == 0`, set `extremeBar` to the current bar before judging, so the stall cannot fire from a missing clock. If `extreme` is also missing, the first tick seeds it from the current bid or ask. A restart cannot invent a peak from before it attached.

The close uses the existing time-stop sequence: delete the leg's pending orders, close its positions with comment `reversal scalp`, and call `Finish` only when both are gone. A rejected close leaves the leg open and the next tick tries again. The log line includes the signal id, direction, open pips, the giveback in pips, and whether the reason was giveback or stall.

Inputs in `SMC_AdaptiveBreakout_EA.mq5`, wired through `SABTradeConfig`:

- `InpMaxSignalsPerDay` defaults to 0. The panel prints `Signals : N / off` when the cap is off. The existing `CanArm` check already ignores a cap of 0.
- `InpUseReversalTP` stays, default true.
- `InpReversalTPMinPips` stays as the arm threshold, default 17.
- Remove `InpReversalTPMaxPips`, `InpReversalRangeBars`, and `InpReversalRangeATR`.
- Add `InpReversalGivebackATR` default 0.50, `InpReversalGivebackMinPips` default 10, `InpReversalGivebackMaxPips` default 25, and `InpReversalStallBars` default 2.

`ValidateInputs` requires, when the exit is on, arm pips > 0, giveback ATR > 0, `0 < min <= max`, and stall bars >= 1. The same values go into `presets/XAUUSD_50k_reversal_tp.set`. `README.md` describes this rule in place of the 17–25 closed-candle band, including the worked example of 3789.30 closing near 3787.80, and still warns not to run v1.30 on a symbol that already has magic 20261209 or 20261211.

A fixed 15-pip giveback was rejected because a quiet session and a news spike would share one distance. Following the higher-timeframe bias label was rejected because that label stayed bullish through the loss this rule is meant to catch.

## Testing decisions

`AB_RunSelfTests` asserts the pure functions:

- ATR $3.00 and pip $0.10 returns 15 pips. ATR $1.50 clamps to 10. ATR $8.00 clamps to 25. ATR 0 returns 15. Pip size 0 returns 0.
- A buy with giveback threshold 15, a 40-pip extreme, and a 16-pip drop returns 1 (open profit 24 pips). The same extreme with a 10-pip drop returns 0 (open profit 30 pips, still short of the giveback).
- A buy with a 50-pip extreme and a 16-pip drop returns 1 while open profit is 34 pips, above the old 25-pip ceiling.
- An extreme of 16 pips returns 0 even if price falls to the entry.
- A 30-pip extreme and a 16-pip drop returns 1 with open profit 14. A 20-pip extreme and a 25-pip drop returns 1 with open profit −5.
- The sell mirror of the 40-pip extreme and 16-pip drop returns 1.
- With the giveback not yet hit, `barTime` three M5 periods after `extremeBar` returns 2. `barTime` two M5 periods after `extremeBar` (one closed candle) returns 0. `extremeBar` equal to the current candle returns 0.
- `extremeBar == 0` does not stall.

Compile `SMC_AdaptiveBreakout_EA.mq5` with Pepperstone MetaEditor until the log reports 0 errors and 0 warnings. Remove the compile batch, log, and ex5 afterward.

## Out of scope

Version 1.11 and version 1.20 are not edited. Open tickets on magic 20261211 are not adopted or closed by v1.30. The 1R, 2R, and 3R targets, lot ladder, 2% daily-loss pause, 6% drawdown stop, and bias block stay as they are. The daily signal cap is removed in this edition. Version 1.20 keeps its cap of 8. The exit does not wait for M15, H1, or H4 to flip. The deeper-layer cancel race and duplicate same-direction entries are not part of this change.
