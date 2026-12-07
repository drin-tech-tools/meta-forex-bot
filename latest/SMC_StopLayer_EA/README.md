# SMC_StopLayer_EA (MetaTrader 5)

Layered breakout expert advisor. On every closed bar it finds a breakout level above and below price, places up to
5 **BUY STOP** and/or **SELL STOP** orders beyond it (lots 0.1 / 0.2 / 0.3 / 0.4 / 0.9 by default), protects every
layer with one shared stop loss, takes profit per layer at 1R / 2R / 3R, then moves the stop to break-even and trails it.
Smart-money filters (HTF bias, BOS/CHoCH, FVG, order block, liquidity sweep) exist but are optional, and the
default preset is relaxed so the EA trades regularly.

Built for Pepperstone MT5 (server GMT+2 / GMT+3 with US DST, hedging accounts). It works on any symbol; XAUUSD is the
reference. It runs next to `SMC_KillZone_EA` without touching it: different magic number, comment prefix, object
prefix and GlobalVariable namespace, and no shared files.

> **Risk warning.** Stop orders fill with slippage on fast moves, and the full default ladder (1.9 lots on XAUUSD) risks
> about 2.5% of a $50k account per signal. Run it on a demo account first (see the demo checklist below). Nothing here
> is financial advice.

---

## 1. Spec restatement and assumptions

**What the EA does**

| Area | Behaviour |
|---|---|
| Levels | `SWING_LEVELS` (last unbroken fractal swing high / low), `RANGE_BOX` (high / low of the last N closed bars), `SESSION_RANGE` (Asia or the last completed session), `PREV_DAY` (previous day high / low). Entry = level ± buffer (points or ATR); buy stops also get the spread. |
| Filters on levels | Minimum distance from price (`MinDistanceATR`), range width between `MinRangeATR` and `MaxRangeATR` (consolidation modes only). |
| Signal filters | Presets `AGGRESSIVE` (levels only), `BALANCED` (+ HTF bias, the default), `STRICT` (+ BOS/CHoCH + FVG + sweep), or custom toggles. |
| Layers | Up to 5 stop orders per side, `SAME_PRICE` or `STAGGERED` (each layer `LayerStep` further in the trade direction). Each layer can be switched off. |
| Sides | BOTH / BUY_ONLY / SELL_ONLY. OCO is on by default: the first fill on one side deletes the other side's ladder. |
| Stop loss | One SL for every layer of a signal: `ATR` (Layer 1 entry ∓ 1.5 × ATR14, default), `OPPOSITE_LEVEL` (other side of the range + buffer), or `FIXED_POINTS`. |
| Take profit | `PER_LAYER` (default L1 1R, L2 1R, L3 2R, L4 2R, L5 3R), or `ALL_SAME_R`. R is the Layer 1 risk; every TP is measured from the Layer 1 entry. |
| Break-even | At +1R the SL moves to the reference + offset. The reference is Layer 1 (default), the volume-weighted average entry, or each layer's own entry. |
| Trailing | `ATR` (default, 1 × ATR from 1R), `FIXED_POINTS`, `SWING` (behind the latest HL / LH), or off. The SL only moves in the profitable direction, by at least `TrailStepPoints`, and at most once per bar by default. |
| Pending life | Unfilled layers expire after 12 entry bars. They are deleted when the signal hits its SL, when price reaches the highest TP (3R), at the Friday cut-off, in the rollover or news windows, and at session end (if the session filter is on). If the level moves by at least 0.1 ATR, the pending ladder is re-priced (modified in place). |
| Limits | `MaxOpenPositions` = 5 (layers beyond the free slots are not placed), `MaxSignalsPerDay` = 4 (filled signals plus armed signals per server day). |
| Risk | `FIXED_LADDER` (lots as typed) or `RISK_SCALED` (same ratio, sized to 2% of equity). A hard cap of 5% scales the ladder down, there is a free-margin check (80%) and a `SYMBOL_VOLUME_LIMIT` check, a 6% daily loss stop, a 20% max-drawdown stop with Alert and optional push notification, a 50-point max spread, and a manual news list. |
| Identity | Magic `20261208`, order comment `SMCSL\|S0007\|L3` (signal 7, layer 3), chart objects `SMCSL_*`, GlobalVariables `SMCSL_<magic>_<symbol>_*`. |
| Recovery | Restarting the terminal or recompiling rebuilds the signal state from the order and position comments, the deal history and GlobalVariables. Pending orders are kept on de-init. |

**Assumptions made where the spec left room**

1. **Session times are New York times** (Asia 20:00–00:00, London 02:00–05:00, NY 07:00–10:00). They are converted to server
   time with the Pepperstone rule: winter GMT+2, plus 1 hour while US DST is active. Live, the offset is measured from
   `TimeTradeServer() - TimeGMT()`. In the Strategy Tester, the manual offset plus the US DST rule are always used,
   because TimeGMT is not meaningful there.
2. **Day boundaries are server midnight** (17:00 New York on Pepperstone). That is where the daily loss stop, the
   `MaxSignalsPerDay` counter and the dashboard counters reset.
3. **`MaxSignalsPerDay` counts signals, not layers.** A signal that fills one or all five layers counts once. A signal
   that expires without a fill does not use up the daily budget, so the EA keeps trading. An expired ladder is re-armed
   on the next bar while its level is still valid. Set `PendingExpiryBars = 0` to keep a ladder until its level changes.
4. **R comes from Layer 1** (|Layer 1 entry − SL|) and every TP is `Layer1 entry ± TP_R × R`. With `STAGGERED` spacing the
   later layers therefore earn less than their TP R relative to their own entry. A layer whose TP is not beyond its own entry
   is skipped with a log line.
5. **Broker-side expiry** (`ORDER_TIME_SPECIFIED`) is used when the symbol allows it. If the server rejects it
   (`INVALID_EXPIRATION`), the order is re-sent as GTC and the EA deletes it itself after N bars.
6. **Netting accounts** cannot hold opposite positions or several independent tickets, so on netting the EA forces
   Layer 1 only plus OCO and logs it. The ladder is designed for hedging accounts (Pepperstone default).
7. **The daily loss and drawdown stops use account equity**, so other EAs and manual trades on the same account count too.
   That is deliberate: they protect the account, not just this EA.
8. **The news filter is a manual list** (no web requests). Times can be given in New York or server time.

---

## 2. Design

### Files

Everything lives in one folder; includes are relative (`#include "SL_Config.mqh"`), so nothing collides with
`MQL5/Include/SMC_KillZone/`.

```
MQL5/Experts/SMC_StopLayer_EA/
├── SMC_StopLayer_EA.mq5   inputs, wiring, OnInit/OnTick/OnTradeTransaction/OnTester, trading gate, dashboard feed
├── SL_Config.mqh          constants, enums, shared structs (no strings -> safe struct copies)
├── SL_Utils.mqh           logging, time helpers, price / volume normalisation, GlobalVariable helpers
├── SL_Sessions.mqh        GMT offset + US DST, Asia/London/NY windows, session ranges, rollover, Friday cut-off
├── SL_Structure.mqh       fractal swings, HH/HL/LH/LL labels, BOS / CHoCH, trend (entry TF and HTF instance)
├── SL_Zones.mqh           fair value gaps and order blocks with mitigation
├── SL_Liquidity.mqh       equal highs/lows and liquidity sweeps
├── SL_Filters.mqh         preset -> filter set, per-direction filter verdict with reason
├── SL_Levels.mqh          the four level modes -> SSLLevelSet (buy level, sell level, range)
├── SL_Signal.mqh          CSLPlanner: level -> Layer 1 entry, SL, R, layer prices, TPs, broker validation
├── SL_RiskManager.mqh     ladder sizing (fixed / risk-scaled, cap, min-lot fallback, margin, volume limit),
│                          daily loss, drawdown lock, spread, news windows, market-open check
├── SL_OrderManager.mqh    CTrade wrapper: filling-mode detection, retries, expiry fallback, comment codec,
│                          stops / freeze level checks, modify / delete / close / improve-SL helpers
├── SL_TradeManager.mqh    signal legs: arming, OCO, re-pricing, BE, trailing, SL-sync, expiry, recovery, persistence
└── SL_Dashboard.mqh       on-chart panel and the skip-reason counters
```

Each class has one job, and modules receive their settings through a config struct in `Init()`. Higher modules depend
on lower ones only through their public methods:
`Levels` → `Planner` → `RiskManager` → `OrderManager` ← `TradeManager`.

### Bar flow (once per closed entry bar)

```
new closed bar
  ├─ structure / zones / liquidity update (same code as the start-up history replay)
  ├─ levels.Compute()  -> buy level, sell level, range
  ├─ cancel unfilled legs whose side is no longer allowed (filters / side / session)
  ├─ UpdatePendingLegs(): re-price unfilled ladders whose level moved >= 0.1 ATR
  ├─ TradingGate(): DD stop, daily loss, market open, Friday, rollover, news, spread, session
  └─ for BUY and SELL:
        side allowed? netting conflict? MaxSignalsPerDay? filters pass?
        -> Planner.Build() -> RiskManager.SizeLadder() -> OrderManager.SendPending() x layers -> leg PENDING
```

### Tick flow

```
OnTick: DD-stop actions -> safety deletions (daily loss / Friday / rollover / news) -> session end
        -> MaxSignalsPerDay cancel -> TradeManager.Manage() (fills, BE, trailing, 3R clean-up, expiry, state)
        -> new HTF / entry bars -> dashboard (every 500 ms)
OnTradeTransaction(DEAL_ADD): fills and exits immediately (OCO, SL-hit pending deletion, state)
```

### Signal leg state machine

One leg = one side (BUY or SELL) of one signal id. With OCO both sides share the id.

```
IDLE ──place──▶ PENDING ──first fill──▶ PARTIAL ──all remaining layers filled──▶ ACTIVE
                   │                        │                                      │
                   │ expiry / no orders     │ SL moved to BE ───────────────▶ BE ──┤
                   ▼                        │                                      │ trail moves SL
                EXPIRED                     │                                      ▼
                   ▲                        └──────────────────────────────▶ TRAILING
   OCO / filter / safety window / session end                                      │
                   ▼                                                               │
               CANCELLED                 0 positions and 0 orders (TP / SL / manual)▼
                                                                                CLOSED
```

Every transition is logged with the signal code, for example `S0007 BUY break-even: SL -> 2650.60`.

### Order identity and restart recovery

* Comment: `SMCSL|S0007|L3`. A position whose comment was replaced by the broker is mapped back through
  `POSITION_IDENTIFIER` → opening order → its comment. Only orders and positions with this magic **and** this symbol are
  ever touched.
* Per leg, the EA saves `SMCSL_<magic>_<symbol>_S<id><B|S>_<field>` GlobalVariables (level, Layer 1 entry, SL, R, state,
  BE done, armed time), plus `..._NEXTID`, the equity peak, the day-start equity and the drawdown lock.
* On start the EA reads today's deals, live orders and positions, rebuilds the legs, adopts orphans and removes stale
  GlobalVariables. It never places a duplicate ladder for a signal that already has orders.

---

## 3. Installation

1. In MT5: **File → Open Data Folder**.
2. Copy the folder `latest/SMC_StopLayer_EA/` from this repository to `MQL5/Experts/SMC_StopLayer_EA/`. It should
   contain the `.mq5` and all 13 `SL_*.mqh` files.
3. Open `SMC_StopLayer_EA.mq5` in MetaEditor and press **F7**. Expected result: `0 errors, 0 warnings`.
4. Make sure **Tools → Options → Expert Advisors → Allow algorithmic trading** is enabled. To receive the drawdown push
   notification, enter your MetaQuotes ID under **Notifications** and set `InpSendPushNotifications = true`.
5. Open an **XAUUSD M5** chart, drag the EA onto it, tick *Allow Algo Trading*, choose a preset (section 5) and click OK.
6. Check the **Experts** tab for the start-up summary: account mode (must say *hedging*), filling mode, expiry mode, volume
   limits, tick value, the total ladder lots and the money per point. Then check the dashboard (top-right).

### Running next to SMC_KillZone_EA

| | SMC_KillZone_EA | SMC_StopLayer_EA |
|---|---|---|
| Files | `MQL5/Experts/SMC_KillZone_EA.mq5`, `MQL5/Include/SMC_KillZone/*.mqh` | `MQL5/Experts/SMC_StopLayer_EA/*` |
| Magic | 26120701 | 20261208 |
| Comment / objects | KillZone prefix | `SMCSL\|…` / `SMCSL_*` |
| Orders | market orders | stop orders |

* Use **separate charts** (both can be on XAUUSD). Each EA filters orders and positions by its own magic and the
  chart symbol.
* Both EAs can be in a trade at the same time. Size them together: the KillZone risk plus 2.5% for a full StopLayer
  ladder should stay within what you accept per idea.
* The StopLayer daily loss and drawdown stops use **account equity**, so a KillZone loss can also pause StopLayer.
* `SYMBOL_VOLUME_LIMIT` (if the broker sets one) counts every order on the symbol. The StopLayer risk manager takes
  existing volume into account and trims or skips its ladder.

---

## 4. Inputs

Ranges are what `ValidateInputs()` accepts. The EA refuses to start, with a message in the Experts tab, on anything else.

### 1. General
| Input | Default | Range | Description |
|---|---|---|---|
| `InpMagic` | 20261208 | > 0 | Magic number; keep it unique per chart. |
| `InpEntryTF` | M5 | any | Entry / signal timeframe (levels, ATR, expiry bars). |
| `InpBiasTF` | H1 | ≥ entry TF | Higher timeframe for the bias filter. |
| `InpATRPeriod` | 14 | 1…500 | ATR period on the entry TF. |
| `InpHistoryBars` | 1000 | ≥ 100 | Entry-TF bars replayed at start-up (structure, zones). |
| `InpHTFHistoryBars` | 500 | ≥ 50 | HTF bars replayed at start-up. |
| `InpVerbose` | true | | Extra logging (filter verdicts, skipped layers). |

### 2. Sessions (optional, OFF = trade 24/5)
| Input | Default | Range | Description |
|---|---|---|---|
| `InpUseSessionFilter` | false | | Only place new orders inside the enabled sessions. |
| `InpAsiaEnabled` / `Start` / `End` | true / 20:00 / 00:00 | HH:MM | Asia window (New York time). |
| `InpLondonEnabled` / `Start` / `End` | true / 02:00 / 05:00 | HH:MM | London window (New York time). |
| `InpNYEnabled` / `Start` / `End` | true / 07:00 / 10:00 | HH:MM | New York window (New York time). |
| `InpClosePendingsAtSessionEnd` | true | | Delete unfilled layers when a session ends (filter ON only). |
| `InpUseManualOffset` | false | | Force the manual server offset live (the tester always uses it). |
| `InpServerGMTOffsetManual` | 2 | −12…14 | Server GMT offset in winter (Pepperstone 2). |
| `InpServerFollowsUSDST` | true | | Server adds 1 h during US DST (Pepperstone true). |

### 3. Safety windows
| Input | Default | Range | Description |
|---|---|---|---|
| `InpUseRolloverFilter` | true | | No new orders around server midnight. |
| `InpDayStartBlockMinutes` | 20 | ≥ 0 (sum < 1440) | Minutes blocked after midnight. |
| `InpDayEndBlockMinutes` | 20 | ≥ 0 (sum < 1440) | Minutes blocked before midnight. |
| `InpDeletePendingsInRollover` | true | | Delete pendings inside the rollover window (spread spikes). |
| `InpUseFridayCutoff` | true | | Weekend protection. |
| `InpFridayCutoffHour` | 21 | 0…23 | Friday server hour: no new orders, pendings deleted. |
| `InpClosePositionsAtFridayCutoff` | false | | Also close open positions at the cut-off. |

### 4. Breakout levels
| Input | Default | Range | Description |
|---|---|---|---|
| `InpLevelMode` | SWING_LEVELS | 4 modes | Where the stop orders go. |
| `InpSwingLength` | 3 | 1…20 | Fractal length (bars each side). |
| `InpRangeBars` | 12 | 2…300 | RANGE_BOX: closed bars in the box. |
| `InpSessionSource` | Asia | Asia / previous | SESSION_RANGE: which session's high / low. |
| `InpEntryBufferMode` | ATR | points / ATR | Entry offset beyond the level. |
| `InpEntryBufferPoints` | 20 | ≥ 0 | Offset in points (POINTS mode). |
| `InpEntryBuffer_ATR` | 0.10 | ≥ 0 | Offset × ATR (ATR mode). |
| `InpAddSpreadToBuyStop` | true | | Buy stops trigger on Ask: add the current spread. |
| `InpMinDistanceATR` | 0.20 | ≥ 0 | Skip if the entry is closer than this × ATR (also never inside stops / freeze level). |
| `InpMinRangeATR` | 0.50 | ≥ 0, < Max | Skip ranges narrower than this × ATR (0 = off; not PREV_DAY). |
| `InpMaxRangeATR` | 25.0 | ≥ 0 | Skip ranges wider than this × ATR (0 = off; not PREV_DAY). |

### 5. Signal filters
| Input | Default | Range | Description |
|---|---|---|---|
| `InpSignalStrictness` | BALANCED | AGGRESSIVE / BALANCED / STRICT | Filter preset (see below). |
| `InpUseCustomFilters` | false | | Use the toggles below instead of the preset. |
| `InpUseHTFBias` | true | | [custom] HTF trend must agree; *Undefined* allows both sides. |
| `InpRequireBOSorCHoCH` | false | | [custom] BOS/CHoCH in the trade direction within `InpBOSLookbackBars`. |
| `InpBOSLookbackBars` | 20 | ≥ 1 | |
| `InpRequireFVG` | false | | [custom] fresh FVG in the trade direction. |
| `InpFVGMinSizeATR` | 0.30 | ≥ 0 | Minimum FVG height × ATR. |
| `InpFVGLookbackBars` | 30 | ≥ 1 | |
| `InpRequireOrderBlock` | false | | [custom] valid order block in the trade direction. |
| `InpOBLookbackBars` | 30 | ≥ 1 | |
| `InpOB_BodyOnly` | false | | Order block = candle body instead of the full range. |
| `InpRequireLiquiditySweep` | false | | [custom] opposite-side liquidity sweep first. |
| `InpSweepLookbackBars` | 30 | ≥ 1 | |
| `InpBOS_ConfirmByClose` | true | | Structure breaks need a candle close (not just a wick). |
| `InpDrawStructure` | true | | Draw swings, BOS/CHoCH, FVG and OB objects. |

Presets: **AGGRESSIVE** = levels only. **BALANCED** = levels + HTF bias. **STRICT** = levels + HTF bias + BOS/CHoCH + FVG + sweep.

### 6. Orders / layers
| Input | Default | Range | Description |
|---|---|---|---|
| `InpSides` | BOTH | BOTH / BUY_ONLY / SELL_ONLY | Which sides to trade. |
| `InpUseOCO` | true | | First fill deletes the other side's ladder. Without OCO and with BOTH sides, each side gets half the risk budget. |
| `InpLayerSpacing` | STAGGERED | SAME_PRICE / STAGGERED | Layer prices. |
| `InpLayerStep_ATR` | 0.25 | ≥ 0 | STAGGERED step × ATR. |
| `InpLayerStepPoints` | 0 | ≥ 0 | STAGGERED step in points (> 0 overrides ATR). |
| `InpUseLayer1…5` | true | | Enable each layer (at least one with lots > 0). |
| `InpLot1…5` | 0.10 / 0.20 / 0.30 / 0.40 / 0.90 | ≥ 0 | Layer lots (FIXED_LADDER) or the ratio (RISK_SCALED). |
| `InpMaxOpenPositions` | 5 | ≥ 0 | Max open positions of this EA on this symbol (0 = no limit); the farthest layers are dropped first. |
| `InpMaxSignalsPerDay` | 4 | ≥ 0 | Filled + armed signals per server day (0 = no limit). |
| `InpPendingExpiryBars` | 12 | ≥ 0 | Delete unfilled layers after N entry bars (0 = off). |

### 7. Stop loss / take profit
| Input | Default | Range | Description |
|---|---|---|---|
| `InpSLMode` | ATR | OPPOSITE_LEVEL / ATR / FIXED_POINTS | Shared SL. |
| `InpSL_ATR_Multiplier` | 1.5 | > 0 | ATR mode: SL = Layer 1 entry ∓ this × ATR. |
| `InpSL_FixedPoints` | 500 | > 0 | FIXED_POINTS mode distance from Layer 1. |
| `InpSL_OppositeBuffer_ATR` | 0.10 | ≥ 0 | OPPOSITE_LEVEL buffer beyond the range × ATR (sells also add the spread). |
| `InpTPMode` | PER_LAYER | PER_LAYER / ALL_SAME_R | |
| `InpTP_L1_R … InpTP_L5_R` | 1 / 1 / 2 / 2 / 3 | > 0 | PER_LAYER targets in R, measured from the Layer 1 entry. |
| `InpAllSameR` | 2R | 1R / 2R / 3R | ALL_SAME_R target. |

### 8. Break-even
| Input | Default | Range | Description |
|---|---|---|---|
| `InpUseBreakeven` | true | | |
| `InpBE_TriggerR` | 1.0 | > 0 | Price must move this many R from the reference. |
| `InpBE_OffsetPoints` | 10 | ≥ 0 | SL = reference + offset (covers commission / spread). |
| `InpBE_Reference` | LAYER1 | LAYER1 / AVERAGE / EACH | Reference price (see caveat below). |

### 9. Trailing stop
| Input | Default | Range | Description |
|---|---|---|---|
| `InpTrailMode` | ATR | NONE / FIXED_POINTS / ATR / SWING | |
| `InpTrailStartR` | 1.0 | ≥ 0 | Start after this many R from Layer 1. |
| `InpTrailFixedPoints` | 300 | > 0 | FIXED_POINTS distance. |
| `InpTrailATRMultiplier` | 1.0 | > 0 | ATR distance multiple. |
| `InpTrailSwingBufferPoints` | 30 | ≥ 0 | SWING mode buffer beyond the swing. |
| `InpTrailStepPoints` | 20 | ≥ 0 | Minimum improvement per modification. |
| `InpTrailOncePerBar` | true | | At most one trailing move per entry bar (fewer server requests). |

### 10. Risk management
| Input | Default | Range | Description |
|---|---|---|---|
| `InpLotMode` | FIXED_LADDER | FIXED_LADDER / RISK_SCALED | |
| `InpRiskPercentPerSignal` | 2.0 | > 0 | RISK_SCALED: combined risk of all layers (% equity). |
| `InpMaxRiskPercentPerSignal` | 5.0 | (0, 100] | Hard cap; the ladder is scaled down to fit. |
| `InpMaxMarginUsePercent` | 80 | (0, 100] | Max share of free margin one signal may need. |
| `InpMaxDailyLossPercent` | 6.0 | ≥ 0 | Stop for the day (pendings deleted, no new orders); 0 = off. |
| `InpMaxDrawdownPercent` | 20.0 | ≥ 0 | Stop the EA at this drawdown from the equity peak; the lock survives restarts. 0 = off. |
| `InpCloseAllOnMaxDrawdown` | true | | Close positions when the drawdown stop triggers. |
| `InpResetDrawdownLock` | false | | Clear a saved drawdown lock and peak at start-up. |
| `InpSendPushNotifications` | false | | Push notification on the drawdown stop (Alert is always shown live). |
| `InpMaxSpreadPoints` | 50 | ≥ 0 | No new orders above this spread (0 = off). XAUUSD on Pepperstone is about 10–30 points. |

### 11. News filter (manual list)
| Input | Default | Range | Description |
|---|---|---|---|
| `InpUseNewsFilter` | false | | |
| `InpNewsTimes` | "" | `yyyy.mm.dd hh:mi; …` | Event times; invalid entries are reported and ignored. |
| `InpNewsTimeZone` | New York | New York / server | Time zone of the list. |
| `InpNewsBlockMinutes` | 30 | ≥ 0 | Minutes blocked before and after each event. |
| `InpNewsDeletePendings` | true | | Delete pendings inside a news window. |

### 12. Execution
| Input | Default | Range | Description |
|---|---|---|---|
| `InpDeviationPoints` | 30 | ≥ 0 | Max slippage for closes. |
| `InpMaxRetries` | 3 | 0…10 | Retries on requote / price changed / timeout / off quotes. |
| `InpRetryDelayMs` | 300 | ≥ 0 | Delay between retries (not in the tester). |

### 13. Visuals
| Input | Default | Description |
|---|---|---|
| `InpDrawObjects` | true | Levels, layer entries, SL and TP lines. |
| `InpDrawInFastTester` | false | Also draw in non-visual tester runs (slower). |
| `InpShowDashboard` | true | Dashboard (top-right). |
| `InpDashFontSize` | 9 | Dashboard font size. |
| `InpVisualHistoryBars` | 1500 | Delete drawings older than N bars. |
| `InpDrawSessions` | true | Shade sessions (filter ON only). |
| colours | | Asia / London / NY shading, buy, sell, SL, TP, dashboard background and text. |

### 14. Strategy Tester
| Input | Default | Description |
|---|---|---|
| `InpMinTradesForScore` | 50 | OnTester: fewer trades scale the score down. |
| `InpMaxDDForScore` | 25.0 | OnTester: equity drawdown above this % scales the score down. |

`OnTester()` returns `min(PF, 10) × RecoveryFactor`, scaled by `trades / MinTrades` below the trade minimum and by
`MaxDD / DD` above the drawdown limit. Losing runs stay negative. Use it with **Optimization criterion → Custom max**.

### Dashboard

It shows the status (ACTIVE / WAITING / PAUSED / STOPPED with the reason), the preset and active filters, the HTF bias,
the level mode and current levels, the session and GMT offset, pending and open layers with lots, one line per live leg
(state, filled layers, SL, R), floating P/L, day P/L, drawdown, the spread, signals today against the limit, and the
skip counters by category with the last skip reason. Those counters answer "why is it not trading?" at a glance.

---

## 5. Presets

Set these in the Inputs tab; anything not listed keeps its default.

### A. $50k demo, full ladder (the defaults)
```
InpLotMode=LOTM_FIXED_LADDER   InpLot1..5=0.10/0.20/0.30/0.40/0.90
InpSignalStrictness=STR_BALANCED   InpUseOCO=true   InpLevelMode=LVL_SWING_LEVELS
InpSLMode=SLM_ATR (1.5)   InpTPMode=TPM_PER_LAYER (1/1/2/2/3R)   BE LAYER1 at 1R   trail ATR from 1R
InpMaxRiskPercentPerSignal=5   InpMaxDailyLossPercent=6   InpMaxDrawdownPercent=20
```
A full ladder with an SL of 4.50 risks about $1,275 (2.55%), as in the simulation below.

### B. Small live account (about $100–$500), risk-scaled
```
InpLotMode=LOTM_RISK_SCALED   InpRiskPercentPerSignal=2   InpMaxRiskPercentPerSignal=5
InpSignalStrictness=STR_BALANCED   InpUseOCO=true   InpMaxSignalsPerDay=3
InpBE_Reference=BER_AVERAGE   InpMaxDailyLossPercent=6   InpMaxDrawdownPercent=15
InpMaxMarginUsePercent=50
```
The ladder keeps the 1:2:3:4:9 ratio and is sized to 2% of equity. When even 0.01 lot on the cheapest layer exceeds the
2% target, the EA places **one 0.01-lot layer**, but only if that layer fits under the 5% cap. Otherwise it skips the
signal ("even the minimum lot risks …"). On XAUUSD with a 4.50 SL, 0.01 lot risks $4.50, so a $100 account usually
trades **Layer 1 only at about 2–5% risk**. The smallest full ladder (0.01 / 0.02 / 0.03 / 0.04 / 0.09) risks about $128
with that SL, so it needs about $6,400 at 2%. Below that, rounding down to the volume step leaves out the smaller layers
first. For a tighter risk on small balances, lower `InpSL_ATR_Multiplier` (for example 1.0) or raise the balance.

### C. Conservative
```
InpSignalStrictness=STR_STRICT   InpUseSessionFilter=true   InpAsiaEnabled=false
InpLotMode=LOTM_RISK_SCALED   InpRiskPercentPerSignal=1   InpMaxRiskPercentPerSignal=2
InpMaxSignalsPerDay=2   InpUseLayer5=false   InpBE_Reference=BER_AVERAGE
InpMaxDailyLossPercent=3   InpMaxDrawdownPercent=10   InpUseNewsFilter=true (fill InpNewsTimes weekly)
```
Expect far fewer trades. On the test data, STRICT armed 23 signals against 507 for BALANCED over the same period.

---

## 6. Paper simulations (XAUUSD, $50k, defaults)

Pepperstone XAUUSD: 2 digits, point 0.01, contract 100 oz, so **1.0 price move = $100 per lot** (tick value $1 per 0.01).
Assumed values: ATR(14, M5) = 3.00, spread = 0.20 (20 points). Buffer 0.10 × ATR = 0.30, SL 1.5 × ATR = 4.50, layer
step 0.25 × ATR = 0.75.

### BUY STOP ladder: swing high at 2650.00

| Layer | Entry | Lots | TP (R) | TP price | Risk to SL 2646.00 |
|---|---|---|---|---|---|
| L1 | 2650.00 + 0.30 + 0.20 = **2650.50** | 0.10 | 1R | 2655.00 | 4.50 × 0.10 × 100 = $45 |
| L2 | 2651.25 | 0.20 | 1R | 2655.00 | 5.25 × 0.20 × 100 = $105 |
| L3 | 2652.00 | 0.30 | 2R | 2659.50 | 6.00 × 0.30 × 100 = $180 |
| L4 | 2652.75 | 0.40 | 2R | 2659.50 | 6.75 × 0.40 × 100 = $270 |
| L5 | 2653.50 | 0.90 | 3R | 2664.00 | 7.50 × 0.90 × 100 = $675 |
| | | **1.90** | | | **$1,275 = 2.55%** (< 5% cap, no scaling) |

R = 2650.50 − 2646.00 = 4.50. Every TP is L1 + n × R. The orders expire after 12 M5 bars (1 hour).

**Winning path**
1. Ask reaches 2650.50, so L1 fills. OCO deletes the sell ladder. As price rises, L2 to L5 fill by 2653.50. State: PARTIAL, then ACTIVE.
2. Bid reaches 2655.00 (+1R from L1). L1 and L2 hit their TP: +$45 and +0.20 × 3.75 × 100 = +$75.
   Break-even moves the shared SL to 2650.50 + 0.10 = 2650.60 (state BE). The ATR trail starts at 1R: candidate SL =
   2655.00 − 3.00 = 2652.00, which is better than BE, so SL = 2652.00 (state TRAILING).
3. Bid reaches 2659.50. L3 and L4 hit their TP: +0.30 × 7.50 × 100 = +$225 and +0.40 × 6.75 × 100 = +$270. The trail has moved
   the SL to about 2656.50.
4. Price turns. L5 is stopped at 2656.50: +0.90 × 3.00 × 100 = +$270. The leg is CLOSED at **+$885**. Had price reached
   2664.00 (3R), L5 would have made +$945, for +$1,560 in total.

**Losing paths**
* All five fill and price reverses to 2646.00: **−$1,275** (−2.55%).
* Only L1 and L2 fill, then price reverses to the SL: −$45 − $105 = **−$150**. The SL exit (DEAL_REASON_SL) deletes L3
  to L5 immediately, so they cannot fill afterwards.
* None fill within 12 bars: the orders expire (state EXPIRED), with no cost and no use of the daily signal budget.

### SELL STOP ladder: swing low at 2630.00

Sell stops trigger on Bid, so no spread is added: L1 = 2630.00 − 0.30 = **2629.70**, SL = 2629.70 + 4.50 = **2634.20**,
R = 4.50.

| Layer | Entry | Lots | TP (R) | TP price | Risk to SL 2634.20 |
|---|---|---|---|---|---|
| L1 | 2629.70 | 0.10 | 1R | 2625.20 | $45 |
| L2 | 2628.95 | 0.20 | 1R | 2625.20 | $105 |
| L3 | 2628.20 | 0.30 | 2R | 2620.70 | $180 |
| L4 | 2627.45 | 0.40 | 2R | 2620.70 | $270 |
| L5 | 2626.70 | 0.90 | 3R | 2616.20 | $675 |

**Losing path:** L1 to L3 fill (down to 2628.20), then price rebounds. The buy-to-close SL triggers on Ask 2634.20
(Bid about 2634.00): −$45 − $105 − $180 = **−$330**. L4 and L5 are deleted on the SL exit, and the leg is CLOSED.

**Break-even path (trailing off, to isolate the BE effect):** all fill and Bid falls to 2625.20 (1R). L1 and L2 take
+$45 and +$75, and the SL moves to 2629.70 − 0.10 = 2629.60 (BE). If price then snaps back to 2629.60, L3 to L5 lose
0.30 × 1.40 + 0.40 × 2.15 + 0.90 × 2.90 = $389 (L3 $42, L4 $86, L5 $261). The net is **−$269**, even though the trade
"reached break-even". With the default ATR trail, the SL would already be at about 2628.40 (Ask + 3.00), and the same
snap-back would cost $197 on L3 to L5, for a net of −$77.

### Break-even caveat and the AVERAGE alternative

With `BE_Reference = LAYER1`, the stop goes to Layer 1's entry, but L2 to L5 were filled at worse prices, so a
break-even stop still loses money on them (−$269 in the example above). That is the price of a staggered ladder.
Alternatives:

* `BER_AVERAGE`: BE at the volume-weighted average entry. That entry is further away, so BE triggers later, but a BE
  stop is really flat on the filled layers.
* `BER_EACH`: each position gets its own BE when price is 1R beyond **its** entry. This is the most protective per
  layer, and the latest layers wait longest.
* `SAME_PRICE` spacing: all layers share one entry, so all three references are identical.

---

## 7. Backtest guide

1. **Data:** use your broker's XAUUSD history (Pepperstone server). In the Strategy Tester choose
   **Every tick based on real ticks**. Stop orders and slippage need tick data; "Open prices only" cannot model them.
2. **Settings:** symbol XAUUSD, timeframe M5 (same as `InpEntryTF`), deposit 50,000 USD, leverage as on your account,
   delay *Random delay* for realism. Run at least 6–12 months that include high-volatility news weeks.
3. **Time zone:** the tester has no real GMT. Keep `InpServerGMTOffsetManual = 2` and `InpServerFollowsUSDST = true` for
   Pepperstone. For another broker, set its winter offset and DST rule.
4. **Visual check:** run a single week in visual mode (`InpDrawObjects = true`) and watch for the levels, the five
   pending lines, SL/TP lines, OCO deletions, BE and trail moves, and the dashboard counters.
5. **Logs to grep** in the journal: `ARMED`, `FILL`, `break-even`, `trailing`, `EXPIRED`, `CANCELLED`, `CLOSED`, `FAILED`,
   `Skip [`. There should be no `FAILED` lines on a clean run. Many `Skip [HTF]` lines mean the bias filter is doing its
   job; switch to AGGRESSIVE to compare.
6. **Optimisation** (criterion *Custom max* = OnTester): optimise a few inputs at a time, for example
   `InpSL_ATR_Multiplier` 1.0–2.5, `InpLayerStep_ATR` 0–0.5, `InpTrailATRMultiplier` 0.5–2.0, `InpBE_TriggerR` 0.8–1.5,
   `InpLevelMode`, `InpSignalStrictness`. Always confirm the best set with a forward period (the tester's
   *Forward = 1/3*) before you trust it.
7. **Small account:** repeat the best set with deposit 100–500 and preset B to see how often signals are skipped by the
   minimum lot.

---

## 8. Demo checklist (4–8 weeks before going live)

Week 1 (setup)
- [ ] Startup summary says hedging, the correct filling mode, expiry mode, volume min / step and tick value.
- [ ] Dashboard shows the GMT offset 2 (winter) or 3 (US DST) and the correct session (enable the filter for a day to check it).
- [ ] The first ladder appears with 5 pending orders, comments `SMCSL|S000n|Lk`, SL/TP set on every order.
- [ ] OCO: after a fill, the other side's ladder is deleted within a second.
- [ ] **Restart test:** with pending orders and an open position, close and reopen MT5 (or recompile). The log should
      show the leg recovered with no duplicate orders and BE/trailing continuing.
- [ ] Rollover: pendings are deleted around server midnight and no new orders appear in the window.

Weeks 2–8 (keep a spreadsheet per week)
| Metric | Target / what to watch |
|---|---|
| Signals armed / filled / expired | It trades regularly: several fills per week on BALANCED |
| Profit factor | ≥ 1.3 over the period |
| Max equity drawdown | < 15% (the EA hard-stops at 20%) |
| Average and worst slippage on stop fills | Compare with the tester; > 50 points on news means use the news filter |
| Average R per signal and the win rate per layer | L1/L2 should win most often, L5 least often |
| "BE but net loss" count | If frequent, try `BER_AVERAGE` |
| Days stopped by the daily loss limit | 0–1 per month |
| `FAILED` / broker error lines | 0; investigate any retcode shown |
| Spread skips | Normal around rollover and news only |
| Live versus tester on the same weeks | Fill count and P/L in the same direction |

Go live only after at least 4 weeks with PF ≥ 1.3, DD within limits, no unexplained errors and one successful restart
recovery. Start with preset B or C.

---

## 9. Risks and limitations

* **Slippage and gaps:** stop orders become market orders when triggered. On news or at the weekly open, layers can fill
  far beyond their price, and the shared SL can be gapped. The 5% cap is computed on the planned prices, so real losses
  can exceed it.
* **Correlated layers:** all layers share one SL. A full ladder is one large position entered in steps, not five
  independent trades.
* **Break-even is not risk-free** with LAYER1 (see above).
* **Breakout whipsaws:** in ranges, stop orders fill and reverse. The HTF bias and range filters reduce but do not remove
  that risk.
* **Re-arming:** a valid level is re-armed after each expiry. That gives regular trading, but also repeated order
  placement on quiet days (fine for MT5 brokers, visible in the journal).
* **News list is manual**; the EA does not read an economic calendar.
* **Netting accounts** run in reduced mode (Layer 1 + OCO).
* **Account-wide equity stops** also react to other strategies on the account.
* **Small accounts:** minimum lot granularity means real risk can sit between the target and the cap (see preset B).
* **Tester versus live:** the tester's GMT offset is a rule (manual + US DST). Brokers that change their DST policy need
  the inputs adjusted.

---

## 10. v2 ideas

* Economic calendar integration (MQL5 `CalendarValueHistory`) instead of the manual news list.
* Multi-symbol operation from one chart with a shared risk budget.
* Equity-curve filter (pause after N losing signals, or when equity falls below its moving average).
* Telegram / webhook notifications for fills, BE, stops and daily summaries.
* Partial close at 1R instead of separate TP layers, and per-layer trailing distances.
* Volatility regime switch (ATR percentile) to choose spacing, SL multiple and filters automatically.
* Persist the skip statistics and per-layer results to a CSV for the demo spreadsheet.

---

## 11. Self-review and verification notes

**Checked in the code**
* No order or position is touched unless both its magic and its symbol match. Comments are parsed defensively
  (`SMCSL|S####|L#`, layer 1–5).
* Every send, modify and delete validates stops level, freeze level, normalised prices and volumes, filling mode and
  expiry first. Transient retcodes are retried up to `InpMaxRetries` times. `INVALID_FILL` rotates FOK → IOC → RETURN,
  and `INVALID_EXPIRATION` falls back to GTC with EA-managed expiry.
* The SL only ever improves (BE, trail, SL-sync). Pending layers left behind after an SL improvement are tightened or
  deleted, so a new fill never arrives with a worse SL than the open layers.
* Ladder sizing never exceeds the risk cap, the free-margin share or `SYMBOL_VOLUME_LIMIT`. When nothing fits, the
  signal is skipped with a reason.
* No strings or dynamic arrays in structs. Arrays are series-indexed. The history replay and live bars use the same
  `ProcessBar` code path.
* No placeholders, TODOs or stubs. No external DLLs or web requests. No credentials anywhere.

**Compiled:** MetaEditor 5 (x64, command-line `/compile`), `0 errors, 0 warnings`.

**Strategy Tester smoke tests.** These are *not* performance results. They ran on a synthetic XAUUSD-like custom symbol
(generated random-walk M1 data, 2 digits, contract 100, spread 20 points), because no broker tick history was available in the
build environment. They prove the mechanics only; the balances mean nothing.

| Run | Settings | Armed | Fills | BE | Trail moves | Expired | Closed | Failed orders |
|---|---|---|---|---|---|---|---|---|
| Defaults, $50k | as shipped | 507 | 608 | 101 | 431 | 334 | 140 | 0 |
| No OCO / RANGE_BOX / same price / swing trail | AGGRESSIVE, ALL_SAME_R, BE AVERAGE | 535 | 1045 | 181 | 5 | 324 | 209 | 0 |
| Sessions ON / SESSION_RANGE / OPPOSITE SL / fixed trail | BE EACH | 92 | 27 | 2 | 74 | 58 | 6 | 0 |
| SELL_ONLY / PREV_DAY | AGGRESSIVE | 818 | 98 | 18 | 74 | 761 | 22 | 0 (no buy orders) |
| STRICT | | 23 | 85 | | | | | 0 |
| $100, RISK_SCALED 2% | | 514 | 138 | 2 | 13 | 341 | 138 | 0 (0.01-lot Layer 1, risk $1.76–$3.14 under the $5 cap) |

In these runs, one full signal life-cycle was traced end to end: five layers filled, BE, trailing, TP on L1 and L2, the
trailed SL closing the rest, then CLOSED. Broker-side expiry led to EXPIRED. An `INVALID_EXPIRATION` rejection was
re-sent as GTC, and pendings were deleted after SL exits. Restart recovery cannot run in the tester; it is the first item
on the demo checklist.
