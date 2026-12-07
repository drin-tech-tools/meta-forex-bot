//+------------------------------------------------------------------+
//|                                                  AB_Sessions.mqh |
//|  Sessions / kill zones in New York time converted to server time |
//|  (US DST aware), session high/low tracking, rollover and Friday   |
//|  safety windows.                                                  |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Sessions.mqh              |
//+------------------------------------------------------------------+
#ifndef SMCAB_SESSIONS_MQH
#define SMCAB_SESSIONS_MQH

#include "AB_Utils.mqh"

//--- Settings handed over from the EA inputs.
struct SABSessionConfig
  {
   bool              enabled[AB_KZ_COUNT];   // session allowed for new orders (when the filter is on)
   int               startMin[AB_KZ_COUNT];  // NY minutes after midnight
   int               endMin[AB_KZ_COUNT];    // NY minutes after midnight (0 = 24:00)
   color             colors[AB_KZ_COUNT];    // shading colour
   bool              drawShading;            // draw session boxes
   bool              useManualOffset;        // force the manual server offset (live too)
   int               manualOffsetHours;      // server GMT offset in standard (winter) time
   bool              serverFollowsUSDST;     // server adds +1h while the US is on DST (Pepperstone: yes)
  };

//+------------------------------------------------------------------+
//| CABSessions                                                       |
//+------------------------------------------------------------------+
class CABSessions
  {
private:
   SABSessionConfig  m_cfg;
   string            m_names[AB_KZ_COUNT];
   ENUM_TIMEFRAMES   m_tf;
   SABSessionRange   m_current[AB_KZ_COUNT];  // session in progress
   SABSessionRange   m_last[AB_KZ_COUNT];     // most recent completed session

   datetime          NthSundayUTC(const int year, const int month, const int n) const;
   int               EffectiveEnd(const int z) const;
   int               MeasuredOffsetSec() const;
   int               BaseOffsetSec() const;
   void              DrawSession(const int z, const SABSessionRange &rng) const;

public:
                     CABSessions();
   void              Init(const SABSessionConfig &cfg, const ENUM_TIMEFRAMES tf);
   void              Reset();

   //--- time conversion
   bool              IsUSDST(const datetime utc) const;
   int               OffsetForUTC(const datetime utc) const;
   datetime          ServerToUTC(const datetime server) const;
   datetime          ServerToNY(const datetime server) const;
   datetime          NYToServer(const datetime ny) const;
   int               CurrentServerOffsetHours() const;
   bool              UsingManualOffset() const;

   //--- sessions
   bool              InZoneMinute(const int z, const int nyMinute) const;
   int               ActiveZone(const datetime server, const bool enabledOnly) const;
   string            ZoneName(const int z) const;
   string            ZoneWindowText(const int z) const;
   bool              ZoneEnabled(const int z) const { return(z >= 0 && z < AB_KZ_COUNT && m_cfg.enabled[z]); }
   void              ProcessBar(const MqlRates &bar);
   bool              LastRange(const int z, SABSessionRange &out) const;
   bool              MostRecentRange(SABSessionRange &out, int &zone) const;

   //--- safety windows (server time)
   bool              InRolloverWindow(const datetime server, const int firstMinutes, const int lastMinutes) const;
   bool              FridayCutoff(const datetime server, const int cutoffHour) const;
  };

//+------------------------------------------------------------------+
CABSessions::CABSessions()
  {
   m_names[AB_KZ_ASIA]    = "Asia";
   m_names[AB_KZ_LONDON]  = "London";
   m_names[AB_KZ_NEWYORK] = "New York";
   m_tf = PERIOD_CURRENT;
   for(int z = 0; z < AB_KZ_COUNT; z++)
     {
      m_cfg.enabled[z]  = false;
      m_cfg.startMin[z] = 0;
      m_cfg.endMin[z]   = 0;
      m_cfg.colors[z]   = clrNONE;
     }
   m_cfg.drawShading        = false;
   m_cfg.useManualOffset    = false;
   m_cfg.manualOffsetHours  = 2;
   m_cfg.serverFollowsUSDST = true;
   Reset();
  }

//+------------------------------------------------------------------+
//| Store settings and clear tracked ranges.                          |
//+------------------------------------------------------------------+
void CABSessions::Init(const SABSessionConfig &cfg, const ENUM_TIMEFRAMES tf)
  {
   m_cfg = cfg;
   m_tf  = tf;
   Reset();
  }

//+------------------------------------------------------------------+
//| Forget all session ranges (called before a history rebuild).      |
//+------------------------------------------------------------------+
void CABSessions::Reset()
  {
   for(int z = 0; z < AB_KZ_COUNT; z++)
     {
      m_current[z].Reset();
      m_last[z].Reset();
     }
  }

//+------------------------------------------------------------------+
//| 00:00 UTC of the n-th Sunday of a month.                          |
//+------------------------------------------------------------------+
datetime CABSessions::NthSundayUTC(const int year, const int month, const int n) const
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
   int toSunday = (7 - chk.day_of_week) % 7;          // day_of_week: 0 = Sunday
   return(first + (datetime)((toSunday + 7 * (n - 1)) * 86400));
  }

//+------------------------------------------------------------------+
//| US daylight saving time: from the 2nd Sunday of March 07:00 UTC   |
//| to the 1st Sunday of November 06:00 UTC.                          |
//+------------------------------------------------------------------+
bool CABSessions::IsUSDST(const datetime utc) const
  {
   MqlDateTime dt;
   TimeToStruct(utc, dt);
   datetime start = NthSundayUTC(dt.year, 3, 2) + 7 * 3600;
   datetime end   = NthSundayUTC(dt.year, 11, 1) + 6 * 3600;
   return(utc >= start && utc < end);
  }

//+------------------------------------------------------------------+
//| Server minus GMT from the live clocks, rounded to 30 minutes.     |
//| Only meaningful outside the Strategy Tester.                      |
//+------------------------------------------------------------------+
int CABSessions::MeasuredOffsetSec() const
  {
   long diff = (long)TimeTradeServer() - (long)TimeGMT();
   return((int)(MathRound((double)diff / 1800.0) * 1800.0));
  }

//+------------------------------------------------------------------+
//| Server offset in standard (non-DST) time, in seconds.             |
//+------------------------------------------------------------------+
int CABSessions::BaseOffsetSec() const
  {
   if(UsingManualOffset())
      return(m_cfg.manualOffsetHours * 3600);
   int measured = MeasuredOffsetSec();
   //--- TimeGMT() is 0 until the terminal syncs; that difference is not an offset
   if(measured < -12 * 3600 || measured > 14 * 3600)
      return(m_cfg.manualOffsetHours * 3600);
   //--- a server that shifts with US DST is one hour ahead of its base right now
   if(m_cfg.serverFollowsUSDST && IsUSDST(TimeGMT()))
      measured -= 3600;
   return(measured);
  }

//+------------------------------------------------------------------+
//| TimeGMT() is not reliable in the Strategy Tester, so the tester   |
//| always uses the manual offset.                                    |
//+------------------------------------------------------------------+
bool CABSessions::UsingManualOffset() const
  {
   return(m_cfg.useManualOffset || AB_IsTester());
  }

//+------------------------------------------------------------------+
//| Server-minus-GMT offset (seconds) valid at a UTC moment.          |
//+------------------------------------------------------------------+
int CABSessions::OffsetForUTC(const datetime utc) const
  {
   int offset = BaseOffsetSec();
   if(m_cfg.serverFollowsUSDST && IsUSDST(utc))
      offset += 3600;
   return(offset);
  }

int CABSessions::CurrentServerOffsetHours() const
  {
   datetime utc = ServerToUTC(AB_ServerNow());
   return(OffsetForUTC(utc) / 3600);
  }

//+------------------------------------------------------------------+
//| Server time -> UTC (first guess with the base offset, then refine |
//| with the DST-aware offset).                                       |
//+------------------------------------------------------------------+
datetime CABSessions::ServerToUTC(const datetime server) const
  {
   datetime guess = server - (datetime)BaseOffsetSec();
   return(server - (datetime)OffsetForUTC(guess));
  }

//+------------------------------------------------------------------+
//| Server time -> New York local time (EST = UTC-5, EDT = UTC-4).    |
//+------------------------------------------------------------------+
datetime CABSessions::ServerToNY(const datetime server) const
  {
   datetime utc = ServerToUTC(server);
   int behindUTC = IsUSDST(utc) ? 4 * 3600 : 5 * 3600;
   return(utc - (datetime)behindUTC);
  }

//+------------------------------------------------------------------+
//| New York local time -> server time.                               |
//+------------------------------------------------------------------+
datetime CABSessions::NYToServer(const datetime ny) const
  {
   datetime utc = ny + 5 * 3600;          // assume EST first
   if(IsUSDST(utc))
      utc = ny + 4 * 3600;                // EDT
   return(utc + (datetime)OffsetForUTC(utc));
  }

//+------------------------------------------------------------------+
//| End minute with 00:00 treated as 24:00 when the start is > 0.     |
//+------------------------------------------------------------------+
int CABSessions::EffectiveEnd(const int z) const
  {
   int e = m_cfg.endMin[z];
   if(e == 0 && m_cfg.startMin[z] > 0)
      e = 1440;
   return(e);
  }

//+------------------------------------------------------------------+
//| Is a NY minute-of-day inside session z? Handles midnight wrap.    |
//+------------------------------------------------------------------+
bool CABSessions::InZoneMinute(const int z, const int nyMinute) const
  {
   int s = m_cfg.startMin[z];
   int e = EffectiveEnd(z);
   if(s == e)
      return(false);
   if(s < e)
      return(nyMinute >= s && nyMinute < e);
   return(nyMinute >= s || nyMinute < e);
  }

//+------------------------------------------------------------------+
//| Index of the session active at a server time, or -1.              |
//+------------------------------------------------------------------+
int CABSessions::ActiveZone(const datetime server, const bool enabledOnly) const
  {
   datetime ny = ServerToNY(server);
   int      m  = (int)((ny % 86400) / 60);
   for(int z = 0; z < AB_KZ_COUNT; z++)
     {
      if(enabledOnly && !m_cfg.enabled[z])
         continue;
      if(InZoneMinute(z, m))
         return(z);
     }
   return(-1);
  }

string CABSessions::ZoneName(const int z) const
  {
   if(z < 0 || z >= AB_KZ_COUNT)
      return("None");
   return(m_names[z]);
  }

string CABSessions::ZoneWindowText(const int z) const
  {
   if(z < 0 || z >= AB_KZ_COUNT)
      return("");
   return(AB_MinutesToText(m_cfg.startMin[z]) + "-" + AB_MinutesToText(m_cfg.endMin[z]) + " NY");
  }

//+------------------------------------------------------------------+
//| Feed one CLOSED bar: update the running high/low of every session |
//| (all three are tracked even when disabled, because SESSION_RANGE  |
//| levels use them).                                                 |
//+------------------------------------------------------------------+
void CABSessions::ProcessBar(const MqlRates &bar)
  {
   datetime ny     = ServerToNY(bar.time);
   int      minute = (int)((ny % 86400) / 60);
   long     nyDay  = (long)(ny - ny % 86400);
   int      period = PeriodSeconds(m_tf);

   for(int z = 0; z < AB_KZ_COUNT; z++)
     {
      if(InZoneMinute(z, minute))
        {
         //--- a session that wraps midnight belongs to the NY day it started on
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
         DrawSession(z, m_current[z]);
        }
      else
         if(m_current[z].valid)
           {
            //--- first bar after the session: it is complete
            m_last[z] = m_current[z];
            m_current[z].Reset();
           }
     }
  }

//+------------------------------------------------------------------+
//| Most recently completed session of zone z.                        |
//+------------------------------------------------------------------+
bool CABSessions::LastRange(const int z, SABSessionRange &out) const
  {
   if(z < 0 || z >= AB_KZ_COUNT || !m_last[z].valid)
      return(false);
   out = m_last[z];
   return(true);
  }

//+------------------------------------------------------------------+
//| The completed session (any of the three) that ended last.         |
//+------------------------------------------------------------------+
bool CABSessions::MostRecentRange(SABSessionRange &out, int &zone) const
  {
   zone = -1;
   for(int z = 0; z < AB_KZ_COUNT; z++)
     {
      if(!m_last[z].valid)
         continue;
      if(zone < 0 || m_last[z].endTime > m_last[zone].endTime)
         zone = z;
     }
   if(zone < 0)
      return(false);
   out = m_last[zone];
   return(true);
  }

//+------------------------------------------------------------------+
//| First / last N minutes of the server trading day. Spreads widen   |
//| around the daily rollover (server midnight = 17:00 New York).     |
//+------------------------------------------------------------------+
bool CABSessions::InRolloverWindow(const datetime server, const int firstMinutes, const int lastMinutes) const
  {
   int minute = (int)((server % 86400) / 60);
   if(firstMinutes > 0 && minute < firstMinutes)
      return(true);
   if(lastMinutes > 0 && minute >= 1440 - lastMinutes)
      return(true);
   return(false);
  }

//+------------------------------------------------------------------+
//| Friday from cutoffHour (server time) and the whole weekend.       |
//+------------------------------------------------------------------+
bool CABSessions::FridayCutoff(const datetime server, const int cutoffHour) const
  {
   MqlDateTime dt;
   TimeToStruct(server, dt);
   if(dt.day_of_week == 6)
      return(true);
   return(dt.day_of_week == 5 && dt.hour >= cutoffHour);
  }

//+------------------------------------------------------------------+
//| Shade a session box.                                              |
//+------------------------------------------------------------------+
void CABSessions::DrawSession(const int z, const SABSessionRange &rng) const
  {
   if(!g_AB_Draw || !m_cfg.drawShading || !rng.valid)
      return;
   string box = SMCAB_PREFIX + "KZ_" + IntegerToString(z) + "_" + IntegerToString(rng.key);
   AB_DrawRect(box, rng.startTime, rng.high, rng.endTime, rng.low, m_cfg.colors[z], true, true);
  }

#endif // SMCAB_SESSIONS_MQH
