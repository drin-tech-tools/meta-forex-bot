//+------------------------------------------------------------------+
//|                                                     AB_Tests.mqh |
//|  Deterministic self-tests for the ladder math and trailing entry. |
//|  Run from OnInit when SelfTest is on. No orders are sent.         |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Tests.mqh          |
//+------------------------------------------------------------------+
#ifndef SMCAB_TESTS_MQH
#define SMCAB_TESTS_MQH

#include "AB_RiskManager.mqh"
#include "AB_RSILadder.mqh"

//--- One assertion. Returns 1 on failure so the caller can count them.
int AB_Expect(const bool ok, const string name, string &report)
  {
   if(ok)
     {
      report += "PASS " + name + "\n";
      return(0);
     }
   report += "FAIL " + name + "\n";
   return(1);
  }

bool AB_Near(const double a, const double b, const double tol)
  {
   return(MathAbs(a - b) <= tol);
  }

bool AB_NonDecreasing(const double &lots[], const bool &on[])
  {
   int prev = -1;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(!on[i])
         continue;
      if(prev >= 0 && lots[prev] > lots[i] + 1e-8)
         return(false);
      prev = i;
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Full self-test. Returns the number of failed checks.              |
//+------------------------------------------------------------------+
int AB_RunSelfTests(string &report)
  {
   report = "";
   int fails = 0;
   SABVolRules vol;
   vol.vmin = 0.01;
   vol.vmax = 100.0;
   vol.vstep = 0.01;

   double w[AB_LAYERS];
   bool   on[AB_LAYERS];
   double rpl[AB_LAYERS];
   double lots[AB_LAYERS];
   for(int i = 0; i < AB_LAYERS; i++)
     {
      w[i] = AB_LayerWeight(i);
      on[i] = true;
      rpl[i] = 450.0;
     }

   //--- $50k, 2% target, 5% cap, equal risk per lot: lots follow 1:2:3:4:9 and L1 is smallest
   double risk = 0.0;
   string why = "";
   bool ok = AB_SizeScaled(1000.0, 2500.0, w, rpl, on, vol, lots, risk, why);
   fails += AB_Expect(ok, "scaled 50k places a ladder", report);
   fails += AB_Expect(AB_NonDecreasing(lots, on), "scaled 50k lots are non-decreasing", report);
   fails += AB_Expect(lots[0] > 0.0 && lots[4] >= lots[0] * 8.0 - 1e-9, "scaled 50k keeps L5 >= 8 x L1", report);
   fails += AB_Expect(risk > 500.0 && risk <= 1000.0 + 1e-6, "scaled 50k risk is within the 2% budget", report);
   fails += AB_Expect(AB_Near(lots[0], 0.11, 1e-9) && AB_Near(lots[4], 1.05, 1e-9),
                      "scaled 50k lots are 0.11 .. 1.05", report);

   //--- risk per lot grows with distance; weights still dominate, so L1 stays the smallest
   double rpl2[AB_LAYERS] = {360.0, 420.0, 480.0, 540.0, 600.0};
   ok = AB_SizeScaled(1000.0, 2500.0, w, rpl2, on, vol, lots, risk, why);
   fails += AB_Expect(ok && lots[0] <= lots[1] && lots[1] <= lots[2] && lots[3] <= lots[4],
                      "wider stops do not put the biggest lot on layer 1", report);
   fails += AB_Expect(AB_Near(lots[0], 0.09, 1e-9) && AB_Near(lots[4], 0.88, 1e-9),
                      "scaled wider-stop lots are 0.09 .. 0.88", report);

   //--- $100 account: one 0.01 lot, risk 4.50 under the $5 cap
   ok = AB_SizeScaled(2.0, 5.0, w, rpl, on, vol, lots, risk, why);
   fails += AB_Expect(ok && AB_Near(lots[0], 0.01, 1e-9) && lots[1] == 0.0 && lots[4] == 0.0,
                      "100 USD account falls back to 0.01 on layer 1", report);
   fails += AB_Expect(ok && risk <= 5.0 + 1e-6, "100 USD fallback stays under the 5% cap", report);

   //--- minimum lot itself blows the cap: the side is skipped
   double huge[AB_LAYERS] = {2000.0, 2000.0, 2000.0, 2000.0, 2000.0};
   ok = AB_SizeScaled(2.0, 5.0, w, huge, on, vol, lots, risk, why);
   fails += AB_Expect(!ok && StringFind(why, "minimum lot") >= 0, "oversized stop is skipped", report);

   //--- a broken lot array is repaired without increasing any lot
   double broken[AB_LAYERS] = {0.30, 0.10, 0.40, 0.05, 0.90};
   AB_EnforceNonDecreasing(broken, on, vol);
   fails += AB_Expect(AB_NonDecreasing(broken, on) && broken[0] <= 0.05 + 1e-9 && AB_Near(broken[4], 0.90, 1e-9),
                      "monotonic repair only lowers earlier lots", report);

   //--- fixed lots under the cap are unchanged; over the cap they scale down
   double fixed[AB_LAYERS] = {0.10, 0.20, 0.30, 0.40, 0.90};
   ok = AB_SizeFixed(fixed, on, rpl, vol, 2000.0, lots, risk, why);
   fails += AB_Expect(ok && AB_Near(lots[0], 0.10, 1e-9) && AB_Near(lots[4], 0.90, 1e-9),
                      "fixed ladder is kept when it fits the cap", report);

   //--- trailing entry: initial buy stop is the closer of the level and ask+distance
   bool placeable = false;
   double px = AB_TrailBuy(2650.0, 2660.0, 1.8, 0.2, 0.0, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2651.8, 1e-6), "buy trail starts 0.6 ATR above price", report);

   //--- a rally must not drag the buy stop up (that would move it away from price)
   px = AB_TrailBuy(2655.0, 2660.0, 1.8, 0.2, 2651.8, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2651.8, 1e-6), "buy trail does not move away on a rally", report);

   //--- a pullback moves the buy stop down, toward price
   px = AB_TrailBuy(2648.0, 2660.0, 1.8, 0.2, 2651.8, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2649.8, 1e-6), "buy trail follows a pullback", report);

   //--- the level caps the distance: a near level beats the 0.6 ATR trail
   px = AB_TrailBuy(2650.0, 2650.4, 1.8, 0.2, 0.0, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2650.4, 1e-6), "buy trail never sits beyond the level", report);

   px = AB_TrailSell(2650.0, 2640.0, 1.8, 0.2, 0.0, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2648.2, 1e-6), "sell trail starts 0.6 ATR below price", report);
   px = AB_TrailSell(2645.0, 2640.0, 1.8, 0.2, 2648.2, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2648.2, 1e-6), "sell trail does not move away on a drop", report);
   px = AB_TrailSell(2652.0, 2640.0, 1.8, 0.2, 2648.2, 0.1, placeable);
   fails += AB_Expect(placeable && AB_Near(px, 2650.2, 1e-6), "sell trail follows price up", report);

   //--- RSI ladder: ordering, a one-bar jump, the 1:3:9:27:81 ratio, and SL/TP
   double wR[AB_LAYERS];
   for(int i = 0; i < AB_LAYERS; i++)
      wR[i] = AB_RSIWeight(i);
   fails += AB_Expect(AB_Near(wR[0], 1.0, 1e-9) && AB_Near(wR[1], 3.0, 1e-9) && AB_Near(wR[2], 9.0, 1e-9) &&
                      AB_Near(wR[3], 27.0, 1e-9) && AB_Near(wR[4], 81.0, 1e-9),
                      "RSI weights are 1:3:9:27:81", report);

   double buyOk[AB_LAYERS] = {35.0, 30.0, 25.0, 20.0, 10.0};
   double sellOk[AB_LAYERS] = {60.0, 65.0, 70.0, 75.0, 90.0};
   double buyBad[AB_LAYERS] = {30.0, 35.0, 25.0, 20.0, 10.0};
   bool allOn[AB_LAYERS] = {true, true, true, true, true};
   string rsiWhy = "";
   fails += AB_Expect(AB_RSILevelsValid(buyOk, sellOk, allOn, allOn, 50.0, 50.0, rsiWhy),
                      "default RSI levels are ordered", report);
   fails += AB_Expect(!AB_RSILevelsValid(buyBad, sellOk, allOn, allOn, 50.0, 50.0, rsiWhy) &&
                      StringFind(rsiWhy, "descending") >= 0,
                      "unordered buy levels are rejected", report);

   bool none[AB_LAYERS] = {false, false, false, false, false};
   bool hit[AB_LAYERS];
   AB_RSICrosses(1, 40.0, 24.0, buyOk, allOn, none, hit);
   fails += AB_Expect(hit[0] && hit[1] && hit[2] && !hit[3] && !hit[4],
                      "RSI jump 40 to 24 fires the first three buy levels", report);
   AB_RSICrosses(-1, 55.0, 72.0, sellOk, allOn, none, hit);
   fails += AB_Expect(hit[0] && hit[1] && hit[2] && !hit[3] && !hit[4],
                      "RSI jump 55 to 72 fires the first three sell levels", report);

   double rplR[AB_LAYERS] = {100.0, 100.0, 100.0, 100.0, 100.0};
   double lotsR[AB_LAYERS];
   double riskR = 0.0;
   string whyR = "";
   ok = AB_SizeScaled(1210.0, 5000.0, wR, rplR, allOn, vol, lotsR, riskR, whyR);
   fails += AB_Expect(ok && AB_Near(lotsR[0], 0.10, 1e-9) && AB_Near(lotsR[1], 0.30, 1e-9) &&
                      AB_Near(lotsR[2], 0.90, 1e-9) && AB_Near(lotsR[3], 2.70, 1e-9) &&
                      AB_Near(lotsR[4], 8.10, 1e-9) && AB_NonDecreasing(lotsR, allOn),
                      "RISK_SCALED RSI ratio stays ascending", report);

   double slClamp = AB_RSIStop(1, 2650.4, 1.0, 1.0, 2650.0, 1.0);
   fails += AB_Expect(AB_Near(slClamp, 2649.0, 1e-6), "basket SL stays at least 1 ATR from the newest entry", report);
   double slFar = AB_RSIStop(1, 2649.2, 1.0, 1.0, 2650.0, 1.0);
   fails += AB_Expect(AB_Near(slFar, 2648.2, 1e-6), "a farther structural stop is kept", report);
   double slSell = AB_RSIStop(-1, 2660.0, 3.0, 1.0, 2655.0, 1.0);
   fails += AB_Expect(AB_Near(slSell, 2663.0, 1e-6), "sell basket SL is mirrored", report);
   fails += AB_Expect(AB_Near(AB_RSITP(1, 2650.0, 2647.0, 2.0), 2656.0, 1e-6),
                      "layer TP is entry plus R times the multiple", report);
   fails += AB_Expect(AB_RSITP(1, 2650.0, 2651.0, 1.0) == 0.0, "a stop on the wrong side has no TP", report);

   //--- A daily-loss halt must flatten any open position and any pending order.
   fails += AB_Expect(AB_DailyLossShouldFlatten(true, true, true, false),
                      "daily loss with a position flattens", report);
   fails += AB_Expect(AB_DailyLossShouldFlatten(true, true, false, true),
                      "daily loss with a pending order flattens", report);
   fails += AB_Expect(!AB_DailyLossShouldFlatten(true, false, true, true),
                      "daily loss leaves exposure when the close switch is off", report);
   fails += AB_Expect(!AB_DailyLossShouldFlatten(false, true, true, true),
                      "no flatten when the daily limit is not hit", report);
   fails += AB_Expect(!AB_DailyLossShouldFlatten(true, true, false, false),
                      "daily loss with nothing open does not request a flatten", report);

   fails += AB_Expect(AB_Near(AB_ReversalGivebackPips(3.0, 0.10, 0.50, 10.0, 25.0), 15.0, 1e-6),
                      "ATR 3.00 gives back 15 pips", report);
   fails += AB_Expect(AB_Near(AB_ReversalGivebackPips(1.5, 0.10, 0.50, 10.0, 25.0), 10.0, 1e-6),
                      "a quiet ATR clamps the giveback to 10 pips", report);
   fails += AB_Expect(AB_Near(AB_ReversalGivebackPips(8.0, 0.10, 0.50, 10.0, 25.0), 25.0, 1e-6),
                      "a fast ATR clamps the giveback to 25 pips", report);
   fails += AB_Expect(AB_Near(AB_ReversalGivebackPips(0.0, 0.10, 0.50, 10.0, 25.0), 15.0, 1e-6),
                      "a missing ATR uses 15 pips", report);
   fails += AB_Expect(AB_ReversalGivebackPips(3.0, 0.0, 0.50, 10.0, 25.0) == 0.0,
                      "a missing pip size skips the exit", report);

   double l1 = 3785.32;
   double pip = 0.10;
   datetime barHi = D'2026.12.08 09:00:00';
   int m5 = 300;
   double ext40 = l1 + 4.00;
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext40, ext40 - 1.60, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 1,
                      "a 16-pip drop from a 40-pip peak banks the trade", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext40, ext40 - 1.00, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 0,
                      "a 10-pip drop from a 40-pip peak holds for 1R", report);
   double ext50 = l1 + 5.00;
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext50, ext50 - 1.60, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 1,
                      "a drop from a 50-pip peak banks above the old 25-pip ceiling", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, l1 + 1.60, l1, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 0,
                      "a peak under 17 pips is left to the stop", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, l1 + 3.00, l1 + 1.40, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 1,
                      "a giveback already under 17 pips still closes", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, l1 + 2.00, l1 - 0.50, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 1,
                      "a giveback that is already negative still closes", report);
   double sellExt = l1 - 4.00;
   fails += AB_Expect(AB_DynamicReversalExit(-1, l1, sellExt, sellExt + 1.60, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 1,
                      "a sell banks a 16-pip bounce from its best price", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext40, ext40 - 0.50, pip, 17.0, 15.0, barHi, barHi + 3 * m5, m5, 2) == 2,
                      "two quiet M5 candles after the best price bank the trade", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext40, ext40 - 0.50, pip, 17.0, 15.0, barHi, barHi + 2 * m5, m5, 2) == 0,
                      "one quiet M5 candle holds", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext40, ext40 - 0.50, pip, 17.0, 15.0, barHi, barHi, m5, 2) == 0,
                      "a new best price on the current candle resets the stall", report);
   fails += AB_Expect(AB_DynamicReversalExit(1, l1, ext40, ext40 - 0.50, pip, 17.0, 15.0, 0, barHi + 3 * m5, m5, 2) == 0,
                      "a missing extreme clock does not stall", report);

   return(fails);
  }

#endif // SMCAB_TESTS_MQH
