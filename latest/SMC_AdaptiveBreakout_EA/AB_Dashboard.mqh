//+------------------------------------------------------------------+
//|                                                 AB_Dashboard.mqh |
//|  Top-right dark panel and the per-reason skip counters.           |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_Dashboard.mqh      |
//+------------------------------------------------------------------+
#ifndef SMCAB_DASHBOARD_MQH
#define SMCAB_DASHBOARD_MQH

#include "AB_Utils.mqh"

#define AB_DASH_MAX_LINES 48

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

//--- Rectangle labels have no alpha. This darkens the panel instead.
color AB_DashBlend(const color c, const int towardBlackPct)
  {
   int p = towardBlackPct;
   if(p < 0) p = 0;
   if(p > 100) p = 100;
   int r = (int)(c & 0xFF) * (100 - p) / 100;
   int g = (int)((c >> 8) & 0xFF) * (100 - p) / 100;
   int b = (int)((c >> 16) & 0xFF) * (100 - p) / 100;
   return((color)(r | (g << 8) | (b << 16)));
  }

//+------------------------------------------------------------------+
//| CABDashboard                                                      |
//|  Pixel panel anchored to the top-left corner so a drag is a      |
//|  plain change of XDISTANCE / YDISTANCE. The title bar is the     |
//|  drag handle. [–] collapses, [□] expands, [⟲] returns to the     |
//|  top-right. Position is stored in global variables.              |
//+------------------------------------------------------------------+
class CABDashboard
  {
private:
   bool              m_enabled;
   int               m_x;
   int               m_y;
   int               m_lineHeight;
   int               m_width;
   int               m_titleH;
   int               m_fontSize;
   int               m_transparency;
   color             m_bg;
   color             m_text;
   string            m_lines[AB_DASH_MAX_LINES];
   color             m_colors[AB_DASH_MAX_LINES];
   int               m_count;
   bool              m_collapsed;
   bool              m_dragging;
   bool              m_pressed;
   bool              m_scrollWas;
   bool              m_havePlace;
   int               m_pressX;
   int               m_pressY;
   int               m_dragX;
   int               m_dragY;
   int               m_pressBtn;
   int               m_btnX[3];
   string            m_symbol;
   ulong             m_magic;
   string            LineName(const int i) const { return(SMCAB_DASH_PREFIX + "L" + IntegerToString(i)); }
   string            GV(const string field) const;
   void              Save() const;
   void              Load();
   void              Clamp();
   int               PanelHeight() const;
   bool              HitTitle(const int x, const int y) const;
   int               HitButton(const int x, const int y) const;
   void              ApplyButton(const int btn);

public:
                     CABDashboard();
   void              Init(const bool enabled, const int fontSize, const color bg, const color text,
                          const string symbol, const ulong magic, const int transparency);
   void              Begin() { m_count = 0; }
   void              Add(const string text, const color clr = clrNONE);
   void              Render();
   void              DrawBias(const string text, const color clr);
   void              OnMouse(const int x, const int y, const int flags);
   void              OnChartChange();
   void              Destroy();
  };

CABDashboard::CABDashboard()
  {
   m_enabled      = true;
   m_x            = 8;
   m_y            = 18;
   m_fontSize     = 8;
   m_lineHeight   = 15;
   m_titleH       = 22;
   m_width        = 520;
   m_transparency = 0;
   m_bg           = C'18,18,24';
   m_text         = clrWhite;
   m_count        = 0;
   m_collapsed    = false;
   m_dragging     = false;
   m_pressed      = false;
   m_scrollWas    = true;
   m_havePlace    = false;
   m_pressX       = 0;
   m_pressY       = 0;
   m_dragX        = 0;
   m_dragY        = 0;
   m_pressBtn     = 0;
   m_symbol       = _Symbol;
   m_magic        = 0;
   m_btnX[0] = 0;
   m_btnX[1] = 0;
   m_btnX[2] = 0;
  }

string CABDashboard::GV(const string field) const
  {
   return(SMCAB_PREFIX + IntegerToString((long)m_magic) + "_" + m_symbol + "_D" + field);
  }

void CABDashboard::Save() const
  {
   if(m_magic == 0)
      return;
   GlobalVariableSet(GV("X"), (double)m_x);
   GlobalVariableSet(GV("Y"), (double)m_y);
   GlobalVariableSet(GV("C"), m_collapsed ? 1.0 : 0.0);
  }

void CABDashboard::Load()
  {
   m_havePlace = false;
   if(m_magic == 0)
      return;
   if(GlobalVariableCheck(GV("X")) && GlobalVariableCheck(GV("Y")))
     {
      m_x = (int)GlobalVariableGet(GV("X"));
      m_y = (int)GlobalVariableGet(GV("Y"));
      m_havePlace = true;
     }
   if(GlobalVariableCheck(GV("C")))
      m_collapsed = (GlobalVariableGet(GV("C")) > 0.5);
  }

int CABDashboard::PanelHeight() const
  {
   int body = (m_collapsed || m_count <= 1) ? 0 : (m_count - 1) * m_lineHeight;
   return(m_titleH + body + 8);
  }

void CABDashboard::Clamp()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   int ph = PanelHeight();
   if(cw > 80)
     {
      if(m_x < 0)
         m_x = 0;
      if(m_x > cw - 48)
         m_x = cw - 48;
     }
   if(ch > 40)
     {
      if(m_y < 0)
         m_y = 0;
      if(m_y > ch - 24)
         m_y = ch - 24;
     }
   if(ph < 0)
      ph = 0;
  }

void CABDashboard::Init(const bool enabled, const int fontSize, const color bg, const color text,
                        const string symbol, const ulong magic, const int transparency)
  {
   m_enabled      = enabled;
   m_fontSize     = MathMax(7, fontSize);
   m_lineHeight   = m_fontSize + 7;
   m_titleH       = m_lineHeight + 6;
   m_width        = m_fontSize * 64;
   m_bg           = bg;
   m_text         = text;
   m_transparency = transparency;
   m_symbol       = symbol;
   m_magic        = magic;
   Load();
   if(!m_havePlace)
     {
      int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      m_x = (cw > m_width + 16) ? cw - m_width - 8 : 8;
      m_y = 18;
     }
   Clamp();
  }

void CABDashboard::Add(const string text, const color clr)
  {
   if(m_count >= AB_DASH_MAX_LINES)
      return;
   m_lines[m_count]  = text;
   m_colors[m_count] = (clr == clrNONE) ? m_text : clr;
   m_count++;
  }

bool CABDashboard::HitTitle(const int x, const int y) const
  {
   return(x >= m_x && x <= m_x + m_width && y >= m_y && y <= m_y + m_titleH);
  }

int CABDashboard::HitButton(const int x, const int y) const
  {
   if(y < m_y + 1 || y > m_y + m_titleH - 1)
      return(0);
   for(int i = 0; i < 3; i++)
     {
      if(x >= m_btnX[i] && x <= m_btnX[i] + 26)
         return(i + 1);
     }
   return(0);
  }

void CABDashboard::ApplyButton(const int btn)
  {
   if(btn == 1)
      m_collapsed = true;
   else
      if(btn == 2)
         m_collapsed = false;
      else
         if(btn == 3)
           {
            int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
            m_x = (cw > m_width + 16) ? cw - m_width - 8 : 8;
            m_y = 18;
            m_collapsed = false;
           }
   Clamp();
   Save();
   Render();
   ChartRedraw();
  }

void CABDashboard::Render()
  {
   if(!m_enabled)
      return;
   if(!m_havePlace)
     {
      int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      if(cw > m_width + 16)
         m_x = cw - m_width - 8;
      m_havePlace = true;
     }
   Clamp();
   color bg = AB_DashBlend(m_bg, m_transparency);
   string bgName = SMCAB_DASH_PREFIX + "BG";
   if(ObjectFind(0, bgName) < 0 && !ObjectCreate(0, bgName, OBJ_RECTANGLE_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, bgName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bgName, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, bgName, OBJPROP_XDISTANCE, m_x);
   ObjectSetInteger(0, bgName, OBJPROP_YDISTANCE, m_y);
   ObjectSetInteger(0, bgName, OBJPROP_XSIZE, m_width);
   ObjectSetInteger(0, bgName, OBJPROP_YSIZE, PanelHeight());
   ObjectSetInteger(0, bgName, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, bgName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bgName, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, bgName, OBJPROP_BACK, false);
   ObjectSetInteger(0, bgName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bgName, OBJPROP_HIDDEN, true);

   string title = SMCAB_DASH_PREFIX + "TITLE";
   if(ObjectFind(0, title) < 0 && !ObjectCreate(0, title, OBJ_RECTANGLE_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, title, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, title, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, title, OBJPROP_XDISTANCE, m_x);
   ObjectSetInteger(0, title, OBJPROP_YDISTANCE, m_y);
   ObjectSetInteger(0, title, OBJPROP_XSIZE, m_width);
   ObjectSetInteger(0, title, OBJPROP_YSIZE, m_titleH);
   ObjectSetInteger(0, title, OBJPROP_BGCOLOR, AB_DashBlend(C'32,36,48', m_transparency));
   ObjectSetInteger(0, title, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, title, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, title, OBJPROP_BACK, false);
   ObjectSetInteger(0, title, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, title, OBJPROP_HIDDEN, true);

   string cap[3] = {"-", "[]", "Rst"};
   for(int b = 0; b < 3; b++)
     {
      m_btnX[b] = m_x + m_width - 36 - (2 - b) * 28;
      string bn = SMCAB_DASH_PREFIX + "BTN" + IntegerToString(b);
      if(ObjectFind(0, bn) < 0 && !ObjectCreate(0, bn, OBJ_LABEL, 0, 0, 0))
         continue;
      ObjectSetInteger(0, bn, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bn, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, bn, OBJPROP_XDISTANCE, m_btnX[b]);
      ObjectSetInteger(0, bn, OBJPROP_YDISTANCE, m_y + 3);
      ObjectSetString(0, bn, OBJPROP_TEXT, cap[b]);
      ObjectSetString(0, bn, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, bn, OBJPROP_FONTSIZE, m_fontSize);
      ObjectSetInteger(0, bn, OBJPROP_COLOR, clrGold);
      ObjectSetInteger(0, bn, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bn, OBJPROP_HIDDEN, true);
     }

   int shown = m_collapsed ? 1 : m_count;
   for(int i = 0; i < AB_DASH_MAX_LINES; i++)
     {
      string name = LineName(i);
      if(i >= shown)
        {
         if(ObjectFind(0, name) >= 0)
            ObjectDelete(0, name);
         continue;
        }
      if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
         continue;
      int y = (i == 0) ? m_y + 3 : m_y + m_titleH + 2 + (i - 1) * m_lineHeight;
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x + 6);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
      ObjectSetString(0, name, OBJPROP_TEXT, m_lines[i]);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, m_fontSize);
      ObjectSetInteger(0, name, OBJPROP_COLOR, (i == 0 ? clrGold : m_colors[i]));
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
  }

void CABDashboard::OnMouse(const int x, const int y, const int flags)
  {
   if(!m_enabled)
      return;
   bool left = ((flags & 1) == 1);
   if(left && !m_pressed)
     {
      m_pressed = true;
      m_pressX = x;
      m_pressY = y;
      m_pressBtn = HitButton(x, y);
      if(m_pressBtn == 0 && HitTitle(x, y))
        {
         m_dragging = true;
         m_dragX = x;
         m_dragY = y;
         m_scrollWas = ((int)ChartGetInteger(0, CHART_MOUSE_SCROLL) != 0);
         ChartSetInteger(0, CHART_MOUSE_SCROLL, false);
        }
      return;
     }
   if(left && m_dragging)
     {
      m_x += x - m_dragX;
      m_y += y - m_dragY;
      m_dragX = x;
      m_dragY = y;
      Clamp();
      Render();
      ChartRedraw();
      return;
     }
   if(!left && m_pressed)
     {
      if(m_pressBtn != 0 && HitButton(x, y) == m_pressBtn &&
         MathAbs(x - m_pressX) < 5 && MathAbs(y - m_pressY) < 5)
         ApplyButton(m_pressBtn);
      if(m_dragging)
        {
         ChartSetInteger(0, CHART_MOUSE_SCROLL, m_scrollWas);
         Save();
        }
      m_dragging = false;
      m_pressed = false;
      m_pressBtn = 0;
     }
  }

void CABDashboard::OnChartChange()
  {
   if(!m_enabled)
      return;
   Clamp();
   Render();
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
