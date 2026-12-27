# SMC Adaptive Breakout EA 1.20 (unattended)

This is a separate copy of version 1.11 for leaving on a demo chart. Version 1.11 is unchanged and still uses magic `20261209`. Do not run both on the same symbol. They would both trade XAUUSD, and this edition will not manage the other edition's tickets.

## What is different

- Layers 4 and 5 are off. The ladder is 0.10 / 0.20 / 0.30.
- One signal is capped at 1% of equity (about $500 on a $50,000 account).
- The daily loss stop is 2%. When it is hit, open positions are closed and pending orders are deleted (`InpClosePositionsOnDailyLoss`, default on).
- The drawdown stop is 6%.
- The RSI scale-in ladder is off. Its magic, if turned back on, is `20261212`.
- A counter-bias side is blocked. The balanced preset in this copy does that even when custom filters are off.
- Breakout magic is `20261211`.

A failed breakout can still lose about 1% of the account. That is the cap, not a promise of profit.

## Install

1. In MetaTrader 5 choose **File → Open Data Folder**.
2. Copy this folder to `MQL5/Experts/SMC_AdaptiveBreakout_EA_v120/`. The `.mq5` and every `AB_*.mqh` stay together.
3. Open `SMC_AdaptiveBreakout_EA.mq5` in MetaEditor and press **F7**. The compile must report 0 errors and 0 warnings. The Experts log on attach must include `SelfTest` with no `FAIL` line.
4. Attach it to its own **XAUUSD M5** chart. On the Common tab, tick **Allow Algo Trading**.
5. Optional: on the Inputs tab, load `presets/XAUUSD_50k_unattended.set`. The defaults already match that file.
6. Leave the toolbar **Algo Trading** button green. Remove version 1.11 from this symbol first, and delete its pending orders, or the old size can still fill.
