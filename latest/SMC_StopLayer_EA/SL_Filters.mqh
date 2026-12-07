//+------------------------------------------------------------------+
//|                                                   SL_Filters.mqh |
//|  Optional SMC filters (HTF bias, BOS/CHoCH, FVG, order block,     |
//|  liquidity sweep) and the SignalStrictness presets.               |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Filters.mqh               |
//+------------------------------------------------------------------+
#ifndef SMCSL_FILTERS_MQH
#define SMCSL_FILTERS_MQH

#include "SL_Utils.mqh"
#include "SL_Structure.mqh"
#include "SL_Zones.mqh"
#include "SL_Liquidity.mqh"

//+------------------------------------------------------------------+
//| Preset -> filter toggles. With useCustom = true the individual    |
//| inputs are used exactly as typed.                                 |
//|   AGGRESSIVE: breakout levels only                                |
//|   BALANCED  : levels + HTF bias                                   |
//|   STRICT    : levels + HTF + BOS/CHoCH + FVG + sweep              |
//+------------------------------------------------------------------+
SSLFilterSet SL_ResolveFilters(const ENUM_SL_STRICTNESS preset, const bool useCustom,
                               const bool htf, const bool bos, const bool fvg, const bool ob, const bool sweep)
  {
   SSLFilterSet f;
   if(useCustom)
     {
      f.htfBias = htf;
      f.bos     = bos;
      f.fvg     = fvg;
      f.ob      = ob;
      f.sweep   = sweep;
      return(f);
     }
   f.htfBias = (preset != STR_AGGRESSIVE);
   f.bos     = (preset == STR_STRICT);
   f.fvg     = (preset == STR_STRICT);
   f.ob      = false;
   f.sweep   = (preset == STR_STRICT);
   return(f);
  }

//--- "HTF+BOS+FVG" style summary for logs and the dashboard.
string SL_FilterSetText(const SSLFilterSet &f)
  {
   string s = "";
   if(f.htfBias)
      s += "HTF ";
   if(f.bos)
      s += "BOS ";
   if(f.fvg)
      s += "FVG ";
   if(f.ob)
      s += "OB ";
   if(f.sweep)
      s += "SWEEP ";
   if(s == "")
      return("levels only");
   StringTrimRight(s);
   return(s);
  }

//+------------------------------------------------------------------+
//| CSLFilters                                                        |
//+------------------------------------------------------------------+
class CSLFilters
  {
private:
   SSLFilterSet      m_set;
   int               m_bosBars;
   int               m_fvgBars;
   int               m_obBars;
   int               m_sweepBars;
   CSLStructure     *m_entry;
   CSLStructure     *m_htf;
   CSLZones         *m_zones;
   CSLLiquidity     *m_liq;

public:
                     CSLFilters();
   void              Init(const SSLFilterSet &set, const int bosBars, const int fvgBars, const int obBars,
                          const int sweepBars, CSLStructure *entry, CSLStructure *htf, CSLZones *zones,
                          CSLLiquidity *liq);
   void              Active(SSLFilterSet &out) const { out = m_set; }
   ENUM_SL_TREND     HTFTrend();
   bool              HTFAllows(const int dir, string &why);
   bool              Check(const int dir, const long seqNow, string &why, ENUM_SL_SKIP &cat);
  };

//+------------------------------------------------------------------+
CSLFilters::CSLFilters()
  {
   m_set.htfBias = true;
   m_set.bos     = false;
   m_set.fvg     = false;
   m_set.ob      = false;
   m_set.sweep   = false;
   m_bosBars     = 20;
   m_fvgBars     = 30;
   m_obBars      = 30;
   m_sweepBars   = 30;
   m_entry       = NULL;
   m_htf         = NULL;
   m_zones       = NULL;
   m_liq         = NULL;
  }

void CSLFilters::Init(const SSLFilterSet &set, const int bosBars, const int fvgBars, const int obBars,
                      const int sweepBars, CSLStructure *entry, CSLStructure *htf, CSLZones *zones,
                      CSLLiquidity *liq)
  {
   m_set       = set;
   m_bosBars   = MathMax(1, bosBars);
   m_fvgBars   = MathMax(1, fvgBars);
   m_obBars    = MathMax(1, obBars);
   m_sweepBars = MathMax(1, sweepBars);
   m_entry     = entry;
   m_htf       = htf;
   m_zones     = zones;
   m_liq       = liq;
  }

ENUM_SL_TREND CSLFilters::HTFTrend()
  {
   if(m_htf == NULL)
      return(SLT_UNDEFINED);
   return(m_htf.Trend());
  }

//+------------------------------------------------------------------+
//| HTF bias: buys need a bullish HTF, sells a bearish HTF. An        |
//| Undefined HTF structure allows both sides.                        |
//+------------------------------------------------------------------+
bool CSLFilters::HTFAllows(const int dir, string &why)
  {
   if(!m_set.htfBias)
      return(true);
   ENUM_SL_TREND t = HTFTrend();
   if(t == SLT_UNDEFINED)
      return(true);
   if((dir > 0 && t == SLT_BULLISH) || (dir < 0 && t == SLT_BEARISH))
      return(true);
   why = StringFormat("HTF bias is %s - no %s stops", SL_TrendText(t), SL_DirText(dir));
   return(false);
  }

//+------------------------------------------------------------------+
//| All active filters for one side. 'cat' tells the dashboard which  |
//| counter to increase when a filter blocks the side.                |
//+------------------------------------------------------------------+
bool CSLFilters::Check(const int dir, const long seqNow, string &why, ENUM_SL_SKIP &cat)
  {
   if(!HTFAllows(dir, why))
     {
      cat = SKIP_HTF;
      return(false);
     }
   cat = SKIP_FILTER;
   if(m_set.bos && (m_entry == NULL || !m_entry.BreakWithin(dir, seqNow, m_bosBars)))
     {
      why = StringFormat("no %s BOS/CHoCH in the last %d bars", dir > 0 ? "bullish" : "bearish", m_bosBars);
      return(false);
     }
   if(m_set.fvg && (m_zones == NULL || !m_zones.HasFreshFVG(dir, seqNow, m_fvgBars)))
     {
      why = StringFormat("no fresh %s FVG in the last %d bars", dir > 0 ? "bullish" : "bearish", m_fvgBars);
      return(false);
     }
   if(m_set.ob && (m_zones == NULL || !m_zones.HasValidOB(dir, seqNow, m_obBars)))
     {
      why = StringFormat("no valid %s order block in the last %d bars", dir > 0 ? "bullish" : "bearish", m_obBars);
      return(false);
     }
   if(m_set.sweep && (m_liq == NULL || !m_liq.SweepWithin(dir, seqNow, m_sweepBars)))
     {
      why = StringFormat("no %s-side liquidity sweep in the last %d bars", dir > 0 ? "sell" : "buy", m_sweepBars);
      return(false);
     }
   return(true);
  }

#endif // SMCSL_FILTERS_MQH
