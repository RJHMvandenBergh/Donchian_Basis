//+------------------------------------------------------------------+
//| Donchian_Basis.mq5 - standaard Donchian-breakout, long en/of short|
//| Geen stoploss, take profit, filters of trailing.                 |
//+------------------------------------------------------------------+
#property version "1.10"
#include <Trade\Trade.mqh>

input group "Donchian"
input int    EntryLength = 20;      // EntryLength: uitbraak van de vorige N bars
input int    ExitLength  = 10;      // ExitLength: exit op de vorige N bars

input group "Handel"
input bool   TradeLong   = true;    // TradeLong
input bool   TradeShort  = false;   // TradeShort
input double Lots        = 0.10;    // Vaste lotgrootte
input long   MagicNumber = 260002;  // Magic number

CTrade   trade;
datetime lastBar   = 0;
int      pendEntry = 0;      // +1 = long openen, -1 = short openen
bool     pendExit  = false;

//+------------------------------------------------------------------+
int OnInit()
  {
   if(EntryLength < 1 || ExitLength < 1 || Lots <= 0)
      return INIT_PARAMETERS_INCORRECT;
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetTypeFillingBySymbol(_Symbol);
   lastBar   = 0;
   pendEntry = 0;
   pendExit  = false;
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
ulong OwnPosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         return ticket;
     }
   return 0;
  }

//+------------------------------------------------------------------+
//| Kanalen beginnen bij shift 2: de bars voor de signaalbar.        |
//+------------------------------------------------------------------+
bool CloseAbove(int length)
  {
   if(Bars(_Symbol, _Period) < length + 2)
      return false;
   int i = iHighest(_Symbol, _Period, MODE_HIGH, length, 2);
   return i >= 0 && iClose(_Symbol, _Period, 1) > iHigh(_Symbol, _Period, i);
  }

bool CloseBelow(int length)
  {
   if(Bars(_Symbol, _Period) < length + 2)
      return false;
   int i = iLowest(_Symbol, _Period, MODE_LOW, length, 2);
   return i >= 0 && iClose(_Symbol, _Period, 1) < iLow(_Symbol, _Period, i);
  }

//+------------------------------------------------------------------+
//| Beoordeelt de laatst afgesloten bar (shift 1).                   |
//| Een open positie wordt altijd beheerd, ook als die richting uit  |
//| staat.                                                           |
//+------------------------------------------------------------------+
void CheckSignal()
  {
   if(OwnPosition() > 0)
     {
      bool isLong = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      pendExit = pendExit || (isLong ? CloseBelow(ExitLength) : CloseAbove(ExitLength));
      if(!pendExit)
         return;              // positie blijft staan, geen nieuwe entry
     }
   if(TradeLong && CloseAbove(EntryLength))
      pendEntry = 1;
   else
      if(TradeShort && CloseBelow(EntryLength))
         pendEntry = -1;
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   datetime bar = iTime(_Symbol, _Period, 0);
   if(bar == 0)
      return;
   if(lastBar == 0)          // na het starten wachten op de volgende bar-open
     {
      lastBar = bar;
      return;
     }
   if(bar != lastBar)
     {
      lastBar   = bar;
      pendEntry = 0;         // een niet uitgevoerde entry vervalt na zijn bar
      CheckSignal();
     }

   // Geweigerde orders (bijv. markt gesloten) worden op volgende ticks herhaald.
   if(pendExit)
     {
      ulong ticket = OwnPosition();
      if(ticket > 0 && !(trade.PositionClose(ticket) && trade.ResultRetcode() == TRADE_RETCODE_DONE))
         return;             // eerst sluiten, dan pas eventueel draaien
      pendExit = false;
     }
   if(pendEntry != 0)
     {
      if(OwnPosition() > 0)
         pendEntry = 0;
      else
        {
         bool sent = (pendEntry > 0) ? trade.Buy(Lots, _Symbol) : trade.Sell(Lots, _Symbol);
         if(sent && trade.ResultRetcode() == TRADE_RETCODE_DONE)
            pendEntry = 0;
        }
     }
  }
//+------------------------------------------------------------------+
