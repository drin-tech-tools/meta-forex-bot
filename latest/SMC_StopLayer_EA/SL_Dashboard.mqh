//+------------------------------------------------------------------+
//|                                                 SL_Dashboard.mqh |
//|  On-chart dark status panel (top-right), the "why is it not       |
//|  trading" skip counters and the HTF bias label.                   |
//|  Path: MQL5/Experts/SMC_StopLayer_EA/SL_Dashboard.mqh             |
//+------------------------------------------------------------------+
#ifndef SMCSL_DASHBOARD_MQH
#define SMCSL_DASHBOARD_MQH

#include "SL_Utils.mqh"

#define SL_DASH_MAX_LINES 30

//+------------------------------------------------------------------+
//| CSLSkipStats - today's skip counts per category + last reason.    |
//+------------------------------------------------------------------+
class CSLSkipStats
  {
private:
   int               m_count[SKIP_COUNT];
   long              m_day;
   string            m_last;
   datetime          m_lastTime;

public:
                     CSLSkipStats();
   void              Reset();
   void              Record(const ENUM_SL_SKIP cat, const string text, const datetime now);
   string            LastReason() const { return(m_last); }
   datetime          LastTime() const { return(m_lastTime); }
   int               Count(const ENUM_SL_SKIP cat) const { return((cat >= 0 && cat < SKIP_COUNT) ? m_count[(int)cat] : 0); }
   string            CategoryName(const ENUM_SL_SKIP cat) const;
   string            CountersText(const int part) const;
  };

CSLSkipStats::CSLSkipStats()
  {
   Reset();
  }

void CSLSkipStats::Reset()
  {
   ArrayInitialize(m_count, 0);
   m_day      = -1;
   m_last     = "-";
   m_lastTime = 0;
  }

//--- Counters restart every server day.
void CSLSkipStats::Record(const ENUM_SL_SKIP cat, const string text, const datetime now)
  {
   long day = (long)(now / 86400);
   if(day != m_day)
     {
      ArrayInitialize(m_count, 0);
      m_day = day;
     }
   if(cat >= 0 && cat < SKIP_COUNT)
      m_count[(int)cat]++;
   m_last     = text;
   m_lastTime = now;
  }

string CSLSkipStats::CategoryName(const ENUM_SL_SKIP cat) const
  {
   switch(cat)
     {
      case SKIP_SPREAD:   return("Spread");
      case SKIP_RISK_CAP: return("RiskCap");
      case SKIP_MARGIN:   return("Margin");
      case SKIP_FILTER:   return("Filter");
      case SKIP_HTF:      return("HTF");
      case SKIP_SESSION:  return("Session");
      case SKIP_DISTANCE: return("Distance");
      case SKIP_RANGE:    return("Range");
      case SKIP_LIMITS:   return("Limits");
      case SKIP_NEWS:     return("News");
      case SKIP_LEVEL:    return("Level");
      case SKIP_BROKER:   return("Broker");
      default:            return("?");
     }
  }

//--- Counters split over three short lines (part 0..2), four categories each.
string CSLSkipStats::CountersText(const int part) const
  {
   string s = "";
   for(int c = part * 4; c < part * 4 + 4 && c < SKIP_COUNT; c++)
     {
      if(s != "")
         s += "  ";
      s += CategoryName((ENUM_SL_SKIP)c) + " " + IntegerToString(m_count[c]);
     }
   return(s);
  }

//+------------------------------------------------------------------+
//| CSLDashboard - background rectangle plus one label per line.      |
//+------------------------------------------------------------------+
class CSLDashboard
  {
private:
   bool              m_enabled;
   int               m_x;
   int               m_y;
   int               m_lineHeight;
   int               m_width;
   int               m_fontSize;
   color             m_bg;
   color             m_text;
   string            m_lines[SL_DASH_MAX_LINES];
   color             m_colors[SL_DASH_MAX_LINES];
   int               m_count;

   string            LineName(const int i) const { return(SMCSL_DASH_PREFIX + "L" + IntegerToString(i)); }

public:
                     CSLDashboard();
   void              Init(const bool enabled, const int x, const int y, const int fontSize,
                          const color bg, const color text);
   void              Begin() { m_count = 0; }
   void              Add(const string text, const color clr = clrNONE);
   void              Render();
   void              DrawBias(const string text, const color clr);
   void              Destroy();
  };

CSLDashboard::CSLDashboard()
  {
   m_enabled    = true;
   m_x          = 10;
   m_y          = 20;
   m_fontSize   = 9;
   m_lineHeight = 17;
   m_width      = 360;
   m_bg         = C'18,18,24';
   m_text       = clrWhite;
   m_count      = 0;
  }

void CSLDashboard::Init(const bool enabled, const int x, const int y, const int fontSize,
                        const color bg, const color text)
  {
   m_enabled    = enabled;
   m_x          = x;
   m_y          = y;
   m_fontSize   = MathMax(6, fontSize);
   m_lineHeight = m_fontSize * 2 - 1;
   m_width      = m_fontSize * 42;
   m_bg         = bg;
   m_text       = text;
  }

//--- Queue one line (clrNONE = default text colour).
void CSLDashboard::Add(const string text, const color clr)
  {
   if(m_count >= SL_DASH_MAX_LINES)
      return;
   m_lines[m_count]  = text;
   m_colors[m_count] = (clr == clrNONE) ? m_text : clr;
   m_count++;
  }

//+------------------------------------------------------------------+
//| Draw the queued lines, anchored to the top-right corner.          |
//+------------------------------------------------------------------+
void CSLDashboard::Render()
  {
   if(!m_enabled)
      return;
   string bgName = SMCSL_DASH_PREFIX + "BG";
   if(ObjectFind(0, bgName) < 0 && !ObjectCreate(0, bgName, OBJ_RECTANGLE_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, bgName, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, bgName, OBJPROP_XDISTANCE, m_x + m_width);
   ObjectSetInteger(0, bgName, OBJPROP_YDISTANCE, m_y);
   ObjectSetInteger(0, bgName, OBJPROP_XSIZE, m_width);
   ObjectSetInteger(0, bgName, OBJPROP_YSIZE, m_count * m_lineHeight + 10);
   ObjectSetInteger(0, bgName, OBJPROP_BGCOLOR, m_bg);
   ObjectSetInteger(0, bgName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bgName, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, bgName, OBJPROP_BACK, false);
   ObjectSetInteger(0, bgName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bgName, OBJPROP_HIDDEN, true);

   for(int i = 0; i < SL_DASH_MAX_LINES; i++)
     {
      string name = LineName(i);
      if(i >= m_count)
        {
         if(ObjectFind(0, name) >= 0)
            ObjectDelete(0, name);
         continue;
        }
      if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
         continue;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x + m_width - 8);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, m_y + 5 + i * m_lineHeight);
      ObjectSetString(0, name, OBJPROP_TEXT, m_lines[i]);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, m_fontSize);
      ObjectSetInteger(0, name, OBJPROP_COLOR, m_colors[i]);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Large HTF bias label in the bottom-left corner.                   |
//+------------------------------------------------------------------+
void CSLDashboard::DrawBias(const string text, const color clr)
  {
   if(!m_enabled)
      return;
   string name = SMCSL_DASH_PREFIX + "BIAS";
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_LOWER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, 24);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, m_fontSize + 3);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void CSLDashboard::Destroy()
  {
   ObjectsDeleteAll(0, SMCSL_DASH_PREFIX);
  }

#endif // SMCSL_DASHBOARD_MQH
