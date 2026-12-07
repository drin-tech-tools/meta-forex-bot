//+------------------------------------------------------------------+
//|                                                     Sessions.mqh |
//|  Kill zones defined in New York time, converted to server time.  |
//|  Install path: MQL5/Include/SMC_KillZone/Sessions.mqh             |
//+------------------------------------------------------------------+
#ifndef SMCKZ_SESSIONS_MQH
#define SMCKZ_SESSIONS_MQH

#include <SMC_KillZone/Common.mqh>

//--- Settings handed over from the EA inputs.
struct SSessionConfig
  {
   bool              enabled[KZ_COUNT];   // trade entries allowed in this kill zone
   int               startMin[KZ_COUNT];  // NY minutes after midnight
   int               endMin[KZ_COUNT];    // NY minutes after midnight (0 means 24:00)
   color             colors[KZ_COUNT];    // shading colour
   bool              useManualOffset;     // force the manual server offset (live too)
   int               manualOffsetHours;   // server GMT offset in standard (winter) time
   bool              serverFollowsUSDST;  // server adds +1h while the US is on DST (Pepperstone: yes)
  };

//+------------------------------------------------------------------+
//| CSessionManager                                                   |
//+------------------------------------------------------------------+
class CSessionManager
  {
private:
   SSessionConfig    m_cfg;
   string            m_names[KZ_COUNT];
   ENUM_TIMEFRAMES   m_tf;
   SSessionRange     m_current[KZ_COUNT];  // session in progress
   SSessionRange     m_last[KZ_COUNT];     // most recent completed session

   datetime          NthSundayUTC(const int year, const int month, const int n) const;
   int               EffectiveEnd(const int z) const;
   int               MeasuredOffsetSec() const;
   int               BaseOffsetSec() const;
   void              DrawSession(const int z, const SSessionRange &rng, const datetime extendTo) const;

public:
                     CSessionManager();
   void              Init(const SSessionConfig &cfg, const ENUM_TIMEFRAMES tf);
   void              Reset();

   //--- time conversion
   bool              IsUSDST(const datetime utc) const;
   int               OffsetForUTC(const datetime utc) const;
   datetime          ServerToUTC(const datetime server) const;
   datetime          ServerToNY(const datetime server) const;
   datetime          NYToServer(const datetime ny) const;
   int               NYMinuteOfDay(const datetime server) const;
   int               CurrentServerOffsetHours() const;
   bool              UsingManualOffset() const;

   //--- kill zones
   bool              InZoneMinute(const int z, const int nyMinute) const;
   int               ActiveZone(const datetime server, const bool enabledOnly) const;
   datetime          ZoneStartServer(const int z, const datetime server) const;
   datetime          ZoneEndServer(const int z, const datetime server) const;
   string            ZoneName(const int z) const;
   string            ZoneWindowText(const int z) const;
   bool              ZoneEnabled(const int z) const { return(z >= 0 && z < KZ_COUNT && m_cfg.enabled[z]); }

   //--- session ranges
   void              ProcessBar(const MqlRates &bar, const datetime extendTo);
   bool              LastRange(const int z, SSessionRange &out) const;
  };

//+------------------------------------------------------------------+
CSessionManager::CSessionManager()
  {
   m_names[KZ_ASIA]    = "Asia";
   m_names[KZ_LONDON]  = "London";
   m_names[KZ_NEWYORK] = "New York";
   m_tf = PERIOD_CURRENT;
   for(int z = 0; z < KZ_COUNT; z++)
     {
      m_cfg.enabled[z]  = false;
      m_cfg.startMin[z] = 0;
      m_cfg.endMin[z]   = 0;
      m_cfg.colors[z]   = clrNONE;
     }
   m_cfg.useManualOffset    = false;
   m_cfg.manualOffsetHours  = 2;
   m_cfg.serverFollowsUSDST = true;
   Reset();
  }

//+------------------------------------------------------------------+
//| Store settings.                                                   |
//+------------------------------------------------------------------+
void CSessionManager::Init(const SSessionConfig &cfg, const ENUM_TIMEFRAMES tf)
  {
   m_cfg = cfg;
   m_tf  = tf;
   Reset();
  }

//+------------------------------------------------------------------+
//| Forget all tracked session ranges (used before a history rebuild).|
//+------------------------------------------------------------------+
void CSessionManager::Reset()
  {
   for(int z = 0; z < KZ_COUNT; z++)
     {
      m_current[z].Reset();
      m_last[z].Reset();
     }
  }

//+------------------------------------------------------------------+
//| 00:00 UTC of the n-th Sunday of a month.                          |
//+------------------------------------------------------------------+
datetime CSessionManager::NthSundayUTC(const int year, const int month, const int n) const
  {
   MqlDateTime dt;
   dt.year = year;
   dt.mon  = month;
   dt.day  = 1;
   dt.hour = 0;
   dt.min  = 0;
   dt.sec  = 0;
   dt.day_of_week = 0;
   dt.day_of_year = 0;
   datetime first = StructToTime(dt);
   MqlDateTime chk;
   TimeToStruct(first, chk);
   //--- days from the 1st to the first Sunday (day_of_week: 0 = Sunday)
   int toSunday = (7 - chk.day_of_week) % 7;
   return(first + (datetime)((toSunday + 7 * (n - 1)) * 86400));
  }

//+------------------------------------------------------------------+
//| US daylight saving: 2nd Sunday of March 02:00 EST (07:00 UTC)     |
//| until 1st Sunday of November 02:00 EDT (06:00 UTC).               |
//+------------------------------------------------------------------+
bool CSessionManager::IsUSDST(const datetime utc) const
  {
   MqlDateTime dt;
   TimeToStruct(utc, dt);
   datetime start = NthSundayUTC(dt.year, 3, 2) + 7 * 3600;
   datetime end   = NthSundayUTC(dt.year, 11, 1) + 6 * 3600;
   return(utc >= start && utc < end);
  }

//+------------------------------------------------------------------+
//| Server minus GMT, measured from the live clocks, rounded to 30min.|
//| Only meaningful outside the Strategy Tester.                      |
//+------------------------------------------------------------------+
int CSessionManager::MeasuredOffsetSec() const
  {
   long diff = (long)TimeTradeServer() - (long)TimeGMT();
   return((int)(MathRound((double)diff / 1800.0) * 1800.0));
  }

//+------------------------------------------------------------------+
//| Server offset in standard (non-DST) time, in seconds.             |
//+------------------------------------------------------------------+
int CSessionManager::BaseOffsetSec() const
  {
   if(UsingManualOffset())
      return(m_cfg.manualOffsetHours * 3600);
   int measured = MeasuredOffsetSec();
   //--- If the server shifts with US DST, remove today's DST hour to get the base offset.
   if(m_cfg.serverFollowsUSDST && IsUSDST(TimeGMT()))
      measured -= 3600;
   return(measured);
  }

//+------------------------------------------------------------------+
//| TimeGMT() is not reliable in the Strategy Tester, so the tester   |
//| always uses the manual offset.                                    |
//+------------------------------------------------------------------+
bool CSessionManager::UsingManualOffset() const
  {
   return(m_cfg.useManualOffset || SMC_IsTester());
  }

//+------------------------------------------------------------------+
//| Server-minus-GMT offset (seconds) valid at a UTC moment.          |
//+------------------------------------------------------------------+
int CSessionManager::OffsetForUTC(const datetime utc) const
  {
   int offset = BaseOffsetSec();
   if(m_cfg.serverFollowsUSDST && IsUSDST(utc))
      offset += 3600;
   return(offset);
  }

//+------------------------------------------------------------------+
//| Current offset in whole hours (for the dashboard / logs).         |
//+------------------------------------------------------------------+
int CSessionManager::CurrentServerOffsetHours() const
  {
   datetime utc = ServerToUTC(SMC_ServerNow());
   return(OffsetForUTC(utc) / 3600);
  }

//+------------------------------------------------------------------+
//| Server time -> UTC.                                               |
//+------------------------------------------------------------------+
datetime CSessionManager::ServerToUTC(const datetime server) const
  {
   //--- first guess with the base offset, then refine with the DST-aware offset
   datetime guess = server - (datetime)BaseOffsetSec();
   return(server - (datetime)OffsetForUTC(guess));
  }

//+------------------------------------------------------------------+
//| Server time -> New York local time.                               |
//+------------------------------------------------------------------+
datetime CSessionManager::ServerToNY(const datetime server) const
  {
   datetime utc = ServerToUTC(server);
   int behindUTC = IsUSDST(utc) ? 4 * 3600 : 5 * 3600;   // EDT = UTC-4, EST = UTC-5
   return(utc - (datetime)behindUTC);
  }

//+------------------------------------------------------------------+
//| New York local time -> server time.                               |
//+------------------------------------------------------------------+
datetime CSessionManager::NYToServer(const datetime ny) const
  {
   datetime utc = ny + 5 * 3600;          // assume EST first
   if(IsUSDST(utc))
      utc = ny + 4 * 3600;                // EDT
   return(utc + (datetime)OffsetForUTC(utc));
  }

//+------------------------------------------------------------------+
//| Minutes after New York midnight for a server time.                |
//+------------------------------------------------------------------+
int CSessionManager::NYMinuteOfDay(const datetime server) const
  {
   datetime ny = ServerToNY(server);
   return((int)((ny % 86400) / 60));
  }

//+------------------------------------------------------------------+
//| End minute with 00:00 treated as 24:00 when start > 0.            |
//+------------------------------------------------------------------+
int CSessionManager::EffectiveEnd(const int z) const
  {
   int e = m_cfg.endMin[z];
   if(e == 0 && m_cfg.startMin[z] > 0)
      e = 1440;
   return(e);
  }

//+------------------------------------------------------------------+
//| Is a NY minute-of-day inside kill zone z? Handles midnight wrap.  |
//+------------------------------------------------------------------+
bool CSessionManager::InZoneMinute(const int z, const int nyMinute) const
  {
   int s = m_cfg.startMin[z];
   int e = EffectiveEnd(z);
   if(s == e)
      return(false);
   if(s < e)
      return(nyMinute >= s && nyMinute < e);
   return(nyMinute >= s || nyMinute < e);   // e.g. 22:00 - 03:00
  }

//+------------------------------------------------------------------+
//| Index of the kill zone active at a server time, or -1.            |
//+------------------------------------------------------------------+
int CSessionManager::ActiveZone(const datetime server, const bool enabledOnly) const
  {
   int m = NYMinuteOfDay(server);
   for(int z = 0; z < KZ_COUNT; z++)
     {
      if(enabledOnly && !m_cfg.enabled[z])
         continue;
      if(InZoneMinute(z, m))
         return(z);
     }
   return(-1);
  }

//+------------------------------------------------------------------+
//| Server time the current session of zone z started.                |
//+------------------------------------------------------------------+
datetime CSessionManager::ZoneStartServer(const int z, const datetime server) const
  {
   datetime ny  = ServerToNY(server);
   int      sec = (int)(ny % 86400);
   int      sinceStart = ((sec / 60 - m_cfg.startMin[z]) % 1440 + 1440) % 1440;
   return(server - (datetime)(sinceStart * 60 + sec % 60));
  }

//+------------------------------------------------------------------+
//| Server time the current session of zone z ends.                   |
//+------------------------------------------------------------------+
datetime CSessionManager::ZoneEndServer(const int z, const datetime server) const
  {
   datetime ny  = ServerToNY(server);
   int      sec = (int)(ny % 86400);
   int      untilEnd = ((EffectiveEnd(z) % 1440 - sec / 60) % 1440 + 1440) % 1440;
   return(server + (datetime)(untilEnd * 60 - sec % 60));
  }

string CSessionManager::ZoneName(const int z) const
  {
   if(z < 0 || z >= KZ_COUNT)
      return("None");
   return(m_names[z]);
  }

string CSessionManager::ZoneWindowText(const int z) const
  {
   if(z < 0 || z >= KZ_COUNT)
      return("");
   return(SMC_MinutesToText(m_cfg.startMin[z]) + "-" + SMC_MinutesToText(m_cfg.endMin[z]) + " NY");
  }

//+------------------------------------------------------------------+
//| Feed one CLOSED bar. Updates the running high/low of every kill   |
//| zone (tracked even when trading in that zone is disabled, because |
//| e.g. the Asia range is still a liquidity pool).                   |
//+------------------------------------------------------------------+
void CSessionManager::ProcessBar(const MqlRates &bar, const datetime extendTo)
  {
   datetime ny     = ServerToNY(bar.time);
   int      minute = (int)((ny % 86400) / 60);
   long     nyDay  = (long)(ny - ny % 86400);
   int      period = PeriodSeconds(m_tf);

   for(int z = 0; z < KZ_COUNT; z++)
     {
      if(InZoneMinute(z, minute))
        {
         //--- sessions that wrap midnight belong to the NY day they started on
         long key = nyDay;
         if(m_cfg.startMin[z] > EffectiveEnd(z) && minute < EffectiveEnd(z))
            key -= 86400;

         if(!m_current[z].valid || m_current[z].key != key)
           {
            if(m_current[z].valid)
               m_last[z] = m_current[z];
            m_current[z].valid     = true;
            m_current[z].key       = key;
            m_current[z].startTime = bar.time;
            m_current[z].high      = bar.high;
            m_current[z].low       = bar.low;
           }
         m_current[z].high    = MathMax(m_current[z].high, bar.high);
         m_current[z].low     = MathMin(m_current[z].low, bar.low);
         m_current[z].endTime = bar.time + (datetime)period;
         DrawSession(z, m_current[z], 0);
        }
      else
         if(m_current[z].valid)
           {
            //--- first bar after the session: it is complete and becomes a liquidity pool
            m_last[z] = m_current[z];
            m_current[z].Reset();
           }

      if(m_last[z].valid)
         DrawSession(z, m_last[z], extendTo);
     }
  }

//+------------------------------------------------------------------+
//| Most recently completed session of zone z.                        |
//+------------------------------------------------------------------+
bool CSessionManager::LastRange(const int z, SSessionRange &out) const
  {
   if(z < 0 || z >= KZ_COUNT || !m_last[z].valid)
      return(false);
   out = m_last[z];
   return(true);
  }

//+------------------------------------------------------------------+
//| Shade the session box; for completed sessions also extend its     |
//| high/low as dotted liquidity lines up to extendTo.                |
//+------------------------------------------------------------------+
void CSessionManager::DrawSession(const int z, const SSessionRange &rng, const datetime extendTo) const
  {
   if(!g_SMC_Draw || !rng.valid)
      return;
   string box = SMCKZ_PREFIX + "KZ_" + IntegerToString(z) + "_" + IntegerToString(rng.key);
   SMC_DrawRect(box, rng.startTime, rng.high, rng.endTime, rng.low, m_cfg.colors[z], true, true);
   if(extendTo > rng.endTime)
     {
      string nameH = SMCKZ_PREFIX + "KZLVL_H_" + IntegerToString(z);
      string nameL = SMCKZ_PREFIX + "KZLVL_L_" + IntegerToString(z);
      SMC_DrawTrend(nameH, rng.startTime, rng.high, extendTo, rng.high, clrSilver, STYLE_DOT, 1);
      SMC_DrawTrend(nameL, rng.startTime, rng.low, extendTo, rng.low, clrSilver, STYLE_DOT, 1);
      SMC_DrawText(nameH + "_T", extendTo, rng.high, m_names[z] + " H", clrSilver, ANCHOR_LEFT_LOWER, 7);
      SMC_DrawText(nameL + "_T", extendTo, rng.low, m_names[z] + " L", clrSilver, ANCHOR_LEFT_UPPER, 7);
     }
  }

#endif // SMCKZ_SESSIONS_MQH
