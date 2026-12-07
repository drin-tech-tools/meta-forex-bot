//+------------------------------------------------------------------+
//|                                                   AB_Signals.mqh |
//|  Presets, optional SMC filters, and the layer price plan.         |
//|  Momentum is not a filter: the caller only uses it to pick the    |
//|  trailing distance.                                                |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Signals.mqh        |
//+------------------------------------------------------------------+
#ifndef SMCAB_SIGNALS_MQH
#define SMCAB_SIGNALS_MQH

#include "AB_Bias.mqh"

struct SABPlanConfig
  {
   double            entryBufferATR;
   bool              addSpreadToBuy;
   double            layerStepATR;
   ENUM_AB_SL_MODE   slMode;
   double            slAtrMult;
   int               slFixedPoints;
   double            slOppBufferATR;
   ENUM_AB_TP_MODE   tpMode;
   double            tpR[AB_LAYERS];
   int               sameR;
   bool              layerOn[AB_LAYERS];
  };

//--- Preset -> filter set. Custom mode returns the caller's own set unchanged.
SABFilterSet AB_ResolveFilters(const ENUM_AB_PRESET preset, const bool custom, const SABFilterSet &customSet)
  {
   if(custom)
      return(customSet);
   SABFilterSet f;
   f.momentum = false;
   f.rsi = false;
   f.fvg = false;
   f.ob = false;
   f.sweep = false;
   f.bos = false;
   f.mode = BIAS_FAST;
   f.action = BA_REDUCE;
   if(preset == PRE_AGGRESSIVE)
     {
      f.mode   = BIAS_NONE;
      f.action = BA_IGNORE;
      return(f);
     }
   if(preset == PRE_STRICT)
     {
      f.mode     = BIAS_STRUCT_OVERRIDE;
      f.action   = BA_BLOCK;
      f.momentum = true;
      f.rsi      = true;
      f.fvg      = true;
      f.ob       = true;
      f.sweep    = true;
      f.bos      = true;
      return(f);
     }
   f.momentum = true;
   f.rsi      = true;
   return(f);
  }

string AB_FilterText(const SABFilterSet &f)
  {
   string s = AB_BiasModeText(f.mode) + "/" + AB_BiasActionText(f.action);
   if(f.momentum) s += "+MOM";
   if(f.rsi)      s += "+RSI";
   if(f.bos)      s += "+BOS";
   if(f.fvg)      s += "+FVG";
   if(f.ob)       s += "+OB";
   if(f.sweep)    s += "+SWEEP";
   return(s);
  }

//--- Bullish FVG: low of bar s is above high of bar s+2, and no newer bar has traded back into the gap.
bool AB_HasFreshFVG(const string symbol, const ENUM_TIMEFRAMES tf, const int dir, const int lookback, const double minSize)
  {
   int n = MathMax(3, lookback);
   for(int s = 1; s <= n; s++)
     {
      double near  = (dir > 0) ? iLow(symbol, tf, s)  : iHigh(symbol, tf, s);
      double far   = (dir > 0) ? iHigh(symbol, tf, s + 2) : iLow(symbol, tf, s + 2);
      if(near <= 0.0 || far <= 0.0)
         continue;
      double gap = (dir > 0) ? (near - far) : (far - near);
      if(gap < minSize)
         continue;
      bool mitigated = false;
      for(int j = 1; j < s; j++)
        {
         double probe = (dir > 0) ? iLow(symbol, tf, j) : iHigh(symbol, tf, j);
         if((dir > 0 && probe <= near) || (dir < 0 && probe >= near))
           {
            mitigated = true;
            break;
           }
        }
      if(!mitigated)
         return(true);
     }
   return(false);
  }

//--- A bearish candle whose high was later closed through (bullish OB), and price has not closed back through it.
bool AB_HasOrderBlock(const string symbol, const ENUM_TIMEFRAMES tf, const int dir, const int lookback)
  {
   int n = MathMax(3, lookback);
   for(int s = 2; s <= n; s++)
     {
      double open  = iOpen(symbol, tf, s);
      double close = iClose(symbol, tf, s);
      double high  = iHigh(symbol, tf, s);
      double low   = iLow(symbol, tf, s);
      if(open <= 0.0 || high <= 0.0)
         continue;
      bool opposite = (dir > 0) ? (close < open) : (close > open);
      if(!opposite)
         continue;
      bool broken = false;
      for(int j = 1; j < s; j++)
        {
         double c = iClose(symbol, tf, j);
         if((dir > 0 && c > high) || (dir < 0 && c < low))
           {
            broken = true;
            break;
           }
        }
      if(!broken)
         continue;
      double last = iClose(symbol, tf, 1);
      if(dir > 0 && last > low)
         return(true);
      if(dir < 0 && last < high)
         return(true);
     }
   return(false);
  }

//--- Wick through the prior extreme and a close back inside (a liquidity sweep).
bool AB_HasSweep(const string symbol, const ENUM_TIMEFRAMES tf, const int dir, const int lookback)
  {
   int n = MathMax(5, lookback);
   for(int s = 1; s <= n; s++)
     {
      double extreme = (dir > 0) ? DBL_MAX : -DBL_MAX;
      bool have = false;
      for(int j = s + 1; j <= s + 5; j++)
        {
         double v = (dir > 0) ? iLow(symbol, tf, j) : iHigh(symbol, tf, j);
         if(v <= 0.0)
            continue;
         have = true;
         if(dir > 0 && v < extreme) extreme = v;
         if(dir < 0 && v > extreme) extreme = v;
        }
      if(!have)
         continue;
      double wick  = (dir > 0) ? iLow(symbol, tf, s) : iHigh(symbol, tf, s);
      double close = iClose(symbol, tf, s);
      if(dir > 0 && wick < extreme && close > extreme)
         return(true);
      if(dir < 0 && wick > extreme && close < extreme)
         return(true);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| Build one side's prices from the trailing-entry rule.             |
//| L1 is the closer of (level +/- buffer) and (price +/- trailDist). |
//+------------------------------------------------------------------+
bool AB_BuildPlan(const string symbol, const SABPlanConfig &cfg, const int dir, const double level,
                  const double atr, const double bid, const double ask, const double otherSide,
                  const bool otherOk, const int allowedLayers, const bool reduced, const int counterLayers,
                  const double trailDist, const double currentL1, SABLayerPlan &plan, string &why)
  {
   plan.Reset();
   why = "";
   if(atr <= 0.0 || bid <= 0.0 || ask <= 0.0 || level <= 0.0)
     {
      why = "missing price or ATR";
      return(false);
     }
   double pt     = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double spread = ask - bid;
   double buffer = cfg.entryBufferATR * atr;
   double anchor = (dir > 0) ? level + buffer : level - buffer;
   if(dir > 0 && cfg.addSpreadToBuy)
      anchor += spread;
   anchor = AB_NormalizePrice(symbol, anchor);

   long stopsLevel = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long freezeLvl  = SymbolInfoInteger(symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double minDist  = (double)(MathMax(stopsLevel, freezeLvl) + 1) * pt;
   bool placeable  = false;
   double l1 = 0.0;
   if(dir > 0)
      l1 = AB_TrailBuy(ask, anchor, trailDist, minDist, currentL1, 0.0, placeable);
   else
      l1 = AB_TrailSell(bid, anchor, trailDist, minDist, currentL1, 0.0, placeable);
   if(!placeable)
     {
      why = "no valid stop price beyond the quote";
      return(false);
     }
   l1 = AB_NormalizePrice(symbol, l1);
   plan.dir    = dir;
   plan.level  = level;
   plan.anchor = anchor;
   plan.l1     = l1;
   plan.reduced = reduced;

   double sl = 0.0;
   if(cfg.slMode == SLM_OPPOSITE_LEVEL)
     {
      if(!otherOk || otherSide <= 0.0)
        {
         why = "OPPOSITE_LEVEL stop needs both sides of the range";
         return(false);
        }
      sl = (dir > 0) ? otherSide - cfg.slOppBufferATR * atr
                     : otherSide + cfg.slOppBufferATR * atr + spread;
     }
   else
      if(cfg.slMode == SLM_FIXED_POINTS)
         sl = l1 - dir * cfg.slFixedPoints * pt;
      else
         sl = l1 - dir * cfg.slAtrMult * atr;
   sl = AB_NormalizePrice(symbol, sl);
   double R = (dir > 0) ? (l1 - sl) : (sl - l1);
   if(R <= minDist || R < spread * 2.0)
     {
      why = "stop distance is inside the stops level or the spread";
      return(false);
     }
   plan.sl = sl;
   plan.R  = R;

   double step = cfg.layerStepATR * atr;
   int cap = allowedLayers;
   if(reduced)
      cap = MathMin(cap, MathMax(1, counterLayers));
   int enabledSeen = 0;
   int usableCount = 0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      plan.entry[i] = AB_NormalizePrice(symbol, l1 + dir * i * step);
      double tpr = cfg.tpR[i];
      if(cfg.tpMode == TPM_ALL_SAME_R)
         tpr = (double)cfg.sameR;
      plan.tpR[i] = tpr;
      plan.tp[i]  = (tpr > 0.0) ? AB_NormalizePrice(symbol, l1 + dir * tpr * R) : 0.0;
      if(!cfg.layerOn[i])
         continue;
      enabledSeen++;
      if(enabledSeen > cap)
         continue;
      if((plan.tp[i] - plan.entry[i]) * dir <= minDist)
         continue;
      if((plan.entry[i] - sl) * dir <= minDist)
         continue;
      plan.usable[i] = true;
      usableCount++;
     }
   if(usableCount <= 0)
     {
      why = (cap <= 0) ? "MaxOpenPositions reached" : "no layer passed price checks";
      return(false);
     }
   return(true);
  }

#endif // SMCAB_SIGNALS_MQH
