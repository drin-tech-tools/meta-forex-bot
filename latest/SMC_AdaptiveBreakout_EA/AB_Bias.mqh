//+------------------------------------------------------------------+
//|                                                      AB_Bias.mqh |
//|  Bias modes. FAST uses the M15 EMA stack plus M15 structure.      |
//|  STRUCTURE_OVERRIDE starts from H1 and lets a fresh M5 BOS/CHoCH  |
//|  unlock the other side. NONE leaves both sides unrestricted.      |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Bias.mqh           |
//+------------------------------------------------------------------+
#ifndef SMCAB_BIAS_MQH
#define SMCAB_BIAS_MQH

#include "AB_Utils.mqh"

//--- How a side is treated: 0 = do not arm, 1 = full ladder, 2 = reduced ladder.
#define AB_SIDE_BLOCK   0
#define AB_SIDE_FULL    1
#define AB_SIDE_REDUCE  2

//+------------------------------------------------------------------+
//| FAST bias: EMA21 vs EMA50 with the slope of EMA21, confirmed by   |
//| M15 structure unless the structure is only flat.                  |
//+------------------------------------------------------------------+
ENUM_AB_TREND AB_FastBias(const double emaFast, const double emaSlow, const double slope, const ENUM_AB_TREND structure)
  {
   bool emaBull = (emaFast > emaSlow && slope > 0.0);
   bool emaBear = (emaFast < emaSlow && slope < 0.0);
   if(emaBull && structure != ABT_BEARISH)
      return(ABT_BULLISH);
   if(emaBear && structure != ABT_BULLISH)
      return(ABT_BEARISH);
   return(ABT_UNDEFINED);
  }

//--- Effective bias for the selected mode. overrideOn is set when an M5 break flips H1.
ENUM_AB_TREND AB_EffectiveBias(const ENUM_AB_BIAS_MODE mode, const ENUM_AB_TREND fast, const ENUM_AB_TREND h1,
                               const int recentBreakDir, bool &overrideOn)
  {
   overrideOn = false;
   if(mode == BIAS_NONE)
      return(ABT_UNDEFINED);
   if(mode == BIAS_FAST)
      return(fast);
   if(mode == BIAS_SLOW)
      return(h1);
   //--- STRUCTURE_OVERRIDE
   if(recentBreakDir != 0 && ((recentBreakDir > 0 && h1 != ABT_BULLISH) || (recentBreakDir < 0 && h1 != ABT_BEARISH)))
     {
      overrideOn = true;
      return(recentBreakDir > 0 ? ABT_BULLISH : ABT_BEARISH);
     }
   return(h1);
  }

//--- 0 block, 1 full, 2 reduced. A flat bias never blocks a side.
int AB_SidePermission(const ENUM_AB_TREND bias, const int dir, const ENUM_AB_BIAS_ACTION action)
  {
   if(bias == ABT_UNDEFINED)
      return(AB_SIDE_FULL);
   bool withTrend = (bias == ABT_BULLISH && dir > 0) || (bias == ABT_BEARISH && dir < 0);
   if(withTrend)
      return(AB_SIDE_FULL);
   if(action == BA_IGNORE)
      return(AB_SIDE_FULL);
   if(action == BA_BLOCK)
      return(AB_SIDE_BLOCK);
   return(AB_SIDE_REDUCE);
  }

string AB_BiasModeText(const ENUM_AB_BIAS_MODE mode)
  {
   if(mode == BIAS_NONE) return("NONE");
   if(mode == BIAS_FAST) return("FAST");
   if(mode == BIAS_SLOW) return("SLOW");
   return("STRUCT_OVERRIDE");
  }

string AB_BiasActionText(const ENUM_AB_BIAS_ACTION action)
  {
   if(action == BA_BLOCK) return("BLOCK");
   if(action == BA_IGNORE) return("IGNORE");
   return("REDUCE");
  }

#endif // SMCAB_BIAS_MQH
