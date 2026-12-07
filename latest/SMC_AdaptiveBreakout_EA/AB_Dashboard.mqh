//+------------------------------------------------------------------+
//|                                                 AB_Dashboard.mqh |
//|  Top-right dark panel and the per-reason skip counters.           |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Dashboard.mqh      |
//+------------------------------------------------------------------+
#ifndef SMCAB_DASHBOARD_MQH
#define SMCAB_DASHBOARD_MQH

#include "AB_Utils.mqh"

#define AB_DASH_MAX_LINES 32

//+------------------------------------------------------------------+
//| Today's skip counts. Reset when the server day changes.           |
//+------------------------------------------------------------------+
class CABSkipStats
  {
private:
   int               m_count[AB_SKIP_COUNT];
   long              m_day;
   string            m_last;

public:
                     CABSkipStats();
   void              Reset();
   void              Record(const ENUM_AB_SKIP cat, const string text, const datetime now);
   string            LastReason() const { return(m_last); }
   string            CategoryName(const ENUM_AB_SKIP cat) const;
   string            CountersText(const int part) const;
  };

CABSkipStats::CABSkipStats()
  {
   Reset();
  }

void CABSkipStats::Reset()
  {
   ArrayInitialize(m_count, 0);
   m_day  = -1;
   m_last = "-";
  }

void CABSkipStats::Record(const ENUM_AB_SKIP cat, const string text, const datetime now)
  {
   long day = (long)(now / 86400);
   if(day != m_day)
     {
      ArrayInitialize(m_count, 0);
      m_day = day;
     }
   if(cat >= 0 && cat < AB_SKIP_COUNT)
      m_count[(int)cat]++;
   m_last = text;
  }

string CABSkipStats::CategoryName(const ENUM_AB_SKIP cat) const
  {
   switch(cat)
     {
      case AB_SKIP_SPREAD:  return("Spread");
      case AB_SKIP_RISK:    return("Risk");
      case AB_SKIP_MARGIN:  return("Margin");
      case AB_SKIP_BIAS:    return("Bias");
      case AB_SKIP_SESSION: return("Session");
      case AB_SKIP_RANGE:   return("Range");
      case AB_SKIP_LIMITS:  return("Limits");
      case AB_SKIP_NEWS:    return("News");
      case AB_SKIP_LEVEL:   return("Level");
      case AB_SKIP_RSI:     return("RSI");
      case AB_SKIP_FILTER:  return("Filter");
      case AB_SKIP_BROKER:  return("Broker");
      default:              return("?");
     }
  }

string CABSkipStats::CountersText(const int part) const
  {
   string s = "";
   for(int c = part * 4; c < part * 4 + 4 && c < AB_SKIP_COUNT; c++)
     {
      if(s != "")
         s += "  ";
      s += CategoryName((ENUM_AB_SKIP)c) + " " + IntegerToString(m_count[c]);
     }
   return(s);
  }

//+------------------------------------------------------------------+
//| CABDashboard                                                      |
//+------------------------------------------------------------------+
class CABDashboard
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
   string            m_lines[AB_DASH_MAX_LINES];
   color             m_colors[AB_DASH_MAX_LINES];
   int               m_count;
   string            LineName(const int i) const { return(SMCAB_DASH_PREFIX + "L" + IntegerToString(i)); }

public:
                     CABDashboard();
   void              Init(const bool enabled, const int fontSize, const color bg, const color text);
   void              Begin() { m_count = 0; }
   void              Add(const string text, const color clr = clrNONE);
   void              Render();
   void              DrawBias(const string text, const color clr);
   void              Destroy();
  };

CABDashboard::CABDashboard()
  {
   m_enabled    = true;
   m_x          = 8;
   m_y          = 18;
   m_fontSize   = 8;
   m_lineHeight = 15;
   m_width      = 460;
   m_bg         = C'18,18,24';
   m_text       = clrWhite;
   m_count      = 0;
  }

void CABDashboard::Init(const bool enabled, const int fontSize, const color bg, const color text)
  {
   m_enabled    = enabled;
   m_fontSize   = MathMax(7, fontSize);
   m_lineHeight = m_fontSize + 7;
   m_width      = m_fontSize * 52;
   m_bg         = bg;
   m_text       = text;
  }

void CABDashboard::Add(const string text, const color clr)
  {
   if(m_count >= AB_DASH_MAX_LINES)
      return;
   m_lines[m_count]  = text;
   m_colors[m_count] = (clr == clrNONE) ? m_text : clr;
   m_count++;
  }

void CABDashboard::Render()
  {
   if(!m_enabled)
      return;
   string bgName = SMCAB_DASH_PREFIX + "BG";
   if(ObjectFind(0, bgName) < 0 && !ObjectCreate(0, bgName, OBJ_RECTANGLE_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, bgName, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, bgName, OBJPROP_XDISTANCE, m_x + m_width);
   ObjectSetInteger(0, bgName, OBJPROP_YDISTANCE, m_y);
   ObjectSetInteger(0, bgName, OBJPROP_XSIZE, m_width);
   ObjectSetInteger(0, bgName, OBJPROP_YSIZE, m_count * m_lineHeight + 8);
   ObjectSetInteger(0, bgName, OBJPROP_BGCOLOR, m_bg);
   ObjectSetInteger(0, bgName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bgName, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, bgName, OBJPROP_BACK, false);
   ObjectSetInteger(0, bgName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bgName, OBJPROP_HIDDEN, true);

   for(int i = 0; i < AB_DASH_MAX_LINES; i++)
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
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x + m_width - 6);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, m_y + 4 + i * m_lineHeight);
      ObjectSetString(0, name, OBJPROP_TEXT, m_lines[i]);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, m_fontSize);
      ObjectSetInteger(0, name, OBJPROP_COLOR, m_colors[i]);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
  }

void CABDashboard::DrawBias(const string text, const color clr)
  {
   if(!m_enabled)
      return;
   string name = SMCAB_DASH_PREFIX + "BIAS";
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_LOWER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 10);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, 20);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, m_fontSize + 2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void CABDashboard::Destroy()
  {
   ObjectsDeleteAll(0, SMCAB_DASH_PREFIX);
  }

#endif // SMCAB_DASHBOARD_MQH
