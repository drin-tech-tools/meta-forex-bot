# SMC Adaptive Breakout EA 1.30

This is a separate copy of version 1.20. Versions 1.11 and 1.20 are unchanged. Do not run this edition on a symbol that already has 1.11 (magic `20261209`) or 1.20 (magic `20261211`). This edition uses magic `20261213`.

## What is different

The unattended limits from 1.20 stay: layers 1–3 only, 1% cap, 2% daily loss that closes open trades, 6% drawdown stop, RSI ladder off, counter-bias blocked.

Two changes are for leaving it on:

- There is no daily signal count. Version 1.20 stops after 8 filled signals and stays idle until broker midnight. This edition arms the next breakout after a trade finishes, including through the evening. The 2% daily-loss pause and the 6% drawdown stop still apply. The market close and the Friday cut-off still apply.
- After layer 1 has reached 17 pips, the EA remembers the best price and checks every tick. The giveback is half the current M5 ATR, clamped to 10–25 pips. On a normal gold day that is 15 pips ($1.50). A new high in your favor keeps the 1R target. A giveback from the best price closes the whole signal immediately, even when open profit is past 25 pips or has already fallen through 17. If the next two M5 candles both close without a better price, it banks on the next tick. On the 8 December buy, a best price near 3789.30 would have closed near 3787.80, about +$55. On XAUUSD one pip is 0.10.

## Install

1. In MetaTrader 5 choose **File → Open Data Folder**.
2. Copy this folder to `MQL5/Experts/SMC_AdaptiveBreakout_EA_v130/`.
3. Open `SMC_AdaptiveBreakout_EA.mq5` in MetaEditor and press **F7**. The compile must report 0 errors and 0 warnings.
4. Remove 1.20 from the XAUUSD chart. Delete 1.20's pending orders if you do not want those to fill. Open 1.20 positions keep their own stops and targets.
5. Attach 1.30 to an **XAUUSD M5** chart. Tick **Allow Algo Trading**. The defaults already match `presets/XAUUSD_50k_reversal_tp.set`. The panel line `Signals : N / off` means the daily count is not limiting new trades.
