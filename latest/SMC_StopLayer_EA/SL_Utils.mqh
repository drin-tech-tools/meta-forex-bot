//+------------------------------------------------------------------+
//|                                                     SL_Utils.mqh |
//|  SMC_StopLayer_EA - logging, time, number and drawing helpers.    |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Utils.mqh                 |
//+------------------------------------------------------------------+
#ifndef SMCSL_UTILS_MQH
#define SMCSL_UTILS_MQH

#include "SL_Config.mqh"

//+------------------------------------------------------------------+
//| Global switches shared by all modules                             |
//+------------------------------------------------------------------+
bool g_SL_Draw    = true;   // master switch for chart objects (off = faster backtests)
bool g_SL_Verbose = true;   // extra logging

//+------------------------------------------------------------------+
//| Logging                                                           |
//+------------------------------------------------------------------+
//--- Always printed to the Experts tab.
void SL_Log(const string msg)
  {
   Print("[SMC_SL] ", msg);
  }

//--- Printed only when verbose logging is on.
void SL_LogV(const string msg)
  {
   if(g_SL_Verbose)
      Print("[SMC_SL] ", msg);
  }

//+------------------------------------------------------------------+
//| Time helpers                                                      |
//+------------------------------------------------------------------+
//--- Current broker server time (simulated time in the Strategy Tester).
datetime SL_ServerNow()
  {
   datetime t = TimeTradeServer();
   if(t <= 0)
      t = TimeCurrent();
   return(t);
  }

//--- True in the Strategy Tester (single run or optimization).
bool SL_IsTester()
  {
   return(MQLInfoInteger(MQL_TESTER) != 0 || MQLInfoInteger(MQL_OPTIMIZATION) != 0);
  }

//--- Server midnight of the day containing t.
datetime SL_DayStart(const datetime t)
  {
   return(t - (datetime)(t % 86400));
  }

//--- "HH:MM" -> minutes after midnight, or -1 if the text is not a valid time.
int SL_ParseHHMM(const string text)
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
string SL_MinutesToText(const int minutes)
  {
   int m = ((minutes % 1440) + 1440) % 1440;
   return(StringFormat("%02d:%02d", m / 60, m % 60));
  }

//--- PERIOD_M5 -> "M5".
string SL_TFText(const ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   StringReplace(s, "PERIOD_", "");
   return(s);
  }

string SL_TrendText(const ENUM_SL_TREND t)
  {
   if(t == SLT_BULLISH)
      return("Bullish");
   if(t == SLT_BEARISH)
      return("Bearish");
   return("Undefined");
  }

string SL_DirText(const int dir)
  {
   return(dir > 0 ? "BUY" : "SELL");
  }

string SL_LegStateText(const ENUM_SL_LEG_STATE s)
  {
   switch(s)
     {
      case LEG_PENDING:   return("PENDING");
      case LEG_PARTIAL:   return("PARTIALLY_FILLED");
      case LEG_ACTIVE:    return("ACTIVE");
      case LEG_BE:        return("BE");
      case LEG_TRAILING:  return("TRAILING");
      case LEG_CLOSED:    return("CLOSED");
      case LEG_EXPIRED:   return("EXPIRED");
      case LEG_CANCELLED: return("CANCELLED");
      default:            return("IDLE");
     }
  }

//+------------------------------------------------------------------+
//| Number helpers                                                    |
//+------------------------------------------------------------------+
//--- Decimals needed to print a volume step (0.01 -> 2, 0.1 -> 1, 1 -> 0).
int SL_VolumeDigits(const double step)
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
double SL_SafeDiv(const double a, const double b, const double fallback = 0.0)
  {
   if(MathAbs(b) < 1e-12)
      return(fallback);
   return(a / b);
  }

//--- Round a price to the symbol's tick size and digits.
double SL_NormalizePrice(const string symbol, const double price)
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
void SL_DrawRect(const string name, const datetime t1, const double p1, const datetime t2, const double p2,
                 const color clr, const bool fill, const bool back)
  {
   if(!g_SL_Draw)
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

void SL_DrawTrend(const string name, const datetime t1, const double p1, const datetime t2, const double p2,
                  const color clr, const ENUM_LINE_STYLE style, const int width)
  {
   if(!g_SL_Draw)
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

void SL_DrawText(const string name, const datetime t, const double p, const string text,
                 const color clr, const ENUM_ANCHOR_POINT anchor, const int fontSize)
  {
   if(!g_SL_Draw)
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

void SL_DrawArrow(const string name, const datetime t, const double p, const int code,
                  const color clr, const ENUM_ARROW_ANCHOR anchor)
  {
   if(!g_SL_Draw)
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
void SL_DrawLevel(const string name, const datetime t1, const datetime t2, const double price,
                  const string label, const color clr, const ENUM_LINE_STYLE style)
  {
   SL_DrawTrend(name, t1, price, t2, price, clr, style, 1);
   SL_DrawText(name + "_T", t2, price, label, clr, ANCHOR_LEFT, 7);
  }

//--- Delete one object (and its "_T" label) if it exists.
void SL_DeleteLevel(const string name)
  {
   if(ObjectFind(0, name) >= 0)
      ObjectDelete(0, name);
   if(ObjectFind(0, name + "_T") >= 0)
      ObjectDelete(0, name + "_T");
  }

//--- Delete EA objects (not the dashboard) whose newest anchor time is older than cutoff.
void SL_PruneOldObjects(const datetime cutoff)
  {
   if(!g_SL_Draw || cutoff <= 0)
      return;
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
     {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, SMCSL_PREFIX) != 0 || StringFind(name, SMCSL_DASH_PREFIX) == 0)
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

#endif // SMCSL_UTILS_MQH
