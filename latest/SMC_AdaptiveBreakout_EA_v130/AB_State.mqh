//+------------------------------------------------------------------+
//|                                                     AB_State.mqh |
//|  GlobalVariable persistence so a restart resumes the same signal  |
//|  instead of placing a second ladder. Orders and positions remain  |
//|  the source of truth; this stores what the comment cannot.        |
//|  Path: MQL5/Experts/SMC_AdaptiveBreakout_EA/AB_State.mqh          |
//+------------------------------------------------------------------+
#ifndef SMCAB_STATE_MQH
#define SMCAB_STATE_MQH

#include "AB_Utils.mqh"

//--- "SMCAB_<magic>_<symbol>_S0012B_ARM". Names stay well under 63 chars.
string AB_StateName(const ulong magic, const string symbol, const long id, const int dir, const string field)
  {
   string sym = symbol;
   string name = SMCAB_PREFIX + IntegerToString((long)magic) + "_" + sym + "_S" +
                 IntegerToString(id, 4, '0') + (dir > 0 ? "B" : "S") + "_" + field;
   if(StringLen(name) <= 63)
      return(name);
   sym = StringSubstr(sym, 0, 8);
   return(SMCAB_PREFIX + IntegerToString((long)magic) + "_" + sym + "_S" +
          IntegerToString(id, 4, '0') + (dir > 0 ? "B" : "S") + "_" + field);
  }

string AB_NextIdName(const ulong magic, const string symbol)
  {
   return(SMCAB_PREFIX + IntegerToString((long)magic) + "_" + symbol + "_NEXTID");
  }

void AB_SaveNextId(const ulong magic, const string symbol, const long id)
  {
   GlobalVariableSet(AB_NextIdName(magic, symbol), (double)id);
  }

long AB_LoadNextId(const ulong magic, const string symbol)
  {
   string name = AB_NextIdName(magic, symbol);
   if(!GlobalVariableCheck(name))
      return(1);
   long id = (long)GlobalVariableGet(name);
   return(id > 0 ? id : 1);
  }

//--- Persist the fields a comment cannot carry. Live orders rebuild the prices.
void AB_SaveLeg(const ulong magic, const string symbol, const SABLeg &leg)
  {
   if(leg.id <= 0 || leg.dir == 0)
      return;
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "ST"),  (double)leg.state);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "LV"),  leg.level);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "AN"),  leg.anchor);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "L1"),  leg.l1Entry);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "SL"),  leg.sl);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "R"),   leg.R);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "CSL"), leg.curSL);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "EX"),  leg.extreme);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "EXB"), (double)leg.extremeBar);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "RR"),  (double)leg.rearms);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "RD"),  leg.reduced ? 1.0 : 0.0);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "BE"),  leg.beDone ? 1.0 : 0.0);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "ARM"), (double)leg.armedAt);
   GlobalVariableSet(AB_StateName(magic, symbol, leg.id, leg.dir, "FIL"), (double)leg.filledAt);
  }

bool AB_LoadField(const ulong magic, const string symbol, const long id, const int dir,
                  const string field, double &value)
  {
   string name = AB_StateName(magic, symbol, id, dir, field);
   if(!GlobalVariableCheck(name))
      return(false);
   value = GlobalVariableGet(name);
   return(true);
  }

//--- Overlay saved fields onto a leg that was rebuilt from its orders.
void AB_LoadLeg(const ulong magic, const string symbol, SABLeg &leg)
  {
   double v = 0.0;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "ST", v))
     {
      int st = (int)v;
      if(st >= 0 && st <= (int)AB_LEG_CANCELLED)
         leg.state = (ENUM_AB_LEG_STATE)st;
     }
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "LV", v))  leg.level = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "AN", v))  leg.anchor = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "L1", v) && v > 0.0) leg.l1Entry = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "SL", v) && v > 0.0) leg.sl = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "R", v) && v > 0.0)  leg.R = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "CSL", v)) leg.curSL = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "EX", v))  leg.extreme = v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "EXB", v) && v > 0.0) leg.extremeBar = (datetime)v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "RR", v))  leg.rearms = (int)v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "RD", v))  leg.reduced = (v > 0.5);
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "BE", v))  leg.beDone = (v > 0.5);
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "ARM", v)) leg.armedAt = (datetime)v;
   if(AB_LoadField(magic, symbol, leg.id, leg.dir, "FIL", v)) leg.filledAt = (datetime)v;
  }

//--- Remove one leg's variables (after it is closed and no longer needed).
void AB_DeleteLegState(const ulong magic, const string symbol, const long id, const int dir)
  {
   string fields[14] = {"ST", "LV", "AN", "L1", "SL", "R", "CSL", "EX", "EXB", "RR", "RD", "BE", "ARM", "FIL"};
   for(int i = 0; i < 14; i++)
     {
      string name = AB_StateName(magic, symbol, id, dir, fields[i]);
      if(GlobalVariableCheck(name))
         GlobalVariableDel(name);
     }
  }

#endif // SMCAB_STATE_MQH
