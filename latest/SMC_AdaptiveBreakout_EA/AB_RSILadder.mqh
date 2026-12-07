//+------------------------------------------------------------------+
//|                                                 AB_RSILadder.mqh |
//|  RSI scale-in. This is the only module allowed to add to a loser. |
//|  The breakout module does not use it. Own magic, own comments.    |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_RSILadder.mqh       |
//+------------------------------------------------------------------+
#ifndef SMCAB_RSILADDER_MQH
#define SMCAB_RSILADDER_MQH

#include "AB_OrderManager.mqh"

struct SABRSIConfig
  {
   bool                   enabled;
   ulong                  magic;
   ENUM_TIMEFRAMES        tf;
   int                    period;
   ENUM_APPLIED_PRICE     applied;
   ENUM_AB_RSI_TRIGGER    trigger;
   int                    confirmSec;
   bool                   attach;
   double                 buyLevel[AB_LAYERS];
   double                 sellLevel[AB_LAYERS];
   double                 buyLot[AB_LAYERS];
   double                 sellLot[AB_LAYERS];
   bool                   buyOn[AB_LAYERS];
   bool                   sellOn[AB_LAYERS];
   double                 buyReset;
   double                 sellReset;
   ENUM_AB_RSI_LOT        lotMode;
   double                 riskPercent;
   double                 maxRiskPercent;
   bool                   trendGuard;
   ENUM_AB_CONFLICT       conflict;
   int                    slBars;
   double                 slAtr;
   double                 minSlAtr;
   ENUM_AB_RSI_TP         tpMode;
   double                 tpR[AB_LAYERS];
   bool                   useBE;
   double                 beTriggerR;
   int                    beOffsetPoints;
   bool                   useTrail;
   double                 trailStartR;
   double                 trailAtr;
   int                    trailStepPoints;
   bool                   trailOncePerBar;
   int                    modifyCooldownSec;
   double                 modifyMinAtr;
   bool                   useRsiExit;
   double                 exitBuy;
   double                 exitSell;
  };

//--- Weights 1, 3, 9, 27, 81. Layer 1 is the smallest.
double AB_RSIWeight(const int index)
  {
   double w = 1.0;
   for(int i = 0; i < index && i < AB_LAYERS; i++)
      w *= 3.0;
   return(w);
  }

//--- Enabled buy levels must fall, enabled sell levels must rise, all inside 0..100.
bool AB_RSILevelsValid(const double &buy[], const double &sell[], const bool &buyOn[], const bool &sellOn[],
                       const double buyReset, const double sellReset, string &why)
  {
   why = "";
   double prevBuy = 101.0;
   double prevSell = -1.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(buy[i] < 0.0 || buy[i] > 100.0 || sell[i] < 0.0 || sell[i] > 100.0)
        {
         why = "RSI levels must be between 0 and 100";
         return(false);
        }
      if(buyOn[i])
        {
         if(buy[i] >= prevBuy)
           {
            why = "Buy RSI levels must be strictly descending (35, 30, 25, 20, 10)";
            return(false);
           }
         prevBuy = buy[i];
        }
      if(sellOn[i])
        {
         if(sell[i] <= prevSell)
           {
            why = "Sell RSI levels must be strictly ascending (60, 65, 70, 75, 90)";
            return(false);
           }
         prevSell = sell[i];
        }
     }
   if(buyReset < 0.0 || buyReset > 100.0 || sellReset < 0.0 || sellReset > 100.0)
     {
      why = "RSI reset levels must be between 0 and 100";
      return(false);
     }
   return(true);
  }

//--- Levels a move from prev to cur passed and has not already fired.
void AB_RSICrosses(const int dir, const double prev, const double cur, const double &level[],
                   const bool &on[], const bool &fired[], bool &hit[])
  {
   for(int i = 0; i < AB_LAYERS; i++)
     {
      hit[i] = false;
      if(!on[i] || fired[i])
         continue;
      if(dir > 0)
         hit[i] = (prev > level[i] && cur <= level[i]);
      else
         hit[i] = (prev < level[i] && cur >= level[i]);
     }
  }

//--- Shared basket stop. Never closer than minAtr × ATR to the newest entry.
double AB_RSIStop(const int dir, const double extreme, const double atr, const double slMult,
                  const double newest, const double minAtr)
  {
   if(atr <= 0.0 || extreme <= 0.0 || dir == 0)
      return(0.0);
   double sl = (dir > 0) ? (extreme - slMult * atr) : (extreme + slMult * atr);
   double minDist = minAtr * atr;
   if(newest > 0.0 && minDist > 0.0)
     {
      double dist = (newest - sl) * dir;
      if(dist < minDist)
         sl = newest - dir * minDist;
     }
   return(sl);
  }

//--- Take-profit measured from this layer's own entry. R is |entry − basket SL|.
double AB_RSITP(const int dir, const double entry, const double sl, const double rMult)
  {
   double R = (entry - sl) * dir;
   if(R <= 0.0 || rMult <= 0.0)
      return(0.0);
   return(entry + dir * rMult * R);
  }

//+------------------------------------------------------------------+
//| CABRSILadder                                                      |
//+------------------------------------------------------------------+
class CABRSILadder
  {
private:
   SABRSIConfig      m_cfg;
   string            m_symbol;
   CABOrderManager  *m_om;
   CABRiskManager   *m_risk;
   int               m_handle;
   int               m_subwin;
   string            m_indName;
   bool              m_enabled;
   bool              m_seeded;
   double            m_live;
   double            m_closed;
   double            m_prevClosed;
   double            m_prevLive;
   bool              m_fired[2][AB_LAYERS];
   bool              m_armed[2][AB_LAYERS];
   ulong             m_ticket[2][AB_LAYERS];
   double            m_entry[2][AB_LAYERS];
   double            m_lots[2][AB_LAYERS];
   datetime          m_fillAt[2][AB_LAYERS];
   datetime          m_hold[2][AB_LAYERS];
   double            m_sl[2];
   double            m_structSL[2];
   double            m_structRisk[2];
   double            m_initial[2][AB_LAYERS];
   bool              m_be[2];
   int               m_partial[2];
   datetime          m_lastModify[2];
   datetime          m_trailBar[2];
   datetime          m_barTime;
   string            m_skip[2];
   string            m_why;

   int               Side(const int dir) const { return(dir > 0 ? 0 : 1); }
   ENUM_TIMEFRAMES   TF() const;
   string            GV(const string field) const;
   void              SaveFlag(const int dir, const int layer);
   void              LoadFlags();
   bool              ReadRSI();
   bool              ParseComment(const string comment, int &dir, int &layer) const;
   void              Sync();
   int               OpenCount(const int dir) const;
   double            Extreme(const int dir) const;
   double            Newest(const int dir) const;
   double            BasketRisk(const int dir, const double sl) const;
   double            Floating(const int dir) const;
   double            AvgEntry(const int dir) const;
   double            LotFor(const int dir, const int layer, const double price, const double sl, string &why);
   bool              OpenLayer(const int dir, const int layer, const double atr, const double bid, const double ask);
   void              RefreshBasket(const int dir, const double atr);
   void              ManageOpen(const int dir, const double atr, const double bid, const double ask, const datetime now, const datetime barTime);
   bool              ReduceTo(const int dir, const double keepFraction);
   bool              SymbolBusy() const;
   void              RememberStructRisk(const int dir);
   void              CloseSide(const int dir, const string why);
   void              ArmCrosses(const int dir, const double prev, const double cur);
   void              ArmIntrabar(const int dir, const double prev, const double live, const datetime now);
   void              FireArmed(const int dir, const double cur, const double atr, const double bid, const double ask,
                               const bool canOpen, const bool blocked, const bool trendBlock);
   void              ResetCycle(const int dir, const double rsi);
   void              AttachChart();
   void              DrawLevelLine(const string tag, const double level, const color clr);

public:
                     CABRSILadder();
   int               Init(const string symbol, const SABRSIConfig &cfg, CABOrderManager *om, CABRiskManager *risk);
   void              Deinit();
   void              Manage(const double atr, const double bid, const double ask, const datetime now,
                            const datetime barTime, const bool canOpen,
                            const bool blockBuy, const bool blockSell, const ENUM_AB_TREND m15Bias);
   bool              BlocksBreakout(const int dir) const;
   bool              HasOpen(const int dir) const;
   void              CloseAll(const string why);
   string            StartupText() const;
   string            Why() const { return(m_why); }
   bool              Enabled() const { return(m_enabled); }
   double            Rsi() const { return(m_cfg.trigger == RSI_TRIG_INTRABAR ? m_live : m_closed); }
   color             ZoneColor() const;
   string            ValueText() const;
   string            NextText() const;
   string            FiredText() const;
   string            BasketText() const;
   string            RiskText() const;
   string            CycleText() const;
   string            SkipText() const;
   void              Draw() const;
  };

CABRSILadder::CABRSILadder()
  {
   m_symbol  = _Symbol;
   m_om      = NULL;
   m_risk    = NULL;
   m_handle  = INVALID_HANDLE;
   m_subwin  = -1;
   m_enabled = false;
   m_seeded  = false;
   m_live    = 50.0;
   m_closed  = 50.0;
   m_prevClosed = 50.0;
   m_prevLive = 50.0;
   m_why     = "";
   for(int s = 0; s < 2; s++)
     {
      m_sl[s] = 0.0;
      m_structSL[s] = 0.0;
      m_structRisk[s] = 0.0;
      m_be[s] = false;
      m_partial[s] = 0;
      m_lastModify[s] = 0;
      m_trailBar[s] = 0;
      m_barTime = 0;
      m_skip[s] = "-";
      for(int i = 0; i < AB_LAYERS; i++)
        {
         m_fired[s][i] = false;
         m_armed[s][i] = false;
         m_ticket[s][i] = 0;
         m_entry[s][i] = 0.0;
         m_lots[s][i] = 0.0;
         m_fillAt[s][i] = 0;
         m_initial[s][i] = 0.0;
         m_hold[s][i] = 0;
        }
     }
  }

ENUM_TIMEFRAMES CABRSILadder::TF() const
  {
   if(m_cfg.tf == PERIOD_CURRENT)
      return((ENUM_TIMEFRAMES)_Period);
   return(m_cfg.tf);
  }

string CABRSILadder::GV(const string field) const
  {
   return(SMCAB_PREFIX + IntegerToString((long)m_cfg.magic) + "_" + m_symbol + "_R" + field);
  }

void CABRSILadder::SaveFlag(const int dir, const int layer)
  {
   int s = Side(dir);
   GlobalVariableSet(GV((dir > 0 ? "B" : "S") + IntegerToString(layer)), m_fired[s][layer] ? 1.0 : 0.0);
  }

void CABRSILadder::LoadFlags()
  {
   for(int s = 0; s < 2; s++)
     {
      string side = (s == 0 ? "B" : "S");
      for(int i = 0; i < AB_LAYERS; i++)
        {
         string name = GV(side + IntegerToString(i));
         if(GlobalVariableCheck(name))
            m_fired[s][i] = (GlobalVariableGet(name) > 0.5);
        }
      string be = GV(side + "BE");
      string part = GV(side + "P");
      if(GlobalVariableCheck(be))
         m_be[s] = (GlobalVariableGet(be) > 0.5);
      if(GlobalVariableCheck(part))
         m_partial[s] = (int)GlobalVariableGet(part);
      string risk = GV(side + "RK");
      string ssl = GV(side + "SS");
      if(GlobalVariableCheck(risk))
         m_structRisk[s] = GlobalVariableGet(risk);
      if(GlobalVariableCheck(ssl))
         m_structSL[s] = GlobalVariableGet(ssl);
     }
  }

int CABRSILadder::Init(const string symbol, const SABRSIConfig &cfg, CABOrderManager *om, CABRiskManager *risk)
  {
   m_symbol = symbol;
   m_cfg = cfg;
   m_om = om;
   m_risk = risk;
   m_enabled = false;
   m_why = "";
   if(!cfg.enabled)
      return(0);
   if(!AB_RSILevelsValid(cfg.buyLevel, cfg.sellLevel, cfg.buyOn, cfg.sellOn, cfg.buyReset, cfg.sellReset, m_why))
     {
      Print(m_why);
      return(1);
     }
   m_handle = iRSI(symbol, cfg.tf, cfg.period, cfg.applied);
   if(m_handle == INVALID_HANDLE)
     {
      m_why = "iRSI handle failed, error " + IntegerToString(GetLastError());
      Print(m_why);
      return(2);
     }
   LoadFlags();
   m_enabled = true;
   AttachChart();
   return(0);
  }

void CABRSILadder::DrawLevelLine(const string tag, const double level, const color clr)
  {
   if(m_subwin < 0)
      return;
   string name = SMCAB_PREFIX + "RSILV_" + tag;
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_HLINE, m_subwin, 0, level))
      return;
   ObjectSetDouble(0, name, OBJPROP_PRICE, level);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetString(0, name, OBJPROP_TEXT, "RSI " + DoubleToString(level, 0));
  }

void CABRSILadder::AttachChart()
  {
   if(!m_cfg.attach || m_handle == INVALID_HANDLE)
      return;
   if(AB_IsTester() && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;
   // ChartIndicatorAdd only accepts an indicator built on this chart's symbol and timeframe.
   if(TF() != (ENUM_TIMEFRAMES)_Period)
     {
      AB_Log("RSI subwindow skipped: the RSI timeframe is not the chart timeframe");
      return;
     }
   int sub = (int)ChartGetInteger(0, CHART_WINDOWS_TOTAL);
   ResetLastError();
   if(!ChartIndicatorAdd(0, sub, m_handle))
     {
      AB_Log("ChartIndicatorAdd failed for the RSI ladder, error " + IntegerToString(GetLastError()));
      return;
     }
   m_subwin = sub;
   int count = ChartIndicatorsTotal(0, m_subwin);
   if(count > 0)
      m_indName = ChartIndicatorName(0, m_subwin, count - 1);
   // Built-in iRSI has no level API from an EA. Draw the ladder levels in the new subwindow.
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_cfg.buyOn[i])
         DrawLevelLine("B" + IntegerToString(i), m_cfg.buyLevel[i], clrDodgerBlue);
      if(m_cfg.sellOn[i])
         DrawLevelLine("S" + IntegerToString(i), m_cfg.sellLevel[i], clrOrangeRed);
     }
  }

void CABRSILadder::Deinit()
  {
   if(m_subwin >= 0 && m_indName != "")
      ChartIndicatorDelete(0, m_subwin, m_indName);
   if(m_handle != INVALID_HANDLE)
     {
      IndicatorRelease(m_handle);
      m_handle = INVALID_HANDLE;
     }
   m_subwin = -1;
   m_indName = "";
  }

bool CABRSILadder::ReadRSI()
  {
   if(m_handle == INVALID_HANDLE)
      return(false);
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(m_handle, 0, 0, 3, buf) != 3)
      return(false);
   m_live = buf[0];
   m_closed = buf[1];
   m_prevClosed = buf[2];
   return(m_live >= 0.0 && m_live <= 100.0 && m_closed >= 0.0 && m_closed <= 100.0);
  }

bool CABRSILadder::ParseComment(const string comment, int &dir, int &layer) const
  {
   string parts[];
   if(StringSplit(comment, '|', parts) != 4)
      return(false);
   if(parts[0] != SMCAB_COMMENT_TAG || parts[1] != "RSI")
      return(false);
   if(parts[2] == "B")
      dir = 1;
   else
      if(parts[2] == "S")
         dir = -1;
      else
         return(false);
   if(StringLen(parts[3]) < 2 || StringGetCharacter(parts[3], 0) != 'L')
      return(false);
   layer = (int)StringToInteger(StringSubstr(parts[3], 1));
   return(layer >= 1 && layer <= AB_LAYERS);
  }

void CABRSILadder::Sync()
  {
   for(int s = 0; s < 2; s++)
      for(int i = 0; i < AB_LAYERS; i++)
         m_ticket[s][i] = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      int dir = 0, layer = 0;
      if(!ParseComment(PositionGetString(POSITION_COMMENT), dir, layer))
         continue;
      int s = Side(dir);
      int k = layer - 1;
      m_ticket[s][k] = ticket;
      m_entry[s][k] = PositionGetDouble(POSITION_PRICE_OPEN);
      m_lots[s][k] = PositionGetDouble(POSITION_VOLUME);
      if(m_initial[s][k] <= 0.0)
         m_initial[s][k] = m_lots[s][k];
      m_fillAt[s][k] = (datetime)PositionGetInteger(POSITION_TIME);
      m_fired[s][k] = true;
      double sl = PositionGetDouble(POSITION_SL);
      if(sl > 0.0)
         m_sl[s] = sl;
     }
  }

int CABRSILadder::OpenCount(const int dir) const
  {
   int s = Side(dir);
   int n = 0;
   for(int i = 0; i < AB_LAYERS; i++)
      if(m_ticket[s][i] > 0)
         n++;
   return(n);
  }

bool CABRSILadder::HasOpen(const int dir) const
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magic)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      int pdir = 0, layer = 0;
      if(!ParseComment(PositionGetString(POSITION_COMMENT), pdir, layer))
         continue;
      if(pdir == dir)
         return(true);
     }
   return(false);
  }

double CABRSILadder::Extreme(const int dir) const
  {
   ENUM_TIMEFRAMES tf = TF();
   int bars = MathMax(1, m_cfg.slBars);
   if(dir > 0)
     {
      int shift = iLowest(m_symbol, tf, MODE_LOW, bars, 1);
      if(shift < 0)
         return(0.0);
      return(iLow(m_symbol, tf, shift));
     }
   int shift = iHighest(m_symbol, tf, MODE_HIGH, bars, 1);
   if(shift < 0)
      return(0.0);
   return(iHigh(m_symbol, tf, shift));
  }

double CABRSILadder::Newest(const int dir) const
  {
   int s = Side(dir);
   datetime latest = 0;
   double price = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0 || m_entry[s][i] <= 0.0)
         continue;
      if(m_fillAt[s][i] >= latest)
        {
         latest = m_fillAt[s][i];
         price = m_entry[s][i];
        }
     }
   return(price);
  }

double CABRSILadder::BasketRisk(const int dir, const double sl) const
  {
   if(m_risk == NULL || sl <= 0.0)
      return(0.0);
   int s = Side(dir);
   double sum = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0 || m_lots[s][i] <= 0.0 || m_entry[s][i] <= 0.0)
         continue;
      sum += m_lots[s][i] * m_risk.LossPerLot(m_entry[s][i], sl);
     }
   return(sum);
  }

double CABRSILadder::Floating(const int dir) const
  {
   int s = Side(dir);
   double sum = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0 || !PositionSelectByTicket(m_ticket[s][i]))
         continue;
      sum += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }
   return(sum);
  }

double CABRSILadder::AvgEntry(const int dir) const
  {
   int s = Side(dir);
   double vol = 0.0, sum = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0 || m_lots[s][i] <= 0.0)
         continue;
      vol += m_lots[s][i];
      sum += m_lots[s][i] * m_entry[s][i];
     }
   if(vol <= 0.0)
      return(0.0);
   return(sum / vol);
  }

double CABRSILadder::LotFor(const int dir, const int layer, const double price, const double sl, string &why)
  {
   why = "";
   int s = Side(dir);
   if(m_cfg.lotMode == RSI_LOT_FIXED)
     {
      double lot = (dir > 0) ? m_cfg.buyLot[layer] : m_cfg.sellLot[layer];
      if(m_risk == NULL)
         return(lot);
      SABVolRules vol = m_risk.VolumeRules();
      return(AB_FloorVolume(lot, vol));
     }
   if(m_risk == NULL)
     {
      why = "risk module is not ready";
      return(0.0);
     }
   double equity = m_risk.Equity();
   double filled = BasketRisk(dir, sl);
   double budget = equity * m_cfg.riskPercent / 100.0 - filled;
   double cap = equity * m_cfg.maxRiskPercent / 100.0 - filled;
   double w[AB_LAYERS];
   double rpl[AB_LAYERS];
   bool use[AB_LAYERS];
   double one = m_risk.LossPerLot(price, sl);
   for(int i = 0; i < AB_LAYERS; i++)
     {
      w[i] = AB_RSIWeight(i);
      rpl[i] = one;
      bool on = (dir > 0) ? m_cfg.buyOn[i] : m_cfg.sellOn[i];
      use[i] = (on && !m_fired[s][i] && one > 0.0);
     }
   double lots[AB_LAYERS];
   double risk = 0.0;
   SABVolRules vol = m_risk.VolumeRules();
   if(!AB_SizeScaled(budget, cap, w, rpl, use, vol, lots, risk, why))
      return(0.0);
   double prev = 0.0;
   for(int i = 0; i < layer; i++)
      if(m_fired[s][i] && m_lots[s][i] > prev)
         prev = m_lots[s][i];
   if(prev > 0.0 && lots[layer] + 1e-8 < prev)
     {
      double bumped = AB_FloorVolume(prev, vol);
      if(bumped > 0.0 && filled + bumped * one <= equity * m_cfg.maxRiskPercent / 100.0 + 1e-6)
         lots[layer] = bumped;
     }
   return(lots[layer]);
  }

void CABRSILadder::RefreshBasket(const int dir, const double atr)
  {
   if(m_om == NULL || OpenCount(dir) <= 0)
      return;
   double sl = AB_RSIStop(dir, Extreme(dir), atr, m_cfg.slAtr, Newest(dir), m_cfg.minSlAtr);
   if(sl <= 0.0)
      return;
   int s = Side(dir);
   m_sl[s] = sl;
   m_structSL[s] = sl;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0 || m_entry[s][i] <= 0.0)
         continue;
      double tp = 0.0;
      if(m_cfg.tpMode == RSI_TP_PER_LAYER)
         tp = AB_RSITP(dir, m_entry[s][i], sl, m_cfg.tpR[i]);
      if(!m_om.SetSLTP(m_ticket[s][i], dir, sl, tp))
         AB_LogV(StringFormat("RSI %s L%d stop update skipped", AB_DirText(dir), i + 1));
     }
   RememberStructRisk(dir);
  }

void CABRSILadder::RememberStructRisk(const int dir)
  {
   int s = Side(dir);
   if(m_structSL[s] <= 0.0)
      return;
   double risk = BasketRisk(dir, m_structSL[s]);
   if(risk <= 0.0)
      return;
   m_structRisk[s] = risk;
   GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "RK"), risk);
   GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "SS"), m_structSL[s]);
  }

bool CABRSILadder::SymbolBusy() const
  {
   if(m_om != NULL && m_om.IsHedging())
      return(false);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) == m_symbol)
         return(true);
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == m_symbol)
         return(true);
     }
   return(false);
  }

bool CABRSILadder::OpenLayer(const int dir, const int layer, const double atr, const double bid, const double ask)
  {
   if(m_om == NULL || m_risk == NULL)
      return(false);
   int s = Side(dir);
   double price = (dir > 0) ? ask : bid;
   double sl = AB_RSIStop(dir, Extreme(dir), atr, m_cfg.slAtr, price, m_cfg.minSlAtr);
   if(sl <= 0.0)
     {
      m_skip[s] = "no basket stop";
      return(false);
     }
   string why = "";
   double lot = LotFor(dir, layer, price, sl, why);
   if(lot <= 0.0)
     {
      m_skip[s] = (why == "" ? "lot rounded to zero" : why);
      return(false);
     }
   double loss = BasketRisk(dir, sl) + lot * m_risk.LossPerLot(price, sl);
   double cap = m_risk.Equity() * m_cfg.maxRiskPercent / 100.0;
   if(cap > 0.0 && loss > cap + 1e-6)
     {
      m_skip[s] = StringFormat("basket risk %.2f exceeds %.1f%%", loss, m_cfg.maxRiskPercent);
      return(false);
     }
   string mwhy = "";
   if(!m_risk.CheckMargin(dir, lot, price, mwhy))
     {
      m_skip[s] = mwhy;
      return(false);
     }
   if(SymbolBusy())
     {
      m_skip[s] = "netting account already has a position or pending on this symbol";
      return(false);
     }
   double tp = 0.0;
   if(m_cfg.tpMode == RSI_TP_PER_LAYER)
      tp = AB_RSITP(dir, price, sl, m_cfg.tpR[layer]);
   string comment = StringFormat("SMCAB|RSI|%s|L%d", (dir > 0 ? "B" : "S"), layer + 1);
   ulong pos = m_om.SendMarket(dir, lot, sl, tp, comment);
   if(pos == 0)
     {
      m_skip[s] = "broker rejected the RSI layer";
      return(false);
     }
   m_fired[s][layer] = true;
   m_armed[s][layer] = false;
   m_ticket[s][layer] = pos;
   m_entry[s][layer] = price;
   m_lots[s][layer] = lot;
   m_fillAt[s][layer] = TimeCurrent();
   m_initial[s][layer] = lot;
   SaveFlag(dir, layer);
   AB_Log(StringFormat("RSI FILL %s L%d  vol %.2f @ %s  SL %s  TP %s",
                       AB_DirText(dir), layer + 1, lot,
                       DoubleToString(price, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       DoubleToString(sl, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
                       DoubleToString(tp, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
   Sync();
   RefreshBasket(dir, atr);
   m_skip[s] = "-";
   return(true);
  }

bool CABRSILadder::ReduceTo(const int dir, const double keepFraction)
  {
   if(m_om == NULL || keepFraction <= 0.0 || keepFraction >= 1.0)
      return(false);
   int s = Side(dir);
   bool saw = false;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      ulong ticket = m_ticket[s][i];
      if(ticket == 0)
         continue;
      if(!PositionSelectByTicket(ticket))
        {
         m_ticket[s][i] = 0;
         continue;
        }
      saw = true;
      double have = PositionGetDouble(POSITION_VOLUME);
      double basis = (m_initial[s][i] > 0.0) ? m_initial[s][i] : have;
      double keep = basis * keepFraction;
      if(have <= keep + 1e-8)
         continue;
      if(!m_om.ClosePartial(ticket, have - keep))
         return(false);
      if(PositionSelectByTicket(ticket))
        {
         double left = PositionGetDouble(POSITION_VOLUME);
         if(left > keep + 1e-8)
            return(false);
         m_lots[s][i] = left;
        }
      else
         m_lots[s][i] = 0.0;
     }
   return(saw);
  }

void CABRSILadder::CloseSide(const int dir, const string why)
  {
   if(m_om == NULL)
      return;
   int s = Side(dir);
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0)
         continue;
      AB_Log(StringFormat("RSI %s L%d close (%s)", AB_DirText(dir), i + 1, why));
      m_om.ClosePosition(m_ticket[s][i]);
     }
  }

void CABRSILadder::ManageOpen(const int dir, const double atr, const double bid, const double ask,
                              const datetime now, const datetime barTime)
  {
   if(OpenCount(dir) <= 0 || m_om == NULL || m_risk == NULL)
      return;
   int s = Side(dir);
   double sl = (m_sl[s] > 0.0) ? m_sl[s] : AB_RSIStop(dir, Extreme(dir), atr, m_cfg.slAtr, Newest(dir), m_cfg.minSlAtr);
   if(m_structRisk[s] <= 0.0 && !m_be[s] && m_structSL[s] > 0.0)
      RememberStructRisk(dir);
   double unit = (m_structRisk[s] > 0.0) ? m_structRisk[s] : BasketRisk(dir, (m_structSL[s] > 0.0 ? m_structSL[s] : sl));
   double profit = Floating(dir);
   double rsi = (m_cfg.trigger == RSI_TRIG_INTRABAR) ? m_live : m_closed;

   if(m_cfg.useRsiExit && profit > 0.0)
     {
      if((dir > 0 && rsi >= m_cfg.exitBuy) || (dir < 0 && rsi <= m_cfg.exitSell))
        {
         CloseSide(dir, "RSI exit");
         return;
        }
     }
   if(m_cfg.tpMode == RSI_TP_BASKET && unit > 0.0)
     {
      bool attempted = false;
      if(m_partial[s] < 1 && profit >= 1.0 * unit)
        {
         attempted = true;
         if(ReduceTo(dir, 2.0 / 3.0))
           {
            m_partial[s] = 1;
            GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "P"), 1.0);
            AB_Log(StringFormat("RSI %s basket partial at 1R", AB_DirText(dir)));
           }
        }
      else
         if(m_partial[s] == 1 && profit >= 2.0 * unit)
           {
            attempted = true;
            if(ReduceTo(dir, 1.0 / 3.0))
              {
               m_partial[s] = 2;
               GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "P"), 2.0);
               AB_Log(StringFormat("RSI %s basket partial at 2R", AB_DirText(dir)));
              }
           }
         else
            if(m_partial[s] >= 2 && profit >= 3.0 * unit)
              {
               CloseSide(dir, "basket 3R");
               return;
              }
      if(attempted)
         return;
     }
   if(unit <= 0.0)
      return;
   long since = (long)now - (long)m_lastModify[s];
   if(m_lastModify[s] > 0 && since < m_cfg.modifyCooldownSec)
      return;

   bool want = false;
   double target = m_sl[s];
   if(m_cfg.useBE && !m_be[s] && profit >= m_cfg.beTriggerR * unit)
     {
      double pt = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      double avg = AvgEntry(dir);
      if(avg > 0.0)
        {
         target = avg + dir * m_cfg.beOffsetPoints * pt;
         want = true;
        }
     }
   if(m_cfg.useTrail && profit >= m_cfg.trailStartR * unit)
     {
      if(!m_cfg.trailOncePerBar || barTime != m_trailBar[s])
        {
         double px = (dir > 0) ? bid : ask;
         double cand = px - dir * m_cfg.trailAtr * atr;
         double step = m_cfg.trailStepPoints * SymbolInfoDouble(m_symbol, SYMBOL_POINT);
         if(target <= 0.0 || (cand - target) * dir >= step)
           {
            target = cand;
            want = true;
           }
        }
     }
   if(!want || target <= 0.0)
      return;
   bool moved = false;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_ticket[s][i] == 0)
         continue;
      if(m_om.ImproveSL(m_ticket[s][i], dir, target, m_cfg.modifyMinAtr * atr))
         moved = true;
     }
   m_lastModify[s] = now;
   if(!moved)
      return;
   m_sl[s] = target;
   if(m_cfg.useBE && !m_be[s] && profit >= m_cfg.beTriggerR * unit)
     {
      m_be[s] = true;
      GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "BE"), 1.0);
      AB_Log(StringFormat("RSI %s basket break-even SL -> %s", AB_DirText(dir),
                          DoubleToString(target, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
     }
   if(m_cfg.useTrail && (target - AvgEntry(dir)) * dir > m_cfg.beOffsetPoints * SymbolInfoDouble(m_symbol, SYMBOL_POINT))
     {
      m_trailBar[s] = barTime;
      AB_Log(StringFormat("RSI %s basket trailing SL -> %s", AB_DirText(dir),
                          DoubleToString(target, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS))));
     }
  }

void CABRSILadder::ArmCrosses(const int dir, const double prev, const double cur)
  {
   int s = Side(dir);
   double level[AB_LAYERS];
   bool on[AB_LAYERS];
   bool fired[AB_LAYERS];
   bool hit[AB_LAYERS];
   for(int i = 0; i < AB_LAYERS; i++)
     {
      level[i] = (dir > 0) ? m_cfg.buyLevel[i] : m_cfg.sellLevel[i];
      on[i] = (dir > 0) ? m_cfg.buyOn[i] : m_cfg.sellOn[i];
      fired[i] = m_fired[s][i];
     }
   AB_RSICrosses(dir, prev, cur, level, on, fired, hit);
   for(int i = 0; i < AB_LAYERS; i++)
      if(hit[i])
         m_armed[s][i] = true;
  }

void CABRSILadder::ArmIntrabar(const int dir, const double prev, const double live, const datetime now)
  {
   int s = Side(dir);
   int hold = MathMax(0, m_cfg.confirmSec);
   for(int i = 0; i < AB_LAYERS; i++)
     {
      bool on = (dir > 0) ? m_cfg.buyOn[i] : m_cfg.sellOn[i];
      double level = (dir > 0) ? m_cfg.buyLevel[i] : m_cfg.sellLevel[i];
      if(!on || m_fired[s][i])
        {
         m_hold[s][i] = 0;
         continue;
        }
      bool beyond = (dir > 0) ? (live <= level) : (live >= level);
      bool cameFrom = (dir > 0) ? (prev > level) : (prev < level);
      if(!beyond)
        {
         m_hold[s][i] = 0;
         m_armed[s][i] = false;
         continue;
        }
      if(cameFrom && m_hold[s][i] == 0)
         m_hold[s][i] = now;
      if(m_hold[s][i] > 0 && (long)now - (long)m_hold[s][i] >= hold)
         m_armed[s][i] = true;
     }
  }

void CABRSILadder::FireArmed(const int dir, const double cur, const double atr, const double bid, const double ask,
                             const bool canOpen, const bool blocked, const bool trendBlock)
  {
   int s = Side(dir);
   if(!canOpen)
     {
      if(m_skip[s] == "-")
         m_skip[s] = "entries paused";
      return;
     }
   if(blocked)
     {
      m_skip[s] = "blocked by the breakout module";
      return;
     }
   if(trendBlock)
     {
      m_skip[s] = "trend guard";
      return;
     }
   if(m_om != NULL && !m_om.IsHedging())
     {
      int first = -1;
      for(int i = 0; i < AB_LAYERS; i++)
        {
         bool on = (dir > 0) ? m_cfg.buyOn[i] : m_cfg.sellOn[i];
         if(!on)
            continue;
         if(first < 0)
            first = i;
         else
            m_armed[s][i] = false;
        }
     }
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_fired[s][i] || !m_armed[s][i])
         continue;
      double level = (dir > 0) ? m_cfg.buyLevel[i] : m_cfg.sellLevel[i];
      bool beyond = (dir > 0) ? (cur <= level) : (cur >= level);
      if(!beyond)
        {
         m_armed[s][i] = false;
         continue;
        }
      if(!OpenLayer(dir, i, atr, bid, ask))
         break;
     }
  }

void CABRSILadder::ResetCycle(const int dir, const double rsi)
  {
   if(OpenCount(dir) > 0)
      return;
   double reset = (dir > 0) ? m_cfg.buyReset : m_cfg.sellReset;
   bool back = (dir > 0) ? (rsi > reset) : (rsi < reset);
   if(!back)
      return;
   int s = Side(dir);
   bool any = false;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_fired[s][i] || m_armed[s][i])
         any = true;
      m_fired[s][i] = false;
      m_armed[s][i] = false;
      m_entry[s][i] = 0.0;
      m_lots[s][i] = 0.0;
      m_initial[s][i] = 0.0;
      m_fillAt[s][i] = 0;
      SaveFlag(dir, i);
     }
   if(any)
     {
      m_be[s] = false;
      m_partial[s] = 0;
      m_sl[s] = 0.0;
      m_structSL[s] = 0.0;
      m_structRisk[s] = 0.0;
      GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "BE"), 0.0);
      GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "P"), 0.0);
      GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "RK"), 0.0);
      GlobalVariableSet(GV((dir > 0 ? "B" : "S") + "SS"), 0.0);
      AB_Log(StringFormat("RSI %s cycle reset", AB_DirText(dir)));
     }
  }

void CABRSILadder::Manage(const double atr, const double bid, const double ask, const datetime now,
                          const datetime barTime, const bool canOpen,
                          const bool blockBuy, const bool blockSell, const ENUM_AB_TREND m15Bias)
  {
   if(!m_enabled || !ReadRSI())
      return;
   if(!m_seeded)
     {
      m_prevLive = m_live;
      m_barTime = iTime(m_symbol, TF(), 0);
      m_seeded = true;
      Sync();
      return;
     }
   Sync();
   datetime rsiBar = iTime(m_symbol, TF(), 0);
   bool closedBar = (rsiBar > 0 && m_barTime > 0 && rsiBar != m_barTime);
   if(rsiBar > 0)
      m_barTime = rsiBar;
   double signal = (m_cfg.trigger == RSI_TRIG_INTRABAR) ? m_live : m_closed;
   ResetCycle(1, signal);
   ResetCycle(-1, signal);
   ManageOpen(1, atr, bid, ask, now, (barTime > 0 ? barTime : rsiBar));
   ManageOpen(-1, atr, bid, ask, now, (barTime > 0 ? barTime : rsiBar));
   Sync();

   if(m_cfg.trigger == RSI_TRIG_BAR_CLOSE)
     {
      if(closedBar)
        {
         ArmCrosses(1, m_prevClosed, m_closed);
         ArmCrosses(-1, m_prevClosed, m_closed);
        }
     }
   else
     {
      ArmIntrabar(1, m_prevLive, m_live, now);
      ArmIntrabar(-1, m_prevLive, m_live, now);
     }
   bool bear = (m_cfg.trendGuard && m15Bias == ABT_BEARISH);
   bool bull = (m_cfg.trendGuard && m15Bias == ABT_BULLISH);
   FireArmed(1, signal, atr, bid, ask, canOpen, blockBuy, bear);
   FireArmed(-1, signal, atr, bid, ask, canOpen, blockSell, bull);
   m_prevLive = m_live;
   Draw();
  }

bool CABRSILadder::BlocksBreakout(const int dir) const
  {
   if(!m_enabled)
      return(false);
   if(m_om != NULL && !m_om.IsHedging())
      return(HasOpen(1) || HasOpen(-1));
   if(m_cfg.conflict != AB_CONFLICT_BLOCK)
      return(false);
   return(HasOpen(-dir));
  }

void CABRSILadder::CloseAll(const string why)
  {
   if(!m_enabled)
      return;
   Sync();
   CloseSide(1, why);
   CloseSide(-1, why);
  }

string CABRSILadder::StartupText() const
  {
   if(!m_cfg.enabled)
      return("RSI ladder OFF");
   double lots = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_cfg.buyOn[i])
         lots += m_cfg.buyLot[i];
     }
   double per = (m_risk != NULL) ? m_risk.MoneyPerPriceUnit(lots) : 0.0;
   return(StringFormat("RSI ladder ON | %s | magic %I64u | FIXED %.2f lots/side (%.2f per 1.0 move) | cap %.1f%% | %s",
                       (m_cfg.lotMode == RSI_LOT_FIXED ? "FIXED" : "RISK_SCALED 1:3:9:27:81"),
                       m_cfg.magic, lots, per, m_cfg.maxRiskPercent,
                       "averaging down is enabled for this module only"));
  }

color CABRSILadder::ZoneColor() const
  {
   double v = Rsi();
   if(v <= 35.0)
      return(clrDodgerBlue);
   if(v >= 60.0)
      return(clrOrangeRed);
   return(clrWhite);
  }

string CABRSILadder::ValueText() const
  {
   if(!m_enabled)
      return("RSI ladder: OFF");
   return(StringFormat("RSI %.1f (%s)", Rsi(), (m_cfg.trigger == RSI_TRIG_INTRABAR ? "live" : "closed")));
  }

string CABRSILadder::NextText() const
  {
   if(!m_enabled)
      return("RSI next  : -");
   string buy = "-", sell = "-";
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_cfg.buyOn[i] && !m_fired[0][i] && buy == "-")
         buy = DoubleToString(m_cfg.buyLevel[i], 0);
      if(m_cfg.sellOn[i] && !m_fired[1][i] && sell == "-")
         sell = DoubleToString(m_cfg.sellLevel[i], 0);
     }
   return("RSI next  : BUY " + buy + "   SELL " + sell);
  }

string CABRSILadder::FiredText() const
  {
   int b = 0, s = 0, bt = 0, st = 0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      if(m_cfg.buyOn[i])
        {
         bt++;
         if(m_fired[0][i])
            b++;
        }
      if(m_cfg.sellOn[i])
        {
         st++;
         if(m_fired[1][i])
            s++;
        }
     }
   return(StringFormat("RSI fired : BUY %d/%d   SELL %d/%d", b, bt, s, st));
  }

string CABRSILadder::BasketText() const
  {
   if(!m_enabled)
      return("RSI basket: -");
   int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
   double bl = 0.0, sl = 0.0;
   for(int i = 0; i < AB_LAYERS; i++)
     {
      bl += (m_ticket[0][i] > 0 ? m_lots[0][i] : 0.0);
      sl += (m_ticket[1][i] > 0 ? m_lots[1][i] : 0.0);
     }
   return(StringFormat("RSI basket: BUY %.2f @ %s SL %s   SELL %.2f @ %s SL %s",
                       bl, (AvgEntry(1) > 0.0 ? DoubleToString(AvgEntry(1), digits) : "-"),
                       (m_sl[0] > 0.0 ? DoubleToString(m_sl[0], digits) : "-"),
                       sl, (AvgEntry(-1) > 0.0 ? DoubleToString(AvgEntry(-1), digits) : "-"),
                       (m_sl[1] > 0.0 ? DoubleToString(m_sl[1], digits) : "-")));
  }

string CABRSILadder::RiskText() const
  {
   if(!m_enabled || m_risk == NULL || m_risk.Equity() <= 0.0)
      return("RSI risk  : -");
   double eq = m_risk.Equity();
   double br = BasketRisk(1, m_sl[0]);
   double sr = BasketRisk(-1, m_sl[1]);
   double bf = Floating(1);
   double sf = Floating(-1);
   double bUnit = (m_structRisk[0] > 0.0) ? m_structRisk[0] : br;
   double sUnit = (m_structRisk[1] > 0.0) ? m_structRisk[1] : sr;
   double bR = (bUnit > 0.0) ? bf / bUnit : 0.0;
   double sR = (sUnit > 0.0) ? sf / sUnit : 0.0;
   return(StringFormat("RSI P/L   : BUY %+.2f (%+.2fR, %.2f%%)  SELL %+.2f (%+.2fR, %.2f%%)",
                       bf, bR, 100.0 * br / eq, sf, sR, 100.0 * sr / eq));
  }

string CABRSILadder::CycleText() const
  {
   if(!m_enabled)
      return("RSI cycle : -");
   string b = (OpenCount(1) > 0 ? "open" : "flat");
   string s = (OpenCount(-1) > 0 ? "open" : "flat");
   return("RSI cycle : BUY " + b + "   SELL " + s);
  }

string CABRSILadder::SkipText() const
  {
   if(!m_enabled)
      return("RSI skip  : module off");
   if(m_skip[0] != "-" )
      return("RSI skip  : BUY " + m_skip[0]);
   if(m_skip[1] != "-")
      return("RSI skip  : SELL " + m_skip[1]);
   return("RSI skip  : -");
  }

void CABRSILadder::Draw() const
  {
   if(!g_AB_Draw || !m_enabled)
      return;
   datetime t1 = (datetime)((long)TimeCurrent() - 3600);
   datetime t2 = (datetime)((long)TimeCurrent() + 1800);
   for(int s = 0; s < 2; s++)
     {
      int dir = (s == 0 ? 1 : -1);
      color clr = (dir > 0 ? clrDodgerBlue : clrOrangeRed);
      if(m_sl[s] > 0.0 && OpenCount(dir) > 0)
         AB_DrawLevel(SMCAB_PREFIX + (s == 0 ? "RSI_SLB" : "RSI_SLS"), t1, t2, m_sl[s],
                      (s == 0 ? "RSI buy SL" : "RSI sell SL"), clrRed, STYLE_DASH);
      for(int i = 0; i < AB_LAYERS; i++)
        {
         if(m_ticket[s][i] == 0 || m_entry[s][i] <= 0.0)
            continue;
         string base = SMCAB_PREFIX + "RSI_" + (s == 0 ? "B" : "S") + IntegerToString(i);
         datetime when = (m_fillAt[s][i] > 0 ? m_fillAt[s][i] : TimeCurrent());
         if(ObjectFind(0, base) < 0)
            ObjectCreate(0, base, OBJ_ARROW, 0, when, m_entry[s][i]);
         ObjectSetInteger(0, base, OBJPROP_ARROWCODE, (dir > 0 ? 233 : 234));
         ObjectSetInteger(0, base, OBJPROP_COLOR, clr);
         ObjectSetInteger(0, base, OBJPROP_WIDTH, 1);
         ObjectSetInteger(0, base, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, base, OBJPROP_HIDDEN, true);
         ObjectMove(0, base, 0, when, m_entry[s][i]);
         double level = (dir > 0) ? m_cfg.buyLevel[i] : m_cfg.sellLevel[i];
         AB_DrawText(base + "_T", when, m_entry[s][i], "RSI " + DoubleToString(level, 0), clr,
                     (dir > 0 ? ANCHOR_LEFT_UPPER : ANCHOR_LEFT_LOWER), 8);
         if(m_cfg.tpMode == RSI_TP_PER_LAYER)
           {
            double basis = (m_structSL[s] > 0.0) ? m_structSL[s] : m_sl[s];
            double tp = AB_RSITP(dir, m_entry[s][i], basis, m_cfg.tpR[i]);
            if(tp > 0.0)
               AB_DrawLevel(base + "_TP", t1, t2, tp, StringFormat("RSI L%d %.0fR", i + 1, m_cfg.tpR[i]), clrLimeGreen, STYLE_DOT);
           }
        }
     }
  }

#endif // SMCAB_RSILADDER_MQH
