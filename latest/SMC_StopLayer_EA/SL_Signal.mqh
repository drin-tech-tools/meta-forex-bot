//+------------------------------------------------------------------+
//|                                                    SL_Signal.mqh |
//|  Turns a breakout level into a 5-layer stop-order plan: entry     |
//|  buffer, distance / range filters, layer spacing, shared stop     |
//|  loss, R and per-layer take-profits.                              |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Signal.mqh                |
//+------------------------------------------------------------------+
#ifndef SMCSL_SIGNAL_MQH
#define SMCSL_SIGNAL_MQH

#include "SL_Utils.mqh"
#include "SL_OrderManager.mqh"

struct SSLPlannerConfig
  {
   ENUM_SL_BUFFER_MODE entryBufferMode;
   int               entryBufferPoints;
   double            entryBufferATR;
   bool              addSpreadToBuyStop;   // buy stops trigger on Ask: add the spread to the level
   double            minDistanceATR;       // level must be at least this far from price (x ATR)
   double            minRangeATR;          // skip ranges narrower than this (x ATR), 0 = off
   double            maxRangeATR;          // skip ranges wider than this (x ATR), 0 = off
   ENUM_SL_SPACING   spacing;
   double            layerStepATR;         // STAGGERED step as ATR multiple
   int               layerStepPoints;      // STAGGERED step in points (> 0 overrides ATR)
   ENUM_SL_SL_MODE   slMode;
   double            slATRMult;
   int               slFixedPoints;
   double            slBufferATR;          // OPPOSITE_LEVEL buffer (x ATR)
   ENUM_SL_TP_MODE   tpMode;
   ENUM_SL_SAME_R    sameR;
   double            layerTPR[SL_LAYERS];  // PER_LAYER targets in R
   bool              layerOn[SL_LAYERS];
  };

//--- Everything needed to place (or modify) one side of a signal.
struct SSLLegPlan
  {
   int               dir;
   double            level;               // raw breakout level
   double            l1Entry;             // Layer 1 entry = R reference
   double            sl;                  // shared stop loss
   double            R;                   // |l1Entry - sl|
   double            entry[SL_LAYERS];
   double            tp[SL_LAYERS];
   double            tpR[SL_LAYERS];
   bool              usable[SL_LAYERS];   // layer enabled and placeable
   double            lots[SL_LAYERS];     // filled in by the risk manager
   double            riskMoney;           // combined loss at SL
   double            margin;              // margin needed by all layers
   void              Reset()
     {
      dir = 0;
      level = 0.0;
      l1Entry = 0.0;
      sl = 0.0;
      R = 0.0;
      riskMoney = 0.0;
      margin = 0.0;
      for(int i = 0; i < SL_LAYERS; i++)
        {
         entry[i]  = 0.0;
         tp[i]     = 0.0;
         tpR[i]    = 0.0;
         usable[i] = false;
         lots[i]   = 0.0;
        }
     }
  };

//+------------------------------------------------------------------+
//| CSLPlanner                                                        |
//+------------------------------------------------------------------+
class CSLPlanner
  {
private:
   SSLPlannerConfig  m_cfg;
   string            m_symbol;
   CSLOrderManager  *m_om;

public:
                     CSLPlanner();
   void              Init(const string symbol, const SSLPlannerConfig &cfg, CSLOrderManager *om);
   double            TPRForLayer(const int layerIndex) const;
   bool              Build(const int dir, const SSLLevelSet &lv, const double lastClose, const double atr,
                           const int allowedLayers, SSLLegPlan &plan, string &why, ENUM_SL_SKIP &cat);
  };

//+------------------------------------------------------------------+
CSLPlanner::CSLPlanner()
  {
   m_symbol = _Symbol;
   m_om     = NULL;
   ZeroMemory(m_cfg);
  }

void CSLPlanner::Init(const string symbol, const SSLPlannerConfig &cfg, CSLOrderManager *om)
  {
   m_symbol = symbol;
   m_cfg    = cfg;
   m_om     = om;
  }

//--- Target (in R) of layer index 0..4.
double CSLPlanner::TPRForLayer(const int layerIndex) const
  {
   if(layerIndex < 0 || layerIndex >= SL_LAYERS)
      return(0.0);
   if(m_cfg.tpMode == TPM_ALL_SAME_R)
      return((double)m_cfg.sameR);
   return(m_cfg.layerTPR[layerIndex]);
  }

//+------------------------------------------------------------------+
//| Build the plan for one side.                                      |
//|  dir           +1 = BUY STOP above the level, -1 = SELL STOP below|
//|  lastClose     close of the newest closed bar                     |
//|  allowedLayers how many layers MaxOpenPositions still allows      |
//| R is ALWAYS the distance from the Layer 1 entry to the shared SL. |
//| Layer i's TP = Layer1 entry + dir x tpR[i] x R.                   |
//+------------------------------------------------------------------+
bool CSLPlanner::Build(const int dir, const SSLLevelSet &lv, const double lastClose, const double atr,
                       const int allowedLayers, SSLLegPlan &plan, string &why, ENUM_SL_SKIP &cat)
  {
   plan.Reset();
   plan.dir = dir;
   why = "";
   cat = SKIP_LEVEL;
   if(m_om == NULL)
     {
      why = "order manager missing";
      return(false);
     }
   if(atr <= 0.0)
     {
      why = "ATR not ready";
      return(false);
     }

   //--- 1) the level must exist and still be ahead of price
   bool   valid = (dir > 0) ? lv.buyValid : lv.sellValid;
   double level = (dir > 0) ? lv.buyLevel : lv.sellLevel;
   if(!valid || level <= 0.0)
     {
      why = "no " + string(dir > 0 ? "buy" : "sell") + " level";
      return(false);
     }
   if((dir > 0 && lastClose > level) || (dir < 0 && lastClose < level))
     {
      why = "price already closed beyond the level";
      return(false);
     }
   plan.level = level;

   //--- 2) range width filter (avoid chop and blow-off moves)
   cat = SKIP_RANGE;
   if(lv.rangeValid && lv.rangeFiltered)
     {
      double range = lv.rangeHigh - lv.rangeLow;
      if(m_cfg.minRangeATR > 0.0 && range < m_cfg.minRangeATR * atr)
        {
         why = StringFormat("range %.1f x ATR < MinRangeATR %.1f", range / atr, m_cfg.minRangeATR);
         return(false);
        }
      if(m_cfg.maxRangeATR > 0.0 && range > m_cfg.maxRangeATR * atr)
        {
         why = StringFormat("range %.1f x ATR > MaxRangeATR %.1f", range / atr, m_cfg.maxRangeATR);
         return(false);
        }
     }

   //--- 3) Layer 1 entry = level +/- buffer (buy stops also get the spread, they trigger on Ask)
   double bid = 0.0, ask = 0.0;
   cat = SKIP_BROKER;
   if(!m_om.Quote(bid, ask))
     {
      why = "no quote";
      return(false);
     }
   double pt     = m_om.PointSize();
   double spread = ask - bid;
   double buffer = (m_cfg.entryBufferMode == BUFM_ATR) ? m_cfg.entryBufferATR * atr : m_cfg.entryBufferPoints * pt;
   double l1     = level + dir * buffer;
   if(dir > 0 && m_cfg.addSpreadToBuyStop)
      l1 += spread;
   l1 = SL_NormalizePrice(m_symbol, l1);

   //--- 4) minimum distance from the current price
   cat = SKIP_DISTANCE;
   double stops   = m_om.StopsDist();
   double minDist = MathMax(MathMax(stops, m_om.FreezeDist()), m_cfg.minDistanceATR * atr);
   double dist    = (dir > 0) ? (l1 - ask) : (bid - l1);
   if(dist < minDist)
     {
      why = StringFormat("level only %s away (min %s)", DoubleToString(dist, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                         DoubleToString(minDist, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)));
      return(false);
     }
   plan.l1Entry = l1;

   //--- 5) shared stop loss
   cat = SKIP_LEVEL;
   double sl = 0.0;
   switch(m_cfg.slMode)
     {
      case SLM_OPPOSITE_LEVEL:
         if(!lv.rangeValid)
           {
            why = "OPPOSITE_LEVEL stop needs both range sides";
            return(false);
           }
         sl = (dir > 0) ? lv.rangeLow - m_cfg.slBufferATR * atr
                        : lv.rangeHigh + m_cfg.slBufferATR * atr + spread;
         break;
      case SLM_FIXED_POINTS:
         sl = l1 - dir * m_cfg.slFixedPoints * pt;
         break;
      default:
         sl = l1 - dir * m_cfg.slATRMult * atr;
         break;
     }
   sl = SL_NormalizePrice(m_symbol, sl);
   double R = (dir > 0) ? (l1 - sl) : (sl - l1);
   if(R <= stops || R < 2.0 * spread)
     {
      why = StringFormat("stop distance %s too small (stops level / spread)", DoubleToString(R, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)));
      return(false);
     }
   plan.sl = sl;
   plan.R  = R;

   //--- 6) layer prices and per-layer take-profits
   double step = 0.0;
   if(m_cfg.spacing == SPC_STAGGERED)
      step = (m_cfg.layerStepPoints > 0) ? m_cfg.layerStepPoints * pt : m_cfg.layerStepATR * atr;
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   int enabledSeen = 0;
   int usableCount = 0;
   for(int i = 0; i < SL_LAYERS; i++)
     {
      plan.entry[i] = SL_NormalizePrice(m_symbol, l1 + dir * i * step);
      plan.tpR[i]   = TPRForLayer(i);
      plan.tp[i]    = (plan.tpR[i] > 0.0) ? SL_NormalizePrice(m_symbol, l1 + dir * plan.tpR[i] * R) : 0.0;
      if(!m_cfg.layerOn[i])
         continue;
      enabledSeen++;
      if(enabledSeen > allowedLayers)
         continue;                                     // MaxOpenPositions: farthest layers dropped first
      if(plan.tpR[i] <= 0.0)
         continue;
      if((plan.tp[i] - plan.entry[i]) * dir <= stops)
        {
         SL_LogV(StringFormat("%s layer %d skipped: its %.1fR target is not beyond its entry (step too large for R)",
                              SL_DirText(dir), i + 1, plan.tpR[i]));
         continue;
        }
      string vwhy = "";
      if(!m_om.ValidatePending(type, plan.entry[i], sl, plan.tp[i], vwhy))
        {
         SL_LogV(StringFormat("%s layer %d not placeable: %s", SL_DirText(dir), i + 1, vwhy));
         continue;
        }
      plan.usable[i] = true;
      usableCount++;
     }
   if(usableCount == 0)
     {
      why = (allowedLayers <= 0) ? "MaxOpenPositions reached" : "no layer passed price validation";
      cat = (allowedLayers <= 0) ? SKIP_LIMITS : SKIP_LEVEL;
      return(false);
     }
   return(true);
  }

#endif // SMCSL_SIGNAL_MQH
