//+------------------------------------------------------------------+
//|                                                       Signal.mqh |
//|  Entry model: sweep -> CHoCH/BOS -> fresh FVG/OB in the leg.      |
//|  Produces the zone, the shared stop loss and the layer prices.    |
//|  Install path: MQL5/Include/SMC_KillZone/Signal.mqh               |
//+------------------------------------------------------------------+
#ifndef SMCKZ_SIGNAL_MQH
#define SMCKZ_SIGNAL_MQH

#include <SMC_KillZone/Common.mqh>
#include <SMC_KillZone/Structure.mqh>
#include <SMC_KillZone/Liquidity.mqh>
#include <SMC_KillZone/Zones.mqh>

struct SSignalConfig
  {
   bool              allowCHoCH;
   bool              allowBOS;
   bool              requireSweep;
   int               sweepValidityBars;
   bool              requireZone;          // MARKET/STOP modes may trade without a zone
   ENUM_ENTRY_ZONE   entryZone;
   bool              requireFreshZone;
   ENUM_SL_ANCHOR    slAnchor;
   ENUM_BUFFER_MODE  bufferMode;
   int               bufferPoints;
   double            bufferATR;
   int               stopEntryBufferPoints;
   int               obLookback;
  };

//--- Result of a successful evaluation.
struct SSignalPlan
  {
   int               dir;
   bool              hasZone;
   SZone             zone;
   bool              hasSweep;
   SSweep            sweep;
   double            sl;
   double            limitPrices[SMCKZ_LAYERS];   // L1 = first touch, L2 = 50% (CE), L3 = far edge
   double            stopPrice;                   // breakout entry beyond the CHoCH/BOS candle
  };

//+------------------------------------------------------------------+
//| CSignalEngine                                                     |
//+------------------------------------------------------------------+
class CSignalEngine
  {
private:
   SSignalConfig     m_cfg;
   string            m_symbol;
   double            m_point;
   int               m_period;
   CMarketStructure *m_structure;
   CLiquidityManager *m_liquidity;
   CZoneManager     *m_zones;

   bool              PickZone(const int dir, const datetime legStart, const datetime breakTime,
                              const SZone &eventOB, const bool hasEventOB, SZone &out) const;

public:
                     CSignalEngine();
   void              Init(const string symbol, const ENUM_TIMEFRAMES tf, const SSignalConfig &cfg,
                          CMarketStructure *structure, CLiquidityManager *liquidity, CZoneManager *zones);
   bool              Evaluate(const SStructureEvent &evt, const long seq, const double atr, const double spread,
                              const SZone &eventOB, const bool hasEventOB, SSignalPlan &plan, string &why);
  };

//+------------------------------------------------------------------+
CSignalEngine::CSignalEngine()
  {
   m_symbol    = _Symbol;
   m_point     = _Point;
   m_period    = PeriodSeconds(PERIOD_CURRENT);
   m_structure = NULL;
   m_liquidity = NULL;
   m_zones     = NULL;
  }

void CSignalEngine::Init(const string symbol, const ENUM_TIMEFRAMES tf, const SSignalConfig &cfg,
                         CMarketStructure *structure, CLiquidityManager *liquidity, CZoneManager *zones)
  {
   m_symbol    = symbol;
   m_point     = SymbolInfoDouble(symbol, SYMBOL_POINT);
   m_period    = PeriodSeconds(tf);
   m_cfg       = cfg;
   m_structure = structure;
   m_liquidity = liquidity;
   m_zones     = zones;
  }

//+------------------------------------------------------------------+
//| Choose the entry zone according to the preference input.          |
//| FVGs must start inside the displacement leg (>= legStart); the OB |
//| candle may sit a few bars before the sweep candle.                |
//+------------------------------------------------------------------+
bool CSignalEngine::PickZone(const int dir, const datetime legStart, const datetime breakTime,
                             const SZone &eventOB, const bool hasEventOB, SZone &out) const
  {
   SZone fvg;
   SZone ob;
   fvg.Reset();
   ob.Reset();
   bool hasFVG = m_zones.FindFVG(dir, legStart, breakTime, m_cfg.requireFreshZone, fvg);
   bool hasOB  = false;
   if(hasEventOB && eventOB.dir == dir && !eventOB.used && eventOB.state != ZSTATE_MITIGATED &&
      (!m_cfg.requireFreshZone || eventOB.state == ZSTATE_FRESH))
     {
      ob    = eventOB;
      hasOB = true;
     }
   else
      hasOB = m_zones.FindOB(dir, legStart - (datetime)(m_cfg.obLookback * m_period), breakTime,
                             m_cfg.requireFreshZone, ob);

   switch(m_cfg.entryZone)
     {
      case ZONE_FVG_ONLY:
         if(hasFVG)
            out = fvg;
         return(hasFVG);
      case ZONE_OB_ONLY:
         if(hasOB)
            out = ob;
         return(hasOB);
      case ZONE_OB_THEN_FVG:
         if(hasOB)
           {
            out = ob;
            return(true);
           }
         if(hasFVG)
            out = fvg;
         return(hasFVG);
      default:   // ZONE_FVG_THEN_OB
         if(hasFVG)
           {
            out = fvg;
            return(true);
           }
         if(hasOB)
            out = ob;
         return(hasOB);
     }
  }

//+------------------------------------------------------------------+
//| Evaluate a BOS/CHoCH event. Returns false with a reason when the  |
//| setup is incomplete. Kill zone / HTF / risk filters are applied   |
//| by the caller before this is called.                              |
//+------------------------------------------------------------------+
bool CSignalEngine::Evaluate(const SStructureEvent &evt, const long seq, const double atr, const double spread,
                             const SZone &eventOB, const bool hasEventOB, SSignalPlan &plan, string &why)
  {
   why = "";
   if(m_structure == NULL || m_liquidity == NULL || m_zones == NULL || !evt.valid)
     {
      why = "engine not initialised";
      return(false);
     }
   if(evt.type == BREAK_CHOCH && !m_cfg.allowCHoCH)
     {
      why = "CHoCH entries disabled";
      return(false);
     }
   if(evt.type == BREAK_BOS && !m_cfg.allowBOS)
     {
      why = "BOS entries disabled";
      return(false);
     }

   int dir = evt.dir;
   plan.dir = dir;
   plan.zone.Reset();
   plan.sweep.Reset();
   plan.hasZone  = false;
   plan.hasSweep = m_liquidity.GetValidSweep(dir, seq, m_cfg.sweepValidityBars, plan.sweep);
   if(m_cfg.requireSweep && !plan.hasSweep)
     {
      why = StringFormat("no %s liquidity sweep in the last %d bars", dir > 0 ? "sell-side" : "buy-side",
                         m_cfg.sweepValidityBars);
      return(false);
     }

   //--- displacement leg starts at the sweep candle (or the broken swing when no sweep is used)
   datetime legStart = plan.hasSweep ? plan.sweep.time : evt.swingTime;
   plan.hasZone = PickZone(dir, legStart, evt.breakTime, eventOB, hasEventOB, plan.zone);
   if(m_cfg.requireZone && !plan.hasZone)
     {
      why = "no fresh FVG/OB in the displacement leg";
      return(false);
     }

   //--- stop loss anchor
   double buffer = (m_cfg.bufferMode == BUFFER_ATR && atr > 0.0) ? atr * m_cfg.bufferATR
                   : m_cfg.bufferPoints * m_point;
   double zoneEdge  = 0.0;
   double sweepEdge = 0.0;
   if(plan.hasZone)
      zoneEdge = (dir > 0) ? plan.zone.bottom : plan.zone.top;
   if(plan.hasSweep)
      sweepEdge = plan.sweep.wick;

   double anchor = 0.0;
   switch(m_cfg.slAnchor)
     {
      case SL_ANCHOR_SWEEP:
         anchor = plan.hasSweep ? sweepEdge : zoneEdge;
         break;
      case SL_ANCHOR_FARTHEST:
         if(plan.hasZone && plan.hasSweep)
            anchor = (dir > 0) ? MathMin(zoneEdge, sweepEdge) : MathMax(zoneEdge, sweepEdge);
         else
            anchor = plan.hasZone ? zoneEdge : sweepEdge;
         break;
      default:   // SL_ANCHOR_ZONE
         anchor = plan.hasZone ? zoneEdge : sweepEdge;
         break;
     }
   if(anchor <= 0.0)
     {
      //--- last resort: the protected swing on the other side of the break
      SSwing sw;
      sw.Reset();
      if(dir > 0)
         m_structure.LastLow(sw);
      else
         m_structure.LastHigh(sw);
      if(sw.valid)
         anchor = sw.price;
     }
   if(anchor <= 0.0)
     {
      why = "no stop-loss reference (zone, sweep or swing)";
      return(false);
     }
   //--- sells are stopped out at Ask, so their stop also carries the spread
   plan.sl = (dir > 0) ? anchor - buffer : anchor + buffer + spread;
   plan.sl = SMC_NormalizePrice(m_symbol, plan.sl);

   //--- limit layers: L1 first touch, L2 consequent encroachment (50%), L3 far edge
   ArrayInitialize(plan.limitPrices, 0.0);
   if(plan.hasZone)
     {
      double mid = (plan.zone.top + plan.zone.bottom) / 2.0;
      plan.limitPrices[0] = SMC_NormalizePrice(m_symbol, (dir > 0) ? plan.zone.top : plan.zone.bottom);
      plan.limitPrices[1] = SMC_NormalizePrice(m_symbol, mid);
      plan.limitPrices[2] = SMC_NormalizePrice(m_symbol, (dir > 0) ? plan.zone.bottom : plan.zone.top);
     }

   //--- breakout stop entry beyond the CHoCH/BOS candle
   double sbuf = m_cfg.stopEntryBufferPoints * m_point;
   plan.stopPrice = SMC_NormalizePrice(m_symbol, (dir > 0) ? evt.breakHigh + sbuf + spread : evt.breakLow - sbuf);

   //--- the stop must be beyond every entry
   double deepest = plan.hasZone ? plan.limitPrices[2] : plan.stopPrice;
   if((dir > 0 && plan.sl >= deepest) || (dir < 0 && plan.sl <= deepest))
     {
      why = "stop loss is not beyond the entry zone";
      return(false);
     }
   return(true);
  }

#endif // SMCKZ_SIGNAL_MQH
