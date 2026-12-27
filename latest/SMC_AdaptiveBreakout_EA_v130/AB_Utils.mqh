//+------------------------------------------------------------------+
//|                                                     AB_Utils.mqh |
//|  SMC_AdaptiveBreakout_EA - logging, time, number and drawing helpers.    |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Utils.mqh                 |
//+------------------------------------------------------------------+
#ifndef SMCAB_UTILS_MQH
#define SMCAB_UTILS_MQH

#include "AB_Config.mqh"

//+------------------------------------------------------------------+
//| Global switches shared by all modules                             |
//+------------------------------------------------------------------+
bool g_AB_Draw    = true;   // master switch for chart objects (off = faster backtests)
bool g_AB_Verbose = true;   // extra logging

//+------------------------------------------------------------------+
//| Logging                                                           |
//+------------------------------------------------------------------+
//--- Always printed to the Experts tab.
void AB_Log(const string msg)
  {
   Print("[SMC_AB] ", msg);
  }

//--- Printed only when verbose logging is on.
void AB_LogV(const string msg)
  {
   if(g_AB_Verbose)
      Print("[SMC_AB] ", msg);
  }

//--- True only when the daily-loss halt must close positions and delete pendings.
//    hasPosition or hasPending is the exposure that would otherwise be left open.
bool AB_DailyLossShouldFlatten(const bool dailyHit, const bool closeOnDailyLoss,
                               const bool hasPosition, const bool hasPending)
  {
   return(dailyHit && closeOnDailyLoss && (hasPosition || hasPending));
  }

//--- Giveback in pips. Half of ATR on a normal day, clamped. 0 means the caller skips the exit.
//    A missing ATR uses 15 pips, still clamped into [minPips, maxPips].
double AB_ReversalGivebackPips(const double atr, const double pipSize, const double atrFraction,
                               const double minPips, const double maxPips)
  {
   if(pipSize <= 0.0 || minPips <= 0.0 || maxPips < minPips)
      return(0.0);
   double raw = 15.0;
   if(atr > 0.0 && atrFraction > 0.0)
      raw = atrFraction * atr / pipSize;
   if(raw < minPips)
      raw = minPips;
   if(raw > maxPips)
      raw = maxPips;
   return(raw);
  }

//--- 0 hold, 1 giveback from the best price, 2 two quiet candles after that best price.
//    Armed only after the best price has reached armPips. Open profit may be above the
//    old 25-pip ceiling, below armPips, or negative. dir is +1 buy, -1 sell.
int AB_DynamicReversalExit(const int dir, const double l1Entry, const double extreme, const double px,
                           const double pipSize, const double armPips, const double givebackPips,
                           const datetime extremeBar, const datetime barTime, const int periodSeconds,
                           const int stallBars)
  {
   if(dir == 0 || pipSize <= 0.0 || l1Entry <= 0.0 || extreme <= 0.0 || armPips <= 0.0 || givebackPips <= 0.0)
      return(0);
   double favored = (extreme - l1Entry) * dir / pipSize;
   if(favored + 1e-8 < armPips)
      return(0);
   double giveback = (extreme - px) * dir / pipSize;
   if(giveback + 1e-8 >= givebackPips)
      return(1);
   if(extremeBar <= 0 || barTime <= 0 || periodSeconds <= 0 || stallBars <= 0)
      return(0);
   long barsAfter = ((long)barTime - (long)extremeBar) / (long)periodSeconds;
   if(barsAfter >= (long)stallBars + 1)
      return(2);
   return(0);
  }

//+------------------------------------------------------------------+
//| Time helpers                                                      |
//+------------------------------------------------------------------+
//--- Current broker server time (simulated time in the Strategy Tester).
datetime AB_ServerNow()
  {
   datetime t = TimeTradeServer();
   if(t <= 0)
      t = TimeCurrent();
   return(t);
  }

//--- True in the Strategy Tester (single run or optimization).
bool AB_IsTester()
  {
   return(MQLInfoInteger(MQL_TESTER) != 0 || MQLInfoInteger(MQL_OPTIMIZATION) != 0);
  }

//--- Server midnight of the day containing t.
datetime AB_DayStart(const datetime t)
  {
   return(t - (datetime)(t % 86400));
  }

//--- "HH:MM" -> minutes after midnight, or -1 if the text is not a valid time.
int AB_ParseHHMM(const string text)
  {
   string parts[];
   string clean = text;
   StringTrimLeft(clean);
   StringTrimRight(clean);
   if(StringSplit(clean, ':', parts) != 2)
      return(-1);
   for(int p = 0; p < 2; p++)
     {
      int len = StringLen(parts[p]);
      if(len < 1 || len > 2)
         return(-1);
      for(int c = 0; c < len; c++)
        {
         ushort ch = StringGetCharacter(parts[p], c);
         if(ch < '0' || ch > '9')
            return(-1);
        }
     }
   int hh = (int)StringToInteger(parts[0]);
   int mm = (int)StringToInteger(parts[1]);
   if(hh < 0 || hh > 24 || mm < 0 || mm > 59 || (hh == 24 && mm != 0))
      return(-1);
   return(hh * 60 + mm);
  }

//--- Minutes after midnight -> "HH:MM".
string AB_MinutesToText(const int minutes)
  {
   int m = ((minutes % 1440) + 1440) % 1440;
   return(StringFormat("%02d:%02d", m / 60, m % 60));
  }

//--- PERIOD_M5 -> "M5".
string AB_TFText(const ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   StringReplace(s, "PERIOD_", "");
   return(s);
  }

string AB_TrendText(const ENUM_AB_TREND t)
  {
   if(t == ABT_BULLISH)
      return("Bullish");
   if(t == ABT_BEARISH)
      return("Bearish");
   return("Undefined");
  }

string AB_DirText(const int dir)
  {
   return(dir > 0 ? "BUY" : "SELL");
  }

string AB_LegStateText(const ENUM_AB_LEG_STATE s)
  {
   switch(s)
     {
      case AB_LEG_ARMED:       return("ARMED");
      case AB_LEG_TRAIL_ENTRY: return("TRAILING_ENTRY");
      case AB_LEG_PARTIAL:     return("PARTIAL_FILL");
      case AB_LEG_ACTIVE:      return("ACTIVE");
      case AB_LEG_BE:          return("BREAKEVEN");
      case AB_LEG_TRAILING:    return("TRAILING");
      case AB_LEG_CLOSED:      return("CLOSED");
      case AB_LEG_EXPIRED:     return("EXPIRED");
      case AB_LEG_CANCELLED:   return("CANCELLED");
      default:                 return("IDLE");
     }
  }

//+------------------------------------------------------------------+
//| Trailing-entry price. The stop stays at `dist` from the market    |
//| but never further out than `anchor` (the breakout level). It only |
//| moves toward price: buy stops only decrease, sell stops only rise.|
//| current <= 0 means there is no order yet. placeable is false when |
//| the result would not be a valid stop beyond the quote.            |
//+------------------------------------------------------------------+
double AB_TrailBuy(const double ask, const double anchor, const double dist, const double minDist,
                   const double current, const double minStep, bool &placeable)
  {
   placeable = false;
   if(ask <= 0.0 || dist <= 0.0)
      return(current);
   double ceiling = (anchor > ask) ? anchor : (ask + dist);
   double desired = ask + dist;
   if(desired > ceiling)
      desired = ceiling;
   //--- stops/freeze distance cannot push the stop through the breakout level
   if(desired < ask + minDist)
     {
      if(ask + minDist > ceiling)
         return(current);
      desired = ask + minDist;
     }
   if(desired <= ask)
      return(current);
   placeable = true;
   if(current <= 0.0)
      return(desired);
   if(desired < current - minStep)
      return(desired);
   return(current);
  }

//--- Mirror of AB_TrailBuy for a sell stop (below the bid).
double AB_TrailSell(const double bid, const double anchor, const double dist, const double minDist,
                    const double current, const double minStep, bool &placeable)
  {
   placeable = false;
   if(bid <= 0.0 || dist <= 0.0)
      return(current);
   double floorPx = (anchor > 0.0 && anchor < bid) ? anchor : (bid - dist);
   double desired = bid - dist;
   if(desired < floorPx)
      desired = floorPx;
   if(desired > bid - minDist)
     {
      if(bid - minDist < floorPx)
         return(current);
      desired = bid - minDist;
     }
   if(desired >= bid)
      return(current);
   placeable = true;
   if(current <= 0.0)
      return(desired);
   if(desired > current + minStep)
      return(desired);
   return(current);
  }

//+------------------------------------------------------------------+
//| Number helpers                                                    |
//+------------------------------------------------------------------+
//--- Decimals needed to print a volume step (0.01 -> 2, 0.1 -> 1, 1 -> 0).
int AB_VolumeDigits(const double step)
  {
   int    d = 0;
   double s = step;
   while(d < 8 && MathAbs(s - MathRound(s)) > 1e-9)
     {
      s *= 10.0;
      d++;
     }
   return(d);
  }

//--- a / b, or fallback when b is (almost) zero. Prevents division by zero everywhere.
double AB_SafeDiv(const double a, const double b, const double fallback = 0.0)
  {
   if(MathAbs(b) < 1e-12)
      return(fallback);
   return(a / b);
  }

//--- Round a price to the symbol's tick size and digits.
double AB_NormalizePrice(const string symbol, const double price)
  {
   double tick   = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   int    digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(tick <= 0.0)
      return(NormalizeDouble(price, digits));
   return(NormalizeDouble(MathRound(price / tick) * tick, digits));
  }

//+------------------------------------------------------------------+
//| Chart drawing helpers. All do nothing when drawing is disabled.   |
//| Each call creates the object if missing, then (re)sets every      |
//| property, so the same name can be redrawn every bar.              |
//+------------------------------------------------------------------+
void AB_DrawRect(const string name, const datetime t1, const double p1, const datetime t2, const double p2,
                 const color clr, const bool fill, const bool back)
  {
   if(!g_AB_Draw)
      return;
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, p1, t2, p2))
      return;
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t1);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p1);
   ObjectSetInteger(0, name, OBJPROP_TIME, 1, t2);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 1, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FILL, fill);
   ObjectSetInteger(0, name, OBJPROP_BACK, back);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void AB_DrawTrend(const string name, const datetime t1, const double p1, const datetime t2, const double p2,
                  const color clr, const ENUM_LINE_STYLE style, const int width)
  {
   if(!g_AB_Draw)
      return;
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2))
      return;
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t1);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p1);
   ObjectSetInteger(0, name, OBJPROP_TIME, 1, t2);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 1, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void AB_DrawText(const string name, const datetime t, const double p, const string text,
                 const color clr, const ENUM_ANCHOR_POINT anchor, const int fontSize)
  {
   if(!g_AB_Draw)
      return;
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_TEXT, 0, t, p))
      return;
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void AB_DrawArrow(const string name, const datetime t, const double p, const int code,
                  const color clr, const ENUM_ARROW_ANCHOR anchor)
  {
   if(!g_AB_Draw)
      return;
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_ARROW, 0, t, p))
      return;
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, p);
   ObjectSetInteger(0, name, OBJPROP_ARROWCODE, code);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

//--- Horizontal segment with a small label at its right end.
void AB_DrawLevel(const string name, const datetime t1, const datetime t2, const double price,
                  const string label, const color clr, const ENUM_LINE_STYLE style)
  {
   AB_DrawTrend(name, t1, price, t2, price, clr, style, 1);
   AB_DrawText(name + "_T", t2, price, label, clr, ANCHOR_LEFT, 7);
  }

//--- Delete one object (and its "_T" label) if it exists.
void AB_DeleteLevel(const string name)
  {
   if(ObjectFind(0, name) >= 0)
      ObjectDelete(0, name);
   if(ObjectFind(0, name + "_T") >= 0)
      ObjectDelete(0, name + "_T");
  }

//--- Delete EA objects (not the dashboard) whose newest anchor time is older than cutoff.
void AB_PruneOldObjects(const datetime cutoff)
  {
   if(!g_AB_Draw || cutoff <= 0)
      return;
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
     {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, SMCAB_PREFIX) != 0 || StringFind(name, SMCAB_DASH_PREFIX) == 0)
         continue;
      ENUM_OBJECT type   = (ENUM_OBJECT)ObjectGetInteger(0, name, OBJPROP_TYPE);
      if(type == OBJ_LABEL || type == OBJ_RECTANGLE_LABEL)
         continue;
      datetime    newest = (datetime)ObjectGetInteger(0, name, OBJPROP_TIME, 0);
      if(type == OBJ_TREND || type == OBJ_RECTANGLE)
        {
         datetime t2 = (datetime)ObjectGetInteger(0, name, OBJPROP_TIME, 1);
         if(t2 > newest)
            newest = t2;
        }
      if(newest > 0 && newest < cutoff)
         ObjectDelete(0, name);
     }
  }

#endif // SMCAB_UTILS_MQH
