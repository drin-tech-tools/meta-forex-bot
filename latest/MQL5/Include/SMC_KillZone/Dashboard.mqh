//+------------------------------------------------------------------+
//|                                                    Dashboard.mqh |
//|  On-chart status panel (top-right corner).                        |
//|  Install path: MQL5/Include/SMC_KillZone/Dashboard.mqh            |
//+------------------------------------------------------------------+
#ifndef SMCKZ_DASHBOARD_MQH
#define SMCKZ_DASHBOARD_MQH

#include <SMC_KillZone/Common.mqh>

#define DASH_MAX_LINES 16

//+------------------------------------------------------------------+
//| CDashboard - a background rectangle plus one label per line.      |
//+------------------------------------------------------------------+
class CDashboard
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
   string            m_lines[DASH_MAX_LINES];
   color             m_colors[DASH_MAX_LINES];
   int               m_count;

   string            LineName(const int i) const { return(SMCKZ_DASH_PREFIX + "L" + IntegerToString(i)); }

public:
                     CDashboard();
   void              Init(const bool enabled, const int x, const int y, const int fontSize,
                          const color bg, const color text);
   void              Begin();
   void              Add(const string text, const color clr = clrNONE);
   void              Render();
   void              Destroy();
  };

//+------------------------------------------------------------------+
CDashboard::CDashboard()
  {
   m_enabled    = true;
   m_x          = 10;
   m_y          = 20;
   m_fontSize   = 9;
   m_lineHeight = 16;
   m_width      = 330;
   m_bg         = clrBlack;
   m_text       = clrWhite;
   m_count      = 0;
  }

void CDashboard::Init(const bool enabled, const int x, const int y, const int fontSize,
                      const color bg, const color text)
  {
   m_enabled    = enabled;
   m_x          = x;
   m_y          = y;
   m_fontSize   = MathMax(6, fontSize);
   m_lineHeight = m_fontSize * 2 - 1;
   m_width      = m_fontSize * 38;
   m_bg         = bg;
   m_text       = text;
  }

//--- Start a new frame.
void CDashboard::Begin()
  {
   m_count = 0;
  }

//--- Queue one line (clrNONE = default text colour).
void CDashboard::Add(const string text, const color clr)
  {
   if(m_count >= DASH_MAX_LINES)
      return;
   m_lines[m_count]  = text;
   m_colors[m_count] = (clr == clrNONE) ? m_text : clr;
   m_count++;
  }

//+------------------------------------------------------------------+
//| Draw the queued lines. Objects are anchored to the top-right      |
//| corner so the panel stays put when the chart is resized.          |
//+------------------------------------------------------------------+
void CDashboard::Render()
  {
   if(!m_enabled || !g_SMC_Draw)
      return;
   string bgName = SMCKZ_DASH_PREFIX + "BG";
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

   for(int i = 0; i < DASH_MAX_LINES; i++)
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

void CDashboard::Destroy()
  {
   ObjectsDeleteAll(0, SMCKZ_DASH_PREFIX);
  }

#endif // SMCKZ_DASHBOARD_MQH
