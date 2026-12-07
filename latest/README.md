# SMC_KillZone_EA — ICT / Smart Money Concepts kill zone EA for MetaTrader 5

An MQL5 Expert Advisor that trades ICT/SMC setups inside the Asia, London and New York kill zones:
**liquidity sweep → CHoCH/BOS → fresh FVG or order block**. Each setup places up to three layered
orders (0.01 / 0.03 / 0.09) that share one stop loss. Their combined risk is capped for a $100 account.
Profit is taken in parts at 1R / 2R / 3R, the stop moves to breakeven after TP1, and an ATR trailing stop follows.

> **Risk warning.** This is educational software. No strategy is guaranteed to be profitable, and
> gold on a $100 account with layered entries is high risk. Forward-test on a demo account for at least
> 4–8 weeks before risking real money.

---

## 1. Spec restated

| Area | What the EA does |
|---|---|
| Kill zones | Asia 20:00–00:00, London 02:00–05:00, New York 07:00–10:00 (**New York time**). Each has an on/off toggle and editable `HH:MM` start/end. New York time is converted to server time with US DST rules (2nd Sunday of March → 1st Sunday of November). New **entries** happen only inside an enabled kill zone. **Management** of open trades runs 24/5. Pending orders are deleted when the kill zone ends (toggle). |
| Session levels | The high and low of every kill zone session are tracked and drawn. The last completed range is extended to the right as a dotted liquidity line; the Asia H/L is the main one. |
| Structure | Fractal pivots with `SwingLength` bars on each side, on closed bars only. Swings are labelled HH/LH/HL/LL against the previous swing of the same type. Trend: HH+HL = bullish, LH+LL = bearish, otherwise unchanged. BOS/CHoCH can also flip it. The same engine runs on the HTF (default H1) as a bias filter. |
| BOS | A candle closes beyond the latest swing in the trend direction (wick break if `BOS_ConfirmByClose=false`). A line and a "BOS" label are drawn. |
| CHoCH | In a bearish trend, a close above the latest lower high (bullish CHoCH). In a bullish trend, a close below the latest higher low (bearish CHoCH). The trend flips, and a dashed line plus a "CHoCH" label are drawn. |
| Liquidity | Pools are swing highs/lows, equal highs/lows (within `EqualLevelTolerancePoints`), previous day H/L and the Asia H/L. A **sweep** is a wick through a level with a close back inside it. A sweep stays valid for `SweepValidityBars` bars and is marked with an arrow and a "SWEEP" label. |
| FVG | Bullish when `low[i] > high[i+2]`, bearish when `high[i] < low[i+2]` (series indexing, i = newest candle). Minimum size is `max(MinFVGSizePoints, MinFVG_ATR_Multiple × ATR14)`. States: fresh → partial (wick inside) → mitigated (wick to the far side, then greyed out). |
| Order blocks | The last opposite-colour candle at the origin of the impulse that made a BOS/CHoCH. The zone is the candle's high–low (or body only). With `OB_RequireFVG`, the impulse must also leave an FVG. An OB is invalidated when price **closes** through its far side. |
| Entry model | Kill zone + HTF bias + sweep + CHoCH/BOS + fresh FVG/OB in the leg (each toggleable). Modes: MARKET, LIMIT (default), STOP, or BOTH (OCO). |
| Layers | L1 at the near edge (first touch), L2 at 50% (consequent encroachment), L3 at the far edge. All layers share one SL beyond the zone (or the sweep wick) plus a buffer. |
| Risk cap | The total loss of **all layers together** if the SL is hit must be ≤ `MaxRiskPercentPerSetup` (5%) of equity. The largest layers are dropped first. If even the smallest layer alone exceeds the cap, the setup is skipped and the reason is logged. Free margin is checked with `OrderCalcMargin()` for the group and again before every order. |
| Targets | R = |average entry − SL|. PARTIALS: 33% at 1R, 33% at 2R, the rest at 3R (broker-side TP). If the filled volume cannot be split into lots of at least the broker minimum, whole layers are assigned instead: lowest layer → 1R, next → 2R, the rest → 3R. SINGLE_TP: one target at 1R/2R/3R. |
| Stops | Breakeven + offset after TP1. Trailing modes: NONE / FIXED_POINTS / ATR (default 1×ATR14) / SWING, starting at `TrailStartR`. The SL only moves in the profitable direction, and stops/freeze levels are respected. |
| Protection | 5% max risk per setup; 10% daily loss pauses the EA until the next server day; 30% drawdown from peak equity stops the EA (state saved; it can close all positions and raises an alert). Also: spread filter, max open positions, max setups per kill zone (1) and per day (3), a Friday cut-off and pre-weekend pending clean-up, and a manual news-time blackout. |
| Visuals | Kill zone shading, session H/L lines, swing labels, BOS/CHoCH lines, sweep arrows, FVG and OB rectangles, planned entry/SL/1R/2R/3R lines, and a dashboard. All object names start with `SMCKZ_` and are removed in `OnDeinit`. |

### Assumptions (safest sensible defaults, all configurable)

1. **Server time zone.** The live EA measures `TimeTradeServer() − TimeGMT()`. `TimeGMT()` is not reliable in the Strategy Tester, so the tester **always** uses `ServerGMTOffsetManual` (default 2), plus 1 hour during US DST when `ServerFollowsUSDST=true`. That matches Pepperstone's GMT+2/+3 New-York-close servers. Set `UseManualOffset=true` to force the manual value live too.
2. **Trend bootstrap.** When the trend is still undefined, the first close beyond a swing is labelled **BOS** and sets the trend.
3. **One break per swing.** Each swing can be broken once; only the latest swing high/low is tested.
4. **Sweep validity.** One sweep can trigger only one setup; it is consumed when orders are placed.
5. **STOP and MARKET modes** put all layers at the same price (the breakout price or the market). Layer prices inside a zone only apply to LIMIT entries.
6. **Invalid layer prices are skipped, not converted to market orders.** Example: price already inside the zone, so a buy limit would sit above Ask.
7. **After TP1, unfilled layers are cancelled.** No averaging in after profit has been taken. Entry and R are then frozen for TP2/TP3/BE/trailing.
8. **BOTH mode** sizes each group separately under the cap. Only one group should fill (OCO). The worst case is logged.
9. **Drawdown** is measured from the **peak equity** (high-water mark) and persisted in terminal global variables. The drawdown stop needs `ResetDrawdownLock=true` to clear.
10. **Daily loss** uses equity (floating P/L counts) against equity at the first tick of the server day.
11. **News times** are typed manually (`yyyy.mm.dd hh:mi;…`), in New York time by default. The MT5 economic calendar does not work in the tester.
12. **Hedging account recommended.** On netting accounts layers merge into one position. The EA warns at start-up and runs only one setup at a time there.
13. Max open positions counts **open positions** only. Pending layers that would push past it are trimmed (largest first).

---

## 2. Architecture

```mermaid
flowchart LR
  subgraph Bar["Once per new closed entry-TF bar"]
    S[Sessions<br/>kill zone H/L] --> L[Liquidity<br/>sweeps]
    L --> Z[Zones<br/>FVG states + new FVG]
    Z --> M[Structure<br/>swings, BOS, CHoCH]
    M -- new swing --> L
    M -- BOS/CHoCH --> OB[Zones<br/>order block]
    OB --> SG[Signal<br/>sweep + break + zone]
    SG --> R[RiskManager<br/>layer sizing, cap, margin]
    R --> T[TradeManager<br/>place orders]
  end
  subgraph Tick["Every tick (24/5)"]
    RP[RiskManager<br/>daily loss / drawdown] --> TM[TradeManager<br/>OCO, expiry, TP1/TP2/TP3,<br/>breakeven, trailing]
    TM --> D[Dashboard]
  end
  H[HTF Structure<br/>per new H1 bar] -.bias.-> SG
```

* **Bar pipeline (closed bars only).** `ProcessEntryBar(r, k)` treats `r[k]` as the newest closed bar. The same function runs the live bar (`k = 1`) and the start-up history rebuild (`k` walks from old to new), so the backtest, the live run and the rebuilt state all agree. Nothing newer than `r[k]` is read: no repainting and no look-ahead.
* **Order of operations per bar.** Sessions, then sweeps (against pools that existed **before** the bar), then FVG/OB mitigation and new FVGs, then structure. New swings become pools afterwards. A break builds the OB, and only when live does the signal engine run.
* **Tick pipeline.** Account protection runs first, then pending clean-up (kill zone end, weekend, news, limits), then trade management of every setup, then new HTF and entry bars, then the dashboard (throttled to 2 updates per second).
* **State persistence.** Orders carry the comment `SKZ<setupId>_L<layer><group>`. On restart the EA rebuilds setups from open positions and orders by magic and symbol. Initial SL, TP1/TP2 flags, frozen entry/R and the split mode live in terminal global variables. Today's setup count is rebuilt from order history. Zones and structure are rebuilt from `HistoryBars` bars.

### Files and exact install paths

| Repository file | Copy to (MT5 data folder) |
|---|---|
| `latest/MQL5/Experts/SMC_KillZone_EA.mq5` | `MQL5/Experts/SMC_KillZone_EA.mq5` |
| `latest/MQL5/Include/SMC_KillZone/Common.mqh` | `MQL5/Include/SMC_KillZone/Common.mqh` |
| `latest/MQL5/Include/SMC_KillZone/Sessions.mqh` | `MQL5/Include/SMC_KillZone/Sessions.mqh` |
| `latest/MQL5/Include/SMC_KillZone/Structure.mqh` | `MQL5/Include/SMC_KillZone/Structure.mqh` |
| `latest/MQL5/Include/SMC_KillZone/Liquidity.mqh` | `MQL5/Include/SMC_KillZone/Liquidity.mqh` |
| `latest/MQL5/Include/SMC_KillZone/Zones.mqh` | `MQL5/Include/SMC_KillZone/Zones.mqh` |
| `latest/MQL5/Include/SMC_KillZone/Signal.mqh` | `MQL5/Include/SMC_KillZone/Signal.mqh` |
| `latest/MQL5/Include/SMC_KillZone/RiskManager.mqh` | `MQL5/Include/SMC_KillZone/RiskManager.mqh` |
| `latest/MQL5/Include/SMC_KillZone/TradeManager.mqh` | `MQL5/Include/SMC_KillZone/TradeManager.mqh` |
| `latest/MQL5/Include/SMC_KillZone/Dashboard.mqh` | `MQL5/Include/SMC_KillZone/Dashboard.mqh` |

The `latest/MQL5` folder mirrors the terminal's `MQL5` folder, so you can copy it over the terminal's `MQL5` folder in one step.

---

## 3. Installation

1. In MT5: **File → Open Data Folder**, then open the `MQL5` folder.
2. Copy `SMC_KillZone_EA.mq5` into `MQL5/Experts/`.
3. Copy the whole `SMC_KillZone` folder (9 `.mqh` files) into `MQL5/Include/`, giving `MQL5/Include/SMC_KillZone/`.
4. Open **MetaEditor** (F4), open `Experts/SMC_KillZone_EA.mq5`, and press **F7**. The Errors tab should show `0 errors, 0 warnings`.
5. In MT5: Navigator (Ctrl+N) → Expert Advisors → right-click → **Refresh**.
6. Open an **XAUUSD M5** chart (or EURUSD, GBPUSD, …) and drag the EA onto it.
   * **Common** tab: tick **Allow Algo Trading**.
   * **Inputs** tab: check `MagicNumber` (it must be unique per chart) and the risk settings.
7. **Tools → Options → Expert Advisors**: tick **Allow algorithmic trading**.
8. The toolbar **Algo Trading** button must be green. The dashboard appears top-right, and the Experts tab prints a start-up summary with the server offset, the kill zones in server time, and the lot and risk settings.

---

## 4. Input parameters

| Name | Default | Description |
|---|---|---|
| **Identification** |||
| `InpMagic` | 26120701 | Magic number. The EA only manages orders and positions with this magic **and** this symbol. |
| `InpVerbose` | true | Logs why setups were skipped. |
| **Timeframes** |||
| `InpEntryTF` | M5 | Entry timeframe: structure, sweeps, FVG/OB. |
| `InpUseHTFBias` | true | Only trade in the HTF structure direction. |
| `InpHTFTimeframe` | H1 | HTF bias timeframe (must be ≥ the entry TF). |
| `InpHistoryBars` | 1500 | Entry-TF bars scanned at start-up to rebuild state. |
| `InpHTFHistoryBars` | 600 | HTF bars scanned at start-up. |
| **Kill zones (NY time)** |||
| `InpUseKillZones` | true | Entries only inside an enabled kill zone. |
| `InpAsiaEnabled` / `InpAsiaStart` / `InpAsiaEnd` | true / 20:00 / 00:00 | Asia kill zone. |
| `InpLondonEnabled` / `InpLondonStart` / `InpLondonEnd` | true / 02:00 / 05:00 | London kill zone. |
| `InpNYEnabled` / `InpNYStart` / `InpNYEnd` | true / 07:00 / 10:00 | New York kill zone. |
| `InpClosePendingsAtKZEnd` | true | Delete unfilled pendings when the kill zone ends. |
| **Server time** |||
| `InpUseManualOffset` | false | Force the manual offset live (the tester always uses it). |
| `InpServerGMTOffsetManual` | 2 | Server GMT offset in winter/standard time. |
| `InpServerFollowsUSDST` | true | Server adds +1h during US DST (Pepperstone GMT+2/+3). |
| **Market structure** |||
| `InpSwingLength` | 3 | Pivot bars on each side (1–20). |
| `InpBOS_ConfirmByClose` | true | Breaks need a candle close (false = a wick is enough). |
| `InpDrawSwingLabels` | true | Draw HH/HL/LH/LL and BOS/CHoCH lines. |
| **Liquidity** |||
| `InpUseSwingLiquidity` | true | Swing highs/lows are pools. |
| `InpUseEqualLevels` | true | Equal highs/lows are pools. |
| `InpEqualLevelTolerancePoints` | 30 | "Equal" tolerance in points (gold: 30 = $0.30; EURUSD: 30 = 3 pips; tune per symbol). |
| `InpUsePrevDayHL` | true | Previous day high/low are pools. |
| `InpUseAsiaHL` | true | Asia session high/low are pools. |
| `InpRequireSweep` | true | A setup needs a sweep first. |
| `InpSweepValidityBars` | 20 | A sweep pairs with a CHoCH/BOS within this many bars. |
| **FVG & OB** |||
| `InpMinFVGSizePoints` | 0 | Minimum FVG size in points (0 = off). |
| `InpMinFVG_ATR_Multiple` | 0.3 | Minimum FVG size as an ATR14 multiple (0 = off). The larger of the two filters applies. |
| `InpMaxStoredZones` | 30 | Max FVGs and max OBs kept (oldest removed). |
| `InpOB_BodyOnly` | false | OB zone = body instead of the full range. |
| `InpOB_RequireFVG` | true | OB valid only if its impulse left an FVG. |
| `InpOB_LookbackBars` | 10 | Bars searched for the last opposite candle. |
| **Entry model** |||
| `InpEntryMode` | LIMIT | MARKET / LIMIT / STOP / BOTH (OCO). |
| `InpEntryZone` | FVG then OB | Zone preference: FVG→OB, OB→FVG, FVG only, OB only. |
| `InpRequireFreshZone` | true | Zone must be untouched since it formed. |
| `InpRequireZoneForMarketStop` | true | MARKET/STOP also need an FVG/OB (LIMIT/BOTH always do). |
| `InpAllowCHoCH` / `InpAllowBOS` | true / true | Which breaks may trigger entries. |
| `InpAllowBuys` / `InpAllowSells` | true / true | Direction switches. |
| `InpStopEntryBufferPoints` | 10 | STOP mode: distance beyond the break candle's high/low. |
| `InpPendingExpiryBars` | 24 | Pendings expire after N entry bars (0 = off). Broker expiry is used when supported, plus the EA deletes them itself. |
| `InpMaxTradesPerKillZone` | 1 | Max setups per kill zone session. |
| `InpMaxTradesPerDay` | 3 | Max setups per server day. |
| **Stop loss** |||
| `InpSLAnchor` | Zone | SL beyond the zone, the sweep wick, or whichever is farther. |
| `InpSLBufferMode` | ATR | Buffer type: points or ATR multiple. |
| `InpSL_BufferPoints` | 50 | Buffer in points (POINTS mode). |
| `InpSL_BufferATR` | 0.25 | Buffer as an ATR14 multiple (ATR mode). Sells also add the spread. |
| **Layered lots** |||
| `InpLotMode` | FIXED_LADDER | FIXED_LADDER or RISK_PERCENT (same ratio as the lots below). |
| `InpUseLayer1` / `InpLot1` | true / 0.01 | Layer 1: near edge (first touch). |
| `InpUseLayer2` / `InpLot2` | true / 0.03 | Layer 2: 50% of the zone. |
| `InpUseLayer3` / `InpLot3` | true / 0.09 | Layer 3: far edge (deepest). |
| `InpRiskPercentPerSetup` | 2.0 | RISK_PERCENT target per setup (never above the cap). |
| **Take profit** |||
| `InpTPMode` | PARTIALS | PARTIALS (1R/2R/3R) or SINGLE_TP. |
| `InpSingleTP_R` | 2R | Target for SINGLE_TP. |
| `InpTP1ClosePercent` | 33 | % of volume closed at 1R. |
| `InpTP2ClosePercent` | 33 | % of volume closed at 2R (the rest at 3R). |
| `InpUseBreakeven` | true | SL to breakeven after TP1. |
| `InpBE_OffsetPoints` | 10 | Breakeven offset in points. |
| **Trailing** |||
| `InpTrailMode` | ATR | NONE / FIXED_POINTS / ATR / SWING. |
| `InpTrailStartR` | 1.0 | Start trailing at this profit (R). |
| `InpTrailFixedPoints` | 300 | FIXED_POINTS distance. |
| `InpTrailATRMultiplier` | 1.0 | ATR mode distance = ATR14 × this. |
| `InpTrailStepPoints` | 20 | Minimum SL improvement per modification. |
| `InpTrailSwingBufferPoints` | 30 | SWING mode buffer beyond the swing. |
| **Account protection** |||
| `InpMaxRiskPercentPerSetup` | 5.0 | Max combined risk of all layers (% of equity). |
| `InpMaxDailyLossPercent` | 10.0 | Pause new trades for the day at this loss. |
| `InpMaxTotalDrawdownPercent` | 30.0 | Stop the EA at this drawdown from peak equity. |
| `InpCloseAllOnMaxDrawdown` | true | Close positions when the drawdown stop triggers. |
| `InpResetDrawdownLock` | false | Clear a saved drawdown stop at start-up. |
| `InpMaxSpreadPoints` | 50 | Max spread for entries (0 = off). Gold-friendly; use ~20 for EURUSD. |
| `InpMaxOpenPositions` | 6 | Max open EA positions on this symbol. |
| **Friday / weekend** |||
| `InpUseFridayFilter` / `InpFridayCutoffHour` | true / 18 | No new setups from this server hour on Friday. |
| `InpClosePendingsBeforeWeekend` / `InpFridayPendingsHour` | true / 21 | Delete pendings from this server hour on Friday. |
| **News** |||
| `InpUseNewsFilter` | false | Enable the manual news blackout. |
| `InpNewsTimes` | "" | `2026.12.11 08:30;2026.12.18 10:00` |
| `InpNewsTimeZone` | New York | Time zone of the list (New York or server). |
| `InpNewsBlockMinutes` | 30 | Block ± this many minutes. |
| `InpNewsCancelPendings` | true | Delete pendings inside the window. |
| **Execution** |||
| `InpDeviationPoints` | 30 | Max slippage for market orders. |
| `InpMaxRetries` / `InpRetryDelayMs` | 3 / 500 | Retries on requote, price changed, price off, timeout, connection or too-many-requests. |
| **Visuals** |||
| `InpDrawObjects` | true | Draw chart objects. |
| `InpDrawInFastTester` | false | Also draw in non-visual tester runs (slow). |
| `InpShowDashboard` | true | Show the dashboard. |
| `InpVisualHistoryBars` | 1000 | Delete EA objects older than this many bars. |
| `InpAsiaColor` / `InpLondonColor` / `InpNYColor` | dark blue / green / brown | Kill zone shading. |
| `InpDashBackground` / `InpDashText` | dark / white | Dashboard colours. |
| **Strategy Tester** |||
| `InpMinTradesForScore` | 30 | `OnTester` penalises runs with fewer trades. |

---

## 5. Worked examples (default inputs, $100 equity, cap 5% = $5.00)

### BUY — XAUUSD M5, London kill zone

Pepperstone XAUUSD: tick size 0.01, 1 lot = 100 oz, so **0.01 lot = $1 per $1 move**.

1. 03:15 NY (10:15 server). The Asia low is **2648.20**. An M5 candle wicks to 2647.60 and **closes 2648.90** → bullish sweep of the Asia low.
2. A displacement leg follows. Candle *i+2* high is 2649.40 and candle *i* low is 2650.60 → **bullish FVG 2649.40–2650.60** (1.20, above 0.3 × ATR 2.00 = 0.60).
3. The M5 trend is bearish, and a candle **closes at 2652.10, above the lower high at 2651.50** → **bullish CHoCH**. The H1 bias is bullish. The kill zone is active, the spread is 25 points, and no setup is open → all filters pass.
4. LIMIT orders at the FVG. SL = zone bottom − 0.25 × ATR = 2649.40 − 0.50 = **2648.90**.

| Layer | Order | Price | Lot | Loss if SL hit |
|---|---|---|---|---|
| L1 | BUY LIMIT | 2650.60 (top) | 0.01 | 1.70 × $1 = $1.70 |
| L2 | BUY LIMIT | 2650.00 (50%) | 0.03 | 1.10 × $3 = $3.30 |
| L3 | BUY LIMIT | 2649.40 (bottom) | 0.09 | 0.50 × $9 = $4.50 |

   The total is $9.50, above $5.00, so the **largest layer (L3) is dropped**: $1.70 + $3.30 = **$5.00 ≤ $5.00**. Two orders are placed.
5. Planned average = (0.01 × 2650.60 + 0.03 × 2650.00) / 0.04 = **2650.15**. R = 1.25. 1R = 2651.40, 2R = 2652.65, and the broker **TP = 3R = 2653.90** goes on both orders. Both share SL 2648.90.
6. **Both fill.** V = 0.04 → 33% = 0.01, 33% = 0.01, rest 0.02, so the volume can be split.
   At 2651.40 the EA closes 0.01, cancels nothing (no pendings are left) and moves the SL to 2650.15 + 0.10 = **2650.25**. The ATR trailing stop is now active (Bid − 2.00, applied only when it is higher than the current SL).
   At 2652.65 it closes another 0.01. The remaining 0.02 closes at 2653.90 or on the trailing stop.
7. **Only L1 fills** (price taps 2650.60 and leaves). V = 0.01 cannot be split, so whole layers are assigned. R = 2650.60 − 2648.90 = 1.70, and at **1R = 2652.30** the EA closes L1 completely. The unfilled L2 order is cancelled at that point.

### SELL — EURUSD M5, New York kill zone

EURUSD (5 digits): 1 point = 0.00001, so **0.01 lot = $0.01 per point**.

1. 08:20 NY. The previous day high is **1.08650**. A candle wicks to 1.08680 and **closes 1.08630** → bearish sweep of the PDH.
2. Candle *i+2* low is 1.08590 and candle *i* high is 1.08540 → **bearish FVG 1.08540–1.08590** (50 points, above 0.3 × ATR 80 = 24).
3. The M5 trend is bullish, and a candle **closes 1.08480, below the higher low at 1.08500** → **bearish CHoCH**. The H1 bias is bearish.
4. SL = zone top + 0.25 × ATR + spread = 1.08590 + 0.00020 + 0.00008 = **1.08618**.

| Layer | Order | Price | Lot | Loss if SL hit |
|---|---|---|---|---|
| L1 | SELL LIMIT | 1.08540 (bottom) | 0.01 | 78 pts × $0.01 = $0.78 |
| L2 | SELL LIMIT | 1.08565 (50%) | 0.03 | 53 pts × $0.03 = $1.59 |
| L3 | SELL LIMIT | 1.08590 (top) | 0.09 | 28 pts × $0.09 = $2.52 |

   The total is **$4.89 ≤ $5.00**, so all three layers are placed.
5. Planned average = 1.085804, R = 37.6 points. 1R ≈ 1.08543, 2R ≈ 1.08505, and the broker **TP = 3R ≈ 1.08468**.
6. **All three fill.** V = 0.13 → 0.04 / 0.04 / 0.05, so the volume can be split.
   At 1R the EA closes 0.04 (all of L1, then all of L2) and moves the SL to the average entry − 10 points. At 2R it closes 0.04 of L3. The remaining 0.05 runs to 3R or the trailing stop.

Margin check at 1:500: 0.13 EURUSD lots ≈ $28; 0.04 gold lots ≈ $21. Both fit a $100 account. Regulated Pepperstone entities give much lower gold leverage, and then `OrderCalcMargin` drops layers.

---

## 6. Self-review: what was checked

* **No look-ahead.** Every detector reads only `r[k…]` with `k ≥ 1`. Swing pivots are confirmed at `k + SwingLength`, so all their right-side bars are closed. FVGs use `k, k+1, k+2`. Sweeps test only pools created before the bar.
* **Indexing direction.** All `MqlRates`/ATR arrays are `ArraySetAsSeries(true)` and copied from shift 0, so `r[k]` and `atr[k]` describe the same bar. The FVG formula `low[i] > high[i+2]` is the gap between candle 1's high and candle 3's low. OB search scans older bars by increasing the index.
* **Volumes.** Volumes are always rounded **down** to `SYMBOL_VOLUME_STEP` and clamped to `VOLUME_MAX`. Layers below `VOLUME_MIN` are dropped, never rounded up. `SYMBOL_VOLUME_LIMIT` is respected. Partial closes never leave a remainder below the minimum.
* **Prices.** Every price goes through the tick size and `NormalizeDouble(_Digits)`. Pending prices are validated against Bid/Ask, the stops level and the freeze level. SL/TP modifications respect both levels and only move the SL in the profitable direction.
* **Division by zero.** All ratios go through `SMC_SafeDiv` or are guarded: R < 1 point, zero tick value, zero equity, empty volume.
* **Time zones.** US DST dates come from the n-th-Sunday calculation (March 8 / November 1 in 2026). Midnight wraps (`00:00` = 24:00) are handled, and the tester uses the manual offset.
* **Object cleanup.** Every object is prefixed `SMCKZ_`, `ObjectsDeleteAll` runs in `OnDeinit`, and objects older than `VisualHistoryBars` are pruned.
* **Static checks run here.** Every class method definition matches its declaration (parameters and `const`); every method called on each module object exists; braces, brackets and parentheses balance in all 10 files; and no locals shadow MQL5 built-ins.
* **Not yet compiled.** MetaEditor could not run in the Linux environment used to write this: MetaTrader's anti-debugger check refuses to start under Wine on that VM. Pressing **F7** is the first step; if MetaEditor reports anything, the message names the file and line.

---

## 7. Backtesting guide

1. Open the Strategy Tester (**Ctrl+R**). Choose Expert `SMC_KillZone_EA`, symbol **XAUUSD**, period **M5**.
2. Set Modelling to **Every tick based on real ticks**, deposit **100 USD**, and leverage to your real account's leverage.
3. Use a date range of at least **2 years**. For example, in-sample 2023-01-01 → 2024-06-30 and out-of-sample 2024-07-01 → today. Optimise only on the in-sample period, then run the chosen settings **once** on the out-of-sample period. If out-of-sample is far worse, the settings are over-fitted.
4. Keep `ServerGMTOffsetManual=2` and `ServerFollowsUSDST=true` for Pepperstone. Check the start-up log line *"Kill zone London … server 09:00-12:00"*.
5. Visual mode shows all drawings. Non-visual runs skip drawing automatically, which is much faster.
6. For optimisation, choose **Custom max** as the criterion. `OnTester` returns profit factor × recovery factor and penalises runs with fewer than 30 trades.
7. **Safe to optimise** (coarse steps, a few at a time): `SwingLength` (2–5), `SweepValidityBars` (10–30), `MinFVG_ATR_Multiple` (0.2–0.6), `SL_BufferATR` (0.1–0.5), `TrailATRMultiplier` (0.8–2.0), `TrailStartR` (1–2), `EntryZone`, `EntryMode`.
   **Do not optimise:** the kill zone times, risk percentages, layer lots, or anything that only helps a handful of trades.
8. To avoid over-optimisation: prefer broad plateaus over single peaks; require at least 100 trades in-sample; check that results hold on GBPUSD/EURUSD with the same logic; and walk forward in 6-month blocks.

## 8. Demo forward-test checklist (minimum 4–8 weeks)

* [ ] Run the EA on a **Pepperstone demo** with the same account type, leverage and deposit ($100) as the planned live account.
* [ ] Confirm the start-up log shows the correct server offset and kill zone times. Recheck after each DST change (US March/November).
* [ ] Every setup in the log has a sweep, a CHoCH/BOS and a zone that you can see on the chart.
* [ ] The risk line *"worst-case risk … USD"* is always ≤ 5% of equity.
* [ ] TP1 partial and breakeven, TP2, TP3 and trailing all behave as described, including on 0.01-only fills.
* [ ] Pending orders are deleted at kill zone end, before the weekend and on expiry.
* [ ] Restart the terminal with an open setup: the EA recovers it and keeps managing it ("Recovered N active setup(s)").
* [ ] Metrics to track weekly: number of setups, win rate, average R won/lost, profit factor, max equity drawdown, average spread at entry, slippage on fills, and how often layers were dropped by the risk cap.
* [ ] Compare the demo results with a backtest over the same weeks; large differences mean spread, slippage or timing problems.
* [ ] Go live only if the forward test is consistent with the backtest and the max drawdown is acceptable to lose.

## 9. Known limitations and honest risk warnings

* **$100 + gold + layered lots.** With a 5% cap ($5) and 0.01 lot = $1 per $1 move, the stop distance budget is tiny. Most gold setups will run with **L1 only, or L1 + L2**, because the cap drops L3. That is the safety system working, not a bug. A few losing trades can still cost 10–20% of the account.
* **Daily loss 10% and drawdown 30%** are large in percentage terms. A 30% drawdown stop on $100 means a $30 loss before the EA stops.
* **Spreads widen** in Asia and around news. Gold spreads over 50 points block entries, which also means fewer trades.
* **SMC is discretionary by nature.** These mechanical definitions (fractal swings, 3-candle FVG, last opposite candle) are one interpretation. Results depend heavily on `SwingLength` and the zone filters.
* **Manual news list.** It does not update itself, and missing an event means trading through it.
* **Partials need the EA running.** TP1/TP2, breakeven and trailing are executed by the EA. The SL and the final 3R target are broker-side, so they still work if the terminal is off. Use a VPS.
* **Netting accounts.** Layers merge into one position and only one setup runs at a time. Use a hedging account.
* **Tester time zone.** The tester assumes the server offset rule you set. A broker with a different DST policy needs different `ServerGMTOffsetManual` / `ServerFollowsUSDST` values.
* **Past performance**, including any backtest, does not predict future results.

## 10. Suggested v2 upgrades

* Built-in MT5 economic calendar filter (`CalendarValueHistory`) for live trading, with the manual list kept for the tester.
* Separate SL per layer (the deepest layers get a tighter stop) and per-layer R targets.
* Premium/discount filter (only buy below 50% of the dealing range, only sell above it).
* Optional "silver bullet" windows and session-specific settings (e.g. London-only risk).
* Multi-symbol mode from one chart, with a portfolio-level risk cap.
* Breaker blocks and inverted FVGs as additional entry zones.
* CSV trade journal with the setup features (sweep type, zone type, kill zone, HTF bias) for analysis.
* Equity-curve filter (pause after N consecutive losses).
