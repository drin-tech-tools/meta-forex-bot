//+------------------------------------------------------------------+
//|                                                  AB_Momentum.mqh |
//|  Momentum confirmation. Either a wide breakout candle or a tick   |
//|  burst is enough. Momentum never blocks an order; it only         |
//|  tightens that side's trailing entry.                             |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Momentum.mqh       |
//+------------------------------------------------------------------+
#ifndef SMCAB_MOMENTUM_MQH
#define SMCAB_MOMENTUM_MQH

#include "AB_Utils.mqh"

#define AB_VEL_CAP 180

struct SABMomentumConfig
  {
   bool              enabled;
   double            minBodyATR;
   double            velocityATR;
   int               velocitySeconds;
  };

//+------------------------------------------------------------------+
//| CABMomentum - one sample per second, so a tick flood stays cheap. |
//+------------------------------------------------------------------+
class CABMomentum
  {
private:
   SABMomentumConfig m_cfg;
   datetime          m_time[AB_VEL_CAP];
   double            m_price[AB_VEL_CAP];
   int               m_count;
   int               m_next;
   bool              m_bodyBuy;
   bool              m_bodySell;

public:
                     CABMomentum();
   void              Init(const SABMomentumConfig &cfg);
   void              Reset();

   //--- Call on each new closed entry bar.
   void              OnClosedBar(const double open, const double close, const double atr, const double buyLevel,
                                 const double sellLevel, const bool buyLevelOk, const bool sellLevelOk);
   //--- Call on each tick with the latest price. Samples at most once a second.
   void              OnTick(const datetime now, const double price);
   bool              BuyActive(const double atr) const;
   bool              SellActive(const double atr) const;
   string            Text(const double atr) const;
  };

CABMomentum::CABMomentum()
  {
   m_count = 0;
   m_next  = 0;
   m_bodyBuy = false;
   m_bodySell = false;
   Init(m_cfg);
  }

void CABMomentum::Init(const SABMomentumConfig &cfg)
  {
   m_cfg = cfg;
   Reset();
  }

void CABMomentum::Reset()
  {
   m_count = 0;
   m_next  = 0;
   m_bodyBuy = false;
   m_bodySell = false;
   for(int i = 0; i < AB_VEL_CAP; i++)
     {
      m_time[i] = 0;
      m_price[i] = 0.0;
     }
  }

void CABMomentum::OnClosedBar(const double open, const double close, const double atr, const double buyLevel,
                              const double sellLevel, const bool buyLevelOk, const bool sellLevelOk)
  {
   m_bodyBuy  = false;
   m_bodySell = false;
   if(!m_cfg.enabled || atr <= 0.0)
      return;
   double body = MathAbs(close - open);
   if(body < m_cfg.minBodyATR * atr)
      return;
   if(close > open && buyLevelOk && close > buyLevel)
      m_bodyBuy = true;
   if(close < open && sellLevelOk && close < sellLevel)
      m_bodySell = true;
  }

void CABMomentum::OnTick(const datetime now, const double price)
  {
   if(price <= 0.0 || now <= 0)
      return;
   if(m_count > 0)
     {
      int last = (m_next - 1 + AB_VEL_CAP) % AB_VEL_CAP;
      if(m_time[last] == now)
        {
         m_price[last] = price;
         return;
        }
     }
   m_time[m_next]  = now;
   m_price[m_next] = price;
   m_next = (m_next + 1) % AB_VEL_CAP;
   if(m_count < AB_VEL_CAP)
      m_count++;
  }

//--- Price change over the velocity window, signed (up is positive).
double AB_VelocityMove(const datetime &times[], const double &prices[], const int count, const int next,
                       const datetime now, const int seconds)
  {
   if(count <= 0 || seconds <= 0)
      return(0.0);
   datetime limit = now - (datetime)seconds;
   double oldest = 0.0;
   datetime oldestT = 0;
   double newest = 0.0;
   for(int n = 0; n < count; n++)
     {
      int i = (next - 1 - n + AB_VEL_CAP * 2) % AB_VEL_CAP;
      if(times[i] <= 0)
         continue;
      if(n == 0)
         newest = prices[i];
      if(times[i] >= limit)
        {
         oldest  = prices[i];
         oldestT = times[i];
        }
     }
   if(oldestT <= 0 || newest <= 0.0)
      return(0.0);
   return(newest - oldest);
  }

bool CABMomentum::BuyActive(const double atr) const
  {
   if(!m_cfg.enabled)
      return(false);
   if(m_bodyBuy)
      return(true);
   if(atr <= 0.0)
      return(false);
   double move = AB_VelocityMove(m_time, m_price, m_count, m_next, AB_ServerNow(), m_cfg.velocitySeconds);
   return(move >= m_cfg.velocityATR * atr);
  }

bool CABMomentum::SellActive(const double atr) const
  {
   if(!m_cfg.enabled)
      return(false);
   if(m_bodySell)
      return(true);
   if(atr <= 0.0)
      return(false);
   double move = AB_VelocityMove(m_time, m_price, m_count, m_next, AB_ServerNow(), m_cfg.velocitySeconds);
   return(-move >= m_cfg.velocityATR * atr);
  }

string CABMomentum::Text(const double atr) const
  {
   if(!m_cfg.enabled)
      return("off");
   bool b = BuyActive(atr);
   bool s = SellActive(atr);
   if(b && s) return("BUY+SELL");
   if(b) return("BUY");
   if(s) return("SELL");
   return("quiet");
  }

#endif // SMCAB_MOMENTUM_MQH
