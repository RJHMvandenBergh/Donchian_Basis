//+------------------------------------------------------------------+
//| Donchian_Basis.mq5 - standaard Donchian-breakout, long en/of short|
//| Vaste stoploss op het exit-kanaal. Optioneel chandelier stop.    |
//+------------------------------------------------------------------+
#property version "1.71"
#include <Trade\Trade.mqh>

input group "Donchian"
input int    EntryLength = 20;      // EntryLength: uitbraak van de vorige N bars
input int    ExitLength  = 10;      // ExitLength: exit op de vorige N bars
input bool   CheckOnTickLevel = true; // CheckOnTickLevel: elke tick (false = op bar-slot)
input bool   UseDonchianExit  = true; // UseDonchianExit: false = alleen chandelier als exit

enum ENUM_CH_MODE
  {
   CH_FIXED = 0,   // Vaste ATR-factor
   CH_AUTO  = 1    // Auto: start op de Donchian-exit
  };

input group "Chandelier stop"
input bool         UseChandelier    = false;    // UseChandelier
input int          ChandelierPeriod = 14;       // ChandelierPeriod: ATR-periode
input ENUM_CH_MODE ChandelierMode   = CH_AUTO;  // ChandelierMode
input double       ChandelierFactor = 3.0;      // ChandelierFactor: ATR-factor (niet bij auto)
input double       ChandelierMinStep = 0.10;    // ChandelierMinStep: SL pas wijzigen vanaf x ATR (0 = altijd)

enum ENUM_RISK_MODE
  {
   RISK_FIXED_LOTS = 0,  // 1. Vaste lotgrootte
   RISK_PCT_SL     = 1,  // 2. Max % balans/vermogen (op de stoploss)
   RISK_PCT_ATR    = 2   // 3. Max % balans/vermogen (op ATR, portfolio)
  };

input group "Positiegrootte"
input ENUM_RISK_MODE RiskMode    = RISK_FIXED_LOTS; // RiskMode
input double         Lots        = 0.10;            // Lots: alleen bij modus 1
input double         RiskPercent = 1.0;             // RiskPercent: % van laagste balans/vermogen

input group "Positiegrootte - ATR (alleen modus 3)"
input int            RiskAtrPeriod   = 14;          // RiskAtrPeriod: ATR-periode
input double         RiskAtrMultiple = 1.0;         // RiskAtrMultiple: x ATR = RiskPercent

input group "Filter Choppiness (CI)"
input bool            UseCI        = false;       // UseCI
input ENUM_TIMEFRAMES CI_Timeframe = PERIOD_D1;   // CI_Timeframe
input int             CI_Period    = 250;         // CI_Period
input double          CI_Level     = 52;          // CI_Level: instappen als CI < niveau

input group "Filter Efficiency Ratio (ER)"
input bool            UseER        = false;       // UseER
input ENUM_TIMEFRAMES ER_Timeframe = PERIOD_D1;   // ER_Timeframe
input int             ER_Period    = 250;         // ER_Period
input double          ER_Norm      = 0.798;       // ER_Norm: instappen als ER > norm / wortel(periode)

input group "Handel"
input bool   TradeLong   = true;    // TradeLong
input bool   TradeShort  = false;   // TradeShort
input long   MagicNumber = 260002;  // Magic number

input group "Logging"
input bool   EnableLog   = false;           // EnableLog: CSV-logboek schrijven
input string LogPrefix   = "DonchianLog";   // LogPrefix: begin van de bestandsnamen

CTrade   trade;
datetime lastBar   = 0;
int      pendEntry = 0;      // +1 = long openen, -1 = short openen
bool     pendExit  = false;
datetime longEntryBar  = 0;  // tickmodus: max. een entry per richting per bar
datetime shortEntryBar = 0;
int      atrHandle    = INVALID_HANDLE;
int      riskAtrHandle = INVALID_HANDLE;
double   g_ci = EMPTY_VALUE, g_er = EMPTY_VALUE;   // EMPTY_VALUE = niet te berekenen
datetime g_ciBar = 0, g_erBar = 0;                 // bar waarvoor de waarde berekend is
ulong    chId         = 0;      // positie waarvoor chFactor en chExtreme gelden
double   chFactor     = 0;
double   chExtreme    = 0;      // long: hoogste bid, short: laagste ask sinds entry
double   chStop       = 0;      // strakste niveau tot nu toe, ook als het nog niet bij de broker staat
bool     chMoved      = false;  // de SL is door de chandelier verplaatst
bool     chClose      = false;  // de EA sluit vanwege de chandelier

//+------------------------------------------------------------------+
//| LOGGING (alleen actief met EnableLog = true)                     |
//| Dit blok leest alleen; het verandert nooit de handelslogica.     |
//+------------------------------------------------------------------+
#define EA_VERSION "1.71"
#define LOG_FORMAT_VERSION "8"

struct TrackedPos
  {
   bool     active, partial;     // partial = bot is gestart terwijl de positie al openstond
   ulong    id;
   long     type;
   double   lots, entryPrice, signalPrice, atrPoints, spreadPoints, slippagePoints, mfe, mae;
   datetime entryTime, mfeTime, maeTime, signalBar;   // bar waarin de MFE / MAE bereikt werd
   int      entryOffset;
   double   ci, er;           // filterwaarden bij de instap
  };

TrackedPos g_pos;
string     g_runId       = "";
bool       g_eaClosing   = false;   // de EA heeft zelf een sluiting verstuurd
double     g_expected    = 0;       // verwachte prijs bij het versturen van de order
double     g_pendSignal  = 0;       // kanaalniveau van het signaal
double     g_pendAtr     = 0;       // ATR(14) in punten op de signaalbar
datetime   g_day         = 0;
double     g_lastBal = 0, g_lastEq = 0;
int        g_lastOpen    = 0;
datetime   g_startServer = 0;
datetime   g_pendSignalBar = 0;   // opentijd van de signaalbar
double     g_initialBalance = 0;
int        g_startOffsetSec = 0;

string RunsHeader()
  {
   return "run_id,start_time_server,start_time_utc,server_gmt_offset_hours,ea_name,ea_version,log_format_version,mode,"
          "broker,server,account_currency,initial_balance_usd,leverage,symbol,timeframe,digits,point_size,"
          "contract_size,tick_value,EntryLength,ExitLength,CheckOnTickLevel,UseDonchianExit,UseChandelier,ChandelierPeriod,ChandelierMode,ChandelierFactor,ChandelierMinStep,TradeLong,TradeShort,RiskMode,Lots,RiskPercent,RiskAtrPeriod,RiskAtrMultiple,UseCI,CI_Timeframe,CI_Period,CI_Level,UseER,ER_Timeframe,ER_Period,ER_Norm,MagicNumber,"
          "EnableLog,LogPrefix,test_from,test_to";
  }

string TradesHeader()
  {
   return "run_id,ticket,direction,lots,entry_time_server,entry_time_utc,exit_time_server,exit_time_utc,"
          "duration_bars,signal_bar_time_server,signal_price,entry_price,slippage_points,exit_price,exit_reason,spread_at_entry_points,"
          "atr14_at_entry_points,mfe_points,mae_points,bars_to_mfe,bars_to_mae,mfe_atr,mae_atr,profit_gross_usd,commission_usd,"
          "swap_usd,profit_net_usd,balance_after_usd,ci_at_entry,er_at_entry";
  }

string DailyHeader() { return "run_id,date,balance_usd,equity_usd,open_positions"; }

string FRuns()   { return LogPrefix + "_runs.csv"; }
string FTrades() { return LogPrefix + "_trades.csv"; }
string FDaily()  { return LogPrefix + "_daily.csv"; }
string FReadme() { return LogPrefix + "_README.md"; }

//--- opmaak -----------------------------------------------------------
string Ts(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return StringFormat("%04d-%02d-%02d %02d:%02d:%02d", d.year, d.mon, d.day, d.hour, d.min, d.sec);
  }

string TsCompact(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return StringFormat("%04d%02d%02d_%02d%02d%02d", d.year, d.mon, d.day, d.hour, d.min, d.sec);
  }

int    ServerOffset()          { return (int)(TimeTradeServer() - TimeGMT()); }
// In de tester is servertijd gelijk aan UTC (TimeGMT kent geen tijdzone): daar blijft UTC leeg.
string Utc(datetime t, int off) { return MQLInfoInteger(MQL_TESTER) ? "" : Ts(t - off); }
string Num(double v, int digits) { return DoubleToString(v, digits); }
string Bool(bool b)            { return b ? "true" : "false"; }

string Q(string v)
  {
   if(StringFind(v, ",") < 0 && StringFind(v, "\"") < 0 && StringFind(v, "\n") < 0)
      return v;
   StringReplace(v, "\"", "\"\"");
   return "\"" + v + "\"";
  }

//--- bestanden --------------------------------------------------------
void AppendText(const string file, const string text)
  {
   int h = FileOpen(file, FILE_READ | FILE_WRITE | FILE_BIN | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
     {
      PrintFormat("Log: openen mislukt (%s): %d", file, GetLastError());
      return;
     }
   FileSeek(h, 0, SEEK_END);
   uchar a[];
   int n = StringToCharArray(text, a, 0, WHOLE_ARRAY, CP_UTF8);
   if(n > 1)
      FileWriteArray(h, a, 0, n - 1);
   FileFlush(h);
   FileClose(h);
  }

// Maakt het bestand met kopregel aan; een bestand met een andere kopregel wordt hernoemd.
void EnsureCsv(const string file, const string header)
  {
   if(FileIsExist(file, FILE_COMMON))
     {
      int h = FileOpen(file, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
      string first = "";
      if(h != INVALID_HANDLE)
        {
         first = FileReadString(h);
         FileClose(h);
        }
      StringTrimRight(first);
      if(first == header)
         return;
      string old = StringSubstr(file, 0, StringLen(file) - 4) + "_oud_" + IntegerToString((long)GetTickCount64()) + ".csv";
      FileMove(file, FILE_COMMON, old, FILE_COMMON);
      PrintFormat("Log: %s had een andere kopregel en is hernoemd naar %s", file, old);
     }
   AppendText(file, header + "\n");
  }

void WriteReadme()
  {
   string t = ReadmeText();
   if(FileIsExist(FReadme(), FILE_COMMON))
     {
      int h = FileOpen(FReadme(), FILE_READ | FILE_BIN | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
      if(h != INVALID_HANDLE)
        {
         uchar b[];
         FileReadArray(h, b);
         FileClose(h);
         if(CharArrayToString(b, 0, WHOLE_ARRAY, CP_UTF8) == t)
            return;               // inhoud ongewijzigd
        }
     }
   int h2 = FileOpen(FReadme(), FILE_WRITE | FILE_BIN | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h2 == INVALID_HANDLE)
      return;
   uchar a[];
   int n = StringToCharArray(t, a, 0, WHOLE_ARRAY, CP_UTF8);
   if(n > 1)
      FileWriteArray(h2, a, 0, n - 1);
   FileClose(h2);
  }

//--- runs.csv ---------------------------------------------------------
void WriteRun(const bool tester)
  {
   string mode = "live";
   if(tester)
      mode = "tester";
   else
      if(AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO)
         mode = "demo";
   string f = StringFormat("%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%I64d,%s,%s,%d,%s,%s,%s,", g_runId, Ts(g_startServer),
                           Utc(g_startServer, g_startOffsetSec), MQLInfoInteger(MQL_TESTER) ? "" : Num(g_startOffsetSec / 3600.0, 1),
                           Q(MQL5InfoString(MQL5_PROGRAM_NAME)), EA_VERSION, LOG_FORMAT_VERSION, mode,
                           Q(AccountInfoString(ACCOUNT_COMPANY)), Q(AccountInfoString(ACCOUNT_SERVER)),
                           Q(AccountInfoString(ACCOUNT_CURRENCY)), Num(g_initialBalance, 2), AccountInfoInteger(ACCOUNT_LEVERAGE), _Symbol,
                           StringSubstr(EnumToString((ENUM_TIMEFRAMES)_Period), 7), _Digits, Num(_Point, _Digits),
                           Num(SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE), 2),
                           Num(SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), 5));
   f += StringFormat("%d,%d,%s,%s,%s,%d,%s,%s,", EntryLength, ExitLength, Bool(CheckOnTickLevel), Bool(UseDonchianExit), Bool(UseChandelier),
                     ChandelierPeriod, ChandelierMode == CH_AUTO ? "auto" : "fixed", Num(ChandelierFactor, 2));
   f += Num(ChandelierMinStep, 2) + ",";
   f += StringFormat("%s,%s,", Bool(TradeLong), Bool(TradeShort));
   f += RiskMode == RISK_PCT_ATR ? "pct_atr," : (RiskMode == RISK_PCT_SL ? "pct_sl," : "fixed_lots,");
   f += StringFormat("%s,%s,%d,%s,", Num(Lots, 2), Num(RiskPercent, 2), RiskAtrPeriod, Num(RiskAtrMultiple, 2));
   f += StringFormat("%s,%s,%d,%s,", Bool(UseCI), StringSubstr(EnumToString(CI_Timeframe), 7), CI_Period, Num(CI_Level, 2));
   f += StringFormat("%s,%s,%d,%s,", Bool(UseER), StringSubstr(EnumToString(ER_Timeframe), 7), ER_Period, Num(ER_Norm, 3));
   f += StringFormat("%I64d,%s,%s,", MagicNumber, Bool(EnableLog), Q(LogPrefix));
   f += tester ? StringFormat("%s,%s", Ts(g_startServer), Ts(TimeCurrent())) : ",";
   AppendText(FRuns(), f + "\n");
  }

//--- start ------------------------------------------------------------
void LogInit()
  {
   bool tester = (bool)MQLInfoInteger(MQL_TESTER);
   g_startServer    = TimeCurrent() > 0 ? TimeCurrent() : TimeTradeServer();
   g_startOffsetSec = ServerOffset();
   g_initialBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_runId = TsCompact(g_startServer) + "_" + IntegerToString(MagicNumber);
   if(tester)
      g_runId += "_t" + IntegerToString((long)(GetTickCount64() % 100000000));
   ZeroMemory(g_pos);
   g_eaClosing = false;
   g_day = 0;
   EnsureCsv(FRuns(), RunsHeader());
   EnsureCsv(FTrades(), TradesHeader());
   EnsureCsv(FDaily(), DailyHeader());
   WriteReadme();
   ulong tk = OwnPosition();       // bot herstart terwijl er al een positie openstaat
   if(tk > 0)
     {
      g_pos.active      = true;
      g_pos.partial     = true;
      g_pos.id          = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      g_pos.type        = PositionGetInteger(POSITION_TYPE);
      g_pos.lots        = PositionGetDouble(POSITION_VOLUME);
      g_pos.entryPrice  = PositionGetDouble(POSITION_PRICE_OPEN);
      g_pos.entryTime   = (datetime)PositionGetInteger(POSITION_TIME);
      g_pos.entryOffset = g_startOffsetSec;
     }
   if(!tester)
      WriteRun(false);               // in de tester pas aan het einde: dan is test_to bekend
  }

//--- signaal ----------------------------------------------------------
// sigShift = de bar die het signaal geeft: 1 = afgesloten bar, 0 = lopende bar (tickmodus)
void CaptureSignal(const int dir, const int sigShift)
  {
   g_pendSignal    = 0;
   g_pendAtr       = 0;
   g_pendSignalBar = iTime(_Symbol, _Period, sigShift);
   if(dir > 0)
     {
      int i = iHighest(_Symbol, _Period, MODE_HIGH, EntryLength, sigShift + 1);
      if(i >= 0)
         g_pendSignal = iHigh(_Symbol, _Period, i);
     }
   else
     {
      int i = iLowest(_Symbol, _Period, MODE_LOW, EntryLength, sigShift + 1);
      if(i >= 0)
         g_pendSignal = iLow(_Symbol, _Period, i);
     }
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, _Period, 1, 15, r) == 15)
     {
      double sum = 0;
      for(int i = 0; i < 14; i++)
         sum += MathMax(r[i].high, r[i + 1].close) - MathMin(r[i].low, r[i + 1].close);
      g_pendAtr = sum / 14.0 / _Point;
     }
  }

//--- elke tick: MFE/MAE en dagstand ------------------------------------
void WriteDaily()
  {
   MqlDateTime d;
   TimeToStruct(g_day, d);
   AppendText(FDaily(), StringFormat("%s,%04d-%02d-%02d,%s,%s,%d\n", g_runId, d.year, d.mon, d.day,
                                     Num(g_lastBal, 2), Num(g_lastEq, 2), g_lastOpen));
  }

void LogTick()
  {
   datetime now = TimeCurrent();
   datetime day = now - now % 86400;
   if(g_day == 0)
      g_day = day;
   else
      if(day != g_day)
        {
         WriteDaily();               // stand op de laatste tick van de vorige dag
         g_day = day;
        }
   g_lastBal  = AccountInfoDouble(ACCOUNT_BALANCE);
   g_lastEq   = AccountInfoDouble(ACCOUNT_EQUITY);
   g_lastOpen = g_pos.active ? 1 : 0;
   if(!g_pos.active || g_pos.partial)
      return;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk))
      return;
   double fav, adv;
   if(g_pos.type == POSITION_TYPE_BUY)
     {
      fav = (tk.bid - g_pos.entryPrice) / _Point;
      adv = (g_pos.entryPrice - tk.bid) / _Point;
     }
   else
     {
      fav = (g_pos.entryPrice - tk.ask) / _Point;
      adv = (tk.ask - g_pos.entryPrice) / _Point;
     }
   if(fav > g_pos.mfe)
     {
      g_pos.mfe     = fav;
      g_pos.mfeTime = iTime(_Symbol, _Period, 0);
     }
   if(adv > g_pos.mae)
     {
      g_pos.mae     = adv;
      g_pos.maeTime = iTime(_Symbol, _Period, 0);
     }
  }

//--- trades.csv -------------------------------------------------------
string ReasonText(const long r)
  {
   switch((int)r)
     {
      case DEAL_REASON_SL:     return chMoved ? "chandelier_stop" : "stop_loss";
      case DEAL_REASON_TP:     return "take_profit";
      case DEAL_REASON_SO:     return "stop_out";
      case DEAL_REASON_CLIENT:
         if(MQLInfoInteger(MQL_TESTER))
            return "end_of_test";   // de tester sluit open posities bij het einde
         return "manual";
      case DEAL_REASON_MOBILE:
      case DEAL_REASON_WEB:    return "manual";
      case DEAL_REASON_EXPERT:
         if(g_eaClosing)
            return chClose ? "chandelier_stop" : "channel_exit";
         return MQLInfoInteger(MQL_TESTER) ? "end_of_test" : "other_expert";
     }
   return "other";
  }

// Schrijft de trade als de positie volledig gesloten is. Geeft true als dat gelukt is.
bool LogClosed()
  {
   if(!HistorySelectByPosition(g_pos.id))
      return false;
   double gross = 0, comm = 0, swap = 0, exitVol = 0, exitSum = 0;
   datetime exitT = 0;
   long reason = -1;
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      gross += HistoryDealGetDouble(d, DEAL_PROFIT);
      comm  += HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);
      swap  += HistoryDealGetDouble(d, DEAL_SWAP);
      long e = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(e == DEAL_ENTRY_OUT || e == DEAL_ENTRY_OUT_BY)
        {
         double v = HistoryDealGetDouble(d, DEAL_VOLUME);
         exitVol += v;
         exitSum += v * HistoryDealGetDouble(d, DEAL_PRICE);
         exitT    = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         reason   = HistoryDealGetInteger(d, DEAL_REASON);
        }
     }
   if(exitVol <= 0 || exitVol < g_pos.lots - 1e-8)
      return false;
   double exitPrice = exitSum / exitVol;
   int exitOff = ServerOffset();
   int bars = iBarShift(_Symbol, _Period, g_pos.entryTime, false) - iBarShift(_Symbol, _Period, exitT, false);
   bool buy = (g_pos.type == POSITION_TYPE_BUY);
   bool full = !g_pos.partial;
   string atrP = (full && g_pos.atrPoints > 0) ? Num(g_pos.atrPoints, 1) : "";
   string mfeA = (full && g_pos.atrPoints > 0) ? Num(g_pos.mfe / g_pos.atrPoints, 3) : "";
   string maeA = (full && g_pos.atrPoints > 0) ? Num(g_pos.mae / g_pos.atrPoints, 3) : "";
   int shEntry = iBarShift(_Symbol, _Period, g_pos.entryTime, false);
   string barsMfe = full ? IntegerToString(shEntry - iBarShift(_Symbol, _Period, g_pos.mfeTime, false)) : "";
   string barsMae = full ? IntegerToString(shEntry - iBarShift(_Symbol, _Period, g_pos.maeTime, false)) : "";
   string line = StringFormat("%s,%I64u,%s,%s,%s,%s,%s,%s,%d,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s",
                              g_runId, g_pos.id, buy ? "buy" : "sell", Num(g_pos.lots, 2),
                              Ts(g_pos.entryTime), Utc(g_pos.entryTime, g_pos.entryOffset), Ts(exitT), Utc(exitT, exitOff),
                              bars,
                              (full && g_pos.signalBar > 0) ? Ts(g_pos.signalBar) : "",
                              (full && g_pos.signalPrice > 0) ? Num(g_pos.signalPrice, _Digits) : "",
                              Num(g_pos.entryPrice, _Digits),
                              full ? Num(g_pos.slippagePoints, 1) : "",
                              Num(exitPrice, _Digits), ReasonText(reason),
                              full ? Num(g_pos.spreadPoints, 1) : "",
                              atrP,
                              full ? Num(g_pos.mfe, 1) : "", full ? Num(g_pos.mae, 1) : "", barsMfe, barsMae, mfeA, maeA,
                              Num(gross, 2), Num(comm, 2), Num(swap, 2), Num(gross + comm + swap, 2),
                              Num(AccountInfoDouble(ACCOUNT_BALANCE), 2));
   line += "," + ((full && g_pos.ci != EMPTY_VALUE) ? Num(g_pos.ci, 2) : "");
   line += "," + ((full && g_pos.er != EMPTY_VALUE) ? Num(g_pos.er, 4) : "") + "\n";
   AppendText(FTrades(), line);
   g_eaClosing = false;
   return true;
  }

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
   chId      = 0;
   chMoved   = false;
   chClose   = false;
   g_ci      = EMPTY_VALUE;
   g_er      = EMPTY_VALUE;
   g_ciBar   = 0;
   g_erBar   = 0;
   if(CI_Period < 2 || ER_Period < 1)
      return INIT_PARAMETERS_INCORRECT;
   if(!UseDonchianExit && !UseChandelier)
     {
      Print("Geen exit: zet UseDonchianExit of UseChandelier aan.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(RiskMode != RISK_FIXED_LOTS && RiskPercent <= 0)
      return INIT_PARAMETERS_INCORRECT;
   if(RiskMode == RISK_PCT_ATR)
     {
      if(RiskAtrPeriod < 1 || RiskAtrMultiple <= 0)
         return INIT_PARAMETERS_INCORRECT;
      riskAtrHandle = iATR(_Symbol, _Period, RiskAtrPeriod);
      if(riskAtrHandle == INVALID_HANDLE)
         return INIT_FAILED;
     }
   if(UseChandelier)
     {
      if(ChandelierPeriod < 1 || ChandelierFactor <= 0 || ChandelierMinStep < 0)
         return INIT_PARAMETERS_INCORRECT;
      atrHandle = iATR(_Symbol, _Period, ChandelierPeriod);
      if(atrHandle == INVALID_HANDLE)
         return INIT_FAILED;
     }
   if(EnableLog)
      LogInit();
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
//| POSITIEGROOTTE: lotgrootte voor een nieuwe trade. 0 = niet openen.|
//| Modus 2: verlies op de stoploss = RiskPercent. Basis: MIN(bal,eq)|
//| Modus 3: verlies bij RiskAtrMultiple x ATR tegen = RiskPercent.  |
//| Er wordt altijd naar beneden afgerond.                           |
//+------------------------------------------------------------------+
double TradeLots(const bool isLong, const double sl)
  {
   if(RiskMode == RISK_FIXED_LOTS)
      return Lots;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk))
      return 0;
   ENUM_ORDER_TYPE type = isLong ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double price = isLong ? tk.ask : tk.bid;
   double stop  = sl;
   double atr[1];
   if(RiskMode == RISK_PCT_ATR)
     {
      if(CopyBuffer(riskAtrHandle, 0, 1, 1, atr) != 1 || atr[0] <= 0)
         return 0;
      stop = isLong ? price - RiskAtrMultiple * atr[0] : price + RiskAtrMultiple * atr[0];
     }
   else
      // een vaste chandelier kan de stop direct na het openen al strakker zetten
      if(UseChandelier && ChandelierMode == CH_FIXED)
        {
         if(CopyBuffer(atrHandle, 0, 1, 1, atr) != 1 || atr[0] <= 0)
            return 0;
         stop = isLong ? MathMax(sl, price - ChandelierFactor * atr[0]) : MathMin(sl, price + ChandelierFactor * atr[0]);
        }
   double loss = 0;              // verlies van 1,00 lot in rekeningvaluta
   if(!OrderCalcProfit(type, _Symbol, 1.0, price, stop, loss) || loss >= 0)
      return 0;
   // open verlies telt direct mee, open winst pas na sluiten
   double money = MathMin(AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY));
   double lots = money * RiskPercent / 100.0 / -loss;

   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   lots = MathMin(lots, vmax);
   double margin = 0;            // niet meer dan de vrije marge toelaat
   if(OrderCalcMargin(type, _Symbol, 1.0, price, margin) && margin > 0)
      lots = MathMin(lots, AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.95 / margin);
   if(step <= 0)
      return 0;
   lots = NormalizeDouble(MathFloor(lots / step + 1e-9) * step, 8);
   if(lots < vmin)
     {
      PrintFormat("Risico: geen trade, %.2f%% van balans/vermogen is te weinig voor het minimum van %.2f lot.", RiskPercent, vmin);
      return 0;
     }
   return lots;
  }

//+------------------------------------------------------------------+
//| INSTAPFILTERS. Alleen gesloten bars (vanaf shift 1) van de       |
//| gekozen timeframe. EMPTY_VALUE = niet te berekenen.              |
//+------------------------------------------------------------------+
double Choppiness()
  {
   MqlRates r[];
   ArraySetAsSeries(r, true);   // r[0] = laatst gesloten bar
   if(CopyRates(_Symbol, CI_Timeframe, 1, CI_Period + 1, r) != CI_Period + 1)
      return EMPTY_VALUE;
   double sum = 0, high = r[0].high, low = r[0].low;
   for(int i = 0; i < CI_Period; i++)
     {
      sum += MathMax(r[i].high - r[i].low,
                     MathMax(MathAbs(r[i].high - r[i + 1].close), MathAbs(r[i].low - r[i + 1].close)));
      high = MathMax(high, r[i].high);
      low  = MathMin(low, r[i].low);
     }
   if(high <= low || sum <= 0)
      return EMPTY_VALUE;
   return 100.0 * MathLog10(sum / (high - low)) / MathLog10((double)CI_Period);
  }

double EfficiencyRatio()
  {
   double c[];
   ArraySetAsSeries(c, true);   // c[0] = laatst gesloten bar
   if(CopyClose(_Symbol, ER_Timeframe, 1, ER_Period + 1, c) != ER_Period + 1)
      return EMPTY_VALUE;
   double path = 0;
   for(int i = 0; i < ER_Period; i++)
      path += MathAbs(c[i] - c[i + 1]);
   if(path <= 0)
      return EMPTY_VALUE;
   return MathAbs(c[0] - c[ER_Period]) / path;
  }

// Rekent alleen opnieuw bij een nieuwe bar van de filter-timeframe.
void UpdateFilters()
  {
   datetime bar = iTime(_Symbol, CI_Timeframe, 0);
   if(bar != g_ciBar || g_ci == EMPTY_VALUE)
     {
      g_ci    = Choppiness();
      g_ciBar = bar;
     }
   bar = iTime(_Symbol, ER_Timeframe, 0);
   if(bar != g_erBar || g_er == EMPTY_VALUE)
     {
      g_er    = EfficiencyRatio();
      g_erBar = bar;
     }
  }

// Staan beide filters aan, dan moeten beide de instap toestaan. Geen waarde = geen instap.
bool FiltersAllow()
  {
   if(UseCI && (g_ci == EMPTY_VALUE || g_ci >= CI_Level))
      return false;
   if(UseER && (g_er == EMPTY_VALUE || g_er <= ER_Norm / MathSqrt((double)ER_Period)))
      return false;
   return true;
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
//| Kanaal van de vorige N afgesloten bars (shift 1 en verder).      |
//| upper = hoogste high, anders laagste low. 0 = te weinig data.    |
//+------------------------------------------------------------------+
double Channel(const bool upper, const int length)
  {
   if(Bars(_Symbol, _Period) < length + 1)
      return 0;
   int i = upper ? iHighest(_Symbol, _Period, MODE_HIGH, length, 1)
                 : iLowest(_Symbol, _Period, MODE_LOW, length, 1);
   if(i < 0)
      return 0;
   return upper ? iHigh(_Symbol, _Period, i) : iLow(_Symbol, _Period, i);
  }

// Stoploss bij het openen: het exit-kanaal op dat moment. Zonder Donchian-exit
// en met een vaste factor start de SL direct op factor x ATR (0 = geen data).
double StopLevel(const bool isLong)
  {
   if(!UseDonchianExit && ChandelierMode == CH_FIXED)
     {
      double atr[1];
      MqlTick tk;
      if(CopyBuffer(atrHandle, 0, 1, 1, atr) != 1 || atr[0] <= 0 || !SymbolInfoTick(_Symbol, tk))
         return 0;
      double level = isLong ? tk.ask - ChandelierFactor * atr[0] : tk.bid + ChandelierFactor * atr[0];
      double step  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(step > 0)
         level = MathRound(level / step) * step;
      return NormalizeDouble(level, _Digits);
     }
   return NormalizeDouble(Channel(!isLong, ExitLength), _Digits);
  }

//+------------------------------------------------------------------+
//| Chandelier stop: elke tick. Afstand = factor x ATR (afgesloten   |
//| bars) vanaf de beste koers sinds entry. De SL wordt alleen       |
//| aangescherpt, nooit verruimd.                                    |
//+------------------------------------------------------------------+
void ManageChandelier(const datetime bar)
  {
   ulong ticket = OwnPosition();
   if(ticket == 0)
      return;
   double atr[1];
   MqlTick tk;
   if(CopyBuffer(atrHandle, 0, 1, 1, atr) != 1 || atr[0] <= 0 || !SymbolInfoTick(_Symbol, tk))
      return;
   bool   isLong = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   ulong  id     = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   double open   = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl     = PositionGetDouble(POSITION_SL);
   double price  = isLong ? tk.bid : tk.ask;

   if(id != chId)
     {
      chId      = id;
      chExtreme = open;
      chStop    = sl;
      // na een herstart: beste koers uit de bars na de entry-bar
      int since = iBarShift(_Symbol, _Period, (datetime)PositionGetInteger(POSITION_TIME), false);
      if(since > 0)
        {
         int i = isLong ? iHighest(_Symbol, _Period, MODE_HIGH, since, 0)
                        : iLowest(_Symbol, _Period, MODE_LOW, since, 0);
         if(i >= 0)
            chExtreme = isLong ? MathMax(open, iHigh(_Symbol, _Period, i)) : MathMin(open, iLow(_Symbol, _Period, i));
        }
      // de auto-factor wordt bewaard, zodat hij een herstart overleeft
      string key = "DC_ch_" + IntegerToString((long)id);
      chFactor = ChandelierFactor;
      if(ChandelierMode == CH_AUTO)
        {
         if(GlobalVariableCheck(key))
            chFactor = GlobalVariableGet(key);
         else
            if(sl > 0 && (isLong ? open - sl : sl - open) > 0)
              {
               chFactor = MathAbs(open - sl) / atr[0];
               GlobalVariableSet(key, chFactor);
              }
        }
     }
   chExtreme = isLong ? MathMax(chExtreme, price) : MathMin(chExtreme, price);

   double step  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double level = isLong ? chExtreme - chFactor * atr[0] : chExtreme + chFactor * atr[0];
   if(step > 0)
      level = MathRound(level / step) * step;
   level = NormalizeDouble(level, _Digits);
   if(chStop > 0)
      level = isLong ? MathMax(level, chStop) : MathMin(level, chStop);
   chStop = level;
   if(sl > 0 && (isLong ? level <= sl + step / 2 : level >= sl - step / 2))
      return;                 // niet strakker dan de huidige SL

   if(isLong ? price <= level : price >= level)
     {
      // de koers is al voorbij de stop: direct sluiten
      pendExit = true;
      chClose  = true;
      BlockEntry(isLong, bar);
      return;
     }
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(MathAbs(price - level) <= minDist)
      return;                 // te dicht op de koers voor de broker
   // kleine verbeteringen niet naar de broker sturen; de EA bewaakt het exacte niveau hierboven zelf
   if(sl > 0 && MathAbs(level - sl) < ChandelierMinStep * atr[0])
      return;
   if(trade.PositionModify(ticket, level, PositionGetDouble(POSITION_TP)) && trade.ResultRetcode() == TRADE_RETCODE_DONE)
      chMoved = true;
  }

// Na een chandelier-exit geen nieuwe entry in dezelfde richting in dezelfde bar.
void BlockEntry(const bool isLong, const datetime bar)
  {
   if(isLong)
      longEntryBar = bar;
   else
      shortEntryBar = bar;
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
      pendExit = pendExit || (UseDonchianExit && (isLong ? CloseBelow(ExitLength) : CloseAbove(ExitLength)));
      if(!pendExit)
         return;              // positie blijft staan, geen nieuwe entry
     }
   if(TradeLong && CloseAbove(EntryLength))
      pendEntry = 1;
   else
      if(TradeShort && CloseBelow(EntryLength))
         pendEntry = -1;
   if(EnableLog && pendEntry != 0)
      CaptureSignal(pendEntry, 1);
  }

//+------------------------------------------------------------------+
//| Tickmodus: vergelijkt op elke tick de bid (= de grafiekprijs)    |
//| met de kanalen. Het signaal vervalt als de koers terugvalt.      |
//+------------------------------------------------------------------+
void CheckTick(const datetime bar)
  {
   pendEntry = 0;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(bid <= 0)
      return;
   if(OwnPosition() > 0)
     {
      bool isLong = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double level = Channel(!isLong, ExitLength);
      if(UseDonchianExit && level > 0 && (isLong ? bid < level : bid > level))
         pendExit = true;
      if(!pendExit)
         return;              // positie blijft staan, geen nieuwe entry
     }
   double upper = Channel(true, EntryLength);
   double lower = Channel(false, EntryLength);
   if(TradeLong && longEntryBar != bar && upper > 0 && bid > upper)
      pendEntry = 1;
   else
      if(TradeShort && shortEntryBar != bar && lower > 0 && bid < lower)
         pendEntry = -1;
   if(EnableLog && pendEntry != 0)
      CaptureSignal(pendEntry, 0);
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   if(EnableLog)
      LogTick();
   datetime bar = iTime(_Symbol, _Period, 0);
   if(bar == 0)
      return;
   if(lastBar == 0)          // na het starten geen entry meer in de lopende bar
     {
      lastBar       = bar;
      longEntryBar  = bar;
      shortEntryBar = bar;
      if(!CheckOnTickLevel)
         return;             // bar-modus: wachten op de volgende bar-open
     }
   if(UseChandelier && !pendExit)
      ManageChandelier(bar);
   if(CheckOnTickLevel)
      CheckTick(bar);        // exits worden ook direct na het starten bewaakt
   else
      if(bar != lastBar)
        {
         lastBar   = bar;
         pendEntry = 0;      // een niet uitgevoerde entry vervalt na zijn bar
         CheckSignal();
        }

   // Geweigerde orders (bijv. markt gesloten) worden op volgende ticks herhaald.
   if(pendExit)
     {
      ulong ticket = OwnPosition();
      if(ticket > 0 && EnableLog)
         g_eaClosing = true;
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
         if(UseCI || UseER || EnableLog)
            UpdateFilters();
         if(!FiltersAllow())
           {
            pendEntry = 0;
            return;
           }
         if(EnableLog)
            g_expected = SymbolInfoDouble(_Symbol, pendEntry > 0 ? SYMBOL_ASK : SYMBOL_BID);
         double sl = StopLevel(pendEntry > 0);
         if(sl <= 0)
            return;           // nooit openen zonder stoploss
         double lots = TradeLots(pendEntry > 0, sl);
         if(lots <= 0)
           {
            BlockEntry(pendEntry > 0, bar);   // niet op elke tick opnieuw proberen
            pendEntry = 0;
            return;
           }
         bool sent = (pendEntry > 0) ? trade.Buy(lots, _Symbol, 0, sl) : trade.Sell(lots, _Symbol, 0, sl);
         if(sent && trade.ResultRetcode() == TRADE_RETCODE_DONE)
           {
            if(pendEntry > 0)
               longEntryBar = bar;
            else
               shortEntryBar = bar;
            pendEntry = 0;
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| LOGGING: events (alleen actief met EnableLog = true)             |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &t, const MqlTradeRequest &rq, const MqlTradeResult &rs)
  {
   if(t.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(t.deal))
      return;
   // uitgestopt terwijl de chandelier actief is: niet in dezelfde bar weer instappen
   if(UseChandelier && HistoryDealGetInteger(t.deal, DEAL_REASON) == DEAL_REASON_SL &&
      HistoryDealGetString(t.deal, DEAL_SYMBOL) == _Symbol && HistoryDealGetInteger(t.deal, DEAL_MAGIC) == MagicNumber)
      BlockEntry(HistoryDealGetInteger(t.deal, DEAL_TYPE) == DEAL_TYPE_SELL, iTime(_Symbol, _Period, 0));
   if(!EnableLog)
      return;
   long   e   = HistoryDealGetInteger(t.deal, DEAL_ENTRY);
   ulong  pid = (ulong)HistoryDealGetInteger(t.deal, DEAL_POSITION_ID);
   if(e == DEAL_ENTRY_IN)
     {
      if(g_pos.active || HistoryDealGetString(t.deal, DEAL_SYMBOL) != _Symbol ||
         HistoryDealGetInteger(t.deal, DEAL_MAGIC) != MagicNumber)
         return;
      bool buy = (HistoryDealGetInteger(t.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
      ZeroMemory(g_pos);
      // pas hier wissen: de sluiting van de vorige positie is dan al gelogd
      chMoved = false;
      chClose = false;
      g_pos.active      = true;
      g_pos.id          = pid;
      g_pos.type        = buy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
      g_pos.lots        = HistoryDealGetDouble(t.deal, DEAL_VOLUME);
      g_pos.entryPrice  = HistoryDealGetDouble(t.deal, DEAL_PRICE);
      g_pos.entryTime   = (datetime)HistoryDealGetInteger(t.deal, DEAL_TIME);
      g_pos.entryOffset = ServerOffset();
      g_pos.signalPrice = g_pendSignal;
      g_pos.signalBar   = g_pendSignalBar;
      g_pos.mfeTime     = g_pos.entryTime;
      g_pos.maeTime     = g_pos.entryTime;
      g_pos.atrPoints   = g_pendAtr;
      g_pos.ci          = g_ci;
      g_pos.er          = g_er;
      g_pos.slippagePoints = g_expected > 0 ? (buy ? g_pos.entryPrice - g_expected : g_expected - g_pos.entryPrice) / _Point : 0;
      MqlTick tk;
      if(SymbolInfoTick(_Symbol, tk))
         g_pos.spreadPoints = (tk.ask - tk.bid) / _Point;
      return;
     }
   if(g_pos.active && pid == g_pos.id && (e == DEAL_ENTRY_OUT || e == DEAL_ENTRY_OUT_BY))
      if(LogClosed())
         g_pos.active = false;
  }

void OnDeinit(const int reason)
  {
   if(!EnableLog)
      return;
   if(g_pos.active && LogClosed())      // in de tester: gesloten bij het einde van de test
      g_pos.active = false;
   g_lastBal  = AccountInfoDouble(ACCOUNT_BALANCE);   // eindstand, na eventuele sluiting
   g_lastEq   = AccountInfoDouble(ACCOUNT_EQUITY);
   g_lastOpen = g_pos.active ? 1 : 0;
   if(g_day != 0)
      WriteDaily();
   if(MQLInfoInteger(MQL_TESTER))
      WriteRun(true);
  }

//+------------------------------------------------------------------+
//| README-tekst (alleen ASCII)                                      |
//+------------------------------------------------------------------+
string ReadmeText()
  {
   string p = LogPrefix;
   string t = "";
   t += "# Donchian_Basis logboek\n\n";
   t += "Dit logboek wordt geschreven door de EA Donchian_Basis (versie " + EA_VERSION + ") als EnableLog = true. ";
   t += "De bestanden staan in de map Terminal\\Common\\Files van MetaTrader 5, zodat de Strategy Tester en een live/demo-grafiek ";
   t += "dezelfde bestanden gebruiken. Nieuwe regels worden steeds toegevoegd; de kopregel staat alleen bovenaan een nieuw bestand. ";
   t += "Heeft een bestaand CSV-bestand een andere kopregel (bijvoorbeeld door een nieuwe EA-versie), dan wordt het hernoemd naar ";
   t += "<naam>_oud_<getal>.csv en begint er een nieuw bestand.\n\n";
   t += "## Wat doet de bot?\n\n";
   t += "Donchian-breakout op de gekozen grafiek en timeframe. De kanalen bestaan altijd uit **afgesloten bars**. ";
   t += "Met CheckOnTickLevel = true wordt op elke tick de bid met de kanalen vergeleken en direct gehandeld, met maximaal een entry per richting per bar. ";
   t += "Met CheckOnTickLevel = false telt alleen de slotkoers van een bar en wordt uitgevoerd op de open van de volgende bar. ";
   t += "Er is maximaal een positie tegelijk. De lotgrootte volgt uit RiskMode: fixed_lots (Lots), pct_sl (verlies op de stoploss = RiskPercent van de laagste van balans en vermogen) of pct_atr (verlies bij RiskAtrMultiple x ATR(RiskAtrPeriod) tegen de positie = RiskPercent van de laagste van balans en vermogen (equity); de stoploss kan verder weg liggen). Bij het openen wordt een vaste stoploss gezet op het exit-kanaal (long: laagste low, short: hoogste high van de vorige ExitLength bars). Er is geen take profit. Met UseChandelier = true trailt de stoploss op tickbasis als chandelier stop: factor x ATR(ChandelierPeriod) vanaf de beste koers sinds entry, alleen aanscherpend. Bij ChandelierMode = auto wordt de factor per trade zo gekozen dat de stop op de Donchian-exit start. De SL bij de broker wordt pas gewijzigd bij een verbetering van minstens ChandelierMinStep x ATR; de EA sluit zelf als de koers het exacte niveau raakt.\n\n";
   t += "Met UseDonchianExit = false vervallen de exits op het kanaal hieronder en sluit alleen de chandelier (UseChandelier moet dan aan staan). Bij auto start de stop nog op het Donchian-niveau; bij een vaste factor direct op factor x ATR.\n\n";
   t += "Instapfilters (standaard uit): met UseCI alleen instappen als de Choppiness Index op CI_Timeframe lager is dan CI_Level; met UseER alleen als de Efficiency Ratio op ER_Timeframe hoger is dan ER_Norm / wortel(ER_Period). Beide over gesloten bars; staan beide aan, dan moeten beide het toestaan. Open trades worden er niet door gesloten.\n\n";
   t += "- **Long instappen** (alleen als TradeLong = true): de koers (of de slotkoers) komt boven de hoogste high van de vorige EntryLength bars.\n";
   t += "- **Long sluiten**: de koers (of de slotkoers) komt onder de laagste low van de vorige ExitLength bars.\n";
   t += "- **Short instappen** (alleen als TradeShort = true): de koers (of de slotkoers) komt onder de laagste low van de vorige EntryLength bars.\n";
   t += "- **Short sluiten**: de koers (of de slotkoers) komt boven de hoogste high van de vorige ExitLength bars.\n\n";
   t += "## Bestanden en koppeling\n\n";
   t += "| Bestand | Inhoud |\n|---|---|\n";
   t += "| " + p + "_runs.csv | een regel per start van de bot (instellingen en omgeving) |\n";
   t += "| " + p + "_trades.csv | een regel per afgesloten trade |\n";
   t += "| " + p + "_daily.csv | een regel per handelsdag met balans en equity aan het eind van de dag |\n";
   t += "| " + p + "_README.md | dit bestand |\n\n";
   t += "Koppeling: **run_id** staat in alle drie de CSV-bestanden. Met run_id weet je bij elke trade en elke dagregel met welke instellingen en ";
   t += "welke start ze horen. In de tester krijgt run_id ook een willekeurig achtervoegsel (_t...), zodat twee tests met dezelfde periode ";
   t += "niet dezelfde run_id krijgen. Draai geen parallelle tests (optimalisatie) met dezelfde LogPrefix: ze schrijven dan door elkaar.\n\n";
   t += "## Algemene afspraken\n\n";
   t += "- Scheidingsteken is een komma, decimaalteken een punt, geen duizendtalscheiding. Tekst met een komma staat tussen aanhalingstekens.\n";
   t += "- Tijden zijn YYYY-MM-DD HH:MM:SS. Kolommen met _server zijn **servertijd van de broker** (de tijd in het MT5-koersvenster). ";
   t += "Kolommen met _utc zijn dezelfde tijd omgerekend naar UTC met het verschil tussen server en UTC op dat moment (zomer- en wintertijd van de broker verschillen). ";
   t += "**In de Strategy Tester zijn de UTC-kolommen en server_gmt_offset_hours leeg**: de tester kent geen tijdzone (TimeGMT is daar gelijk aan servertijd), dus een omrekening zou niets betekenen. Gebruik in de tester de servertijd. ";
   t += "In server_gmt_offset_hours staat dat verschil in uren bij de start van de bot.\n";
   t += "- Kolommen met _usd zijn in de **rekeningvaluta** (account_currency in runs.csv), ook al is dat niet per se USD.\n";
   t += "- Een lege cel betekent: onbekend of niet van toepassing.\n";
   t += "- De tijd in de tester is gesimuleerd; mode = tester in runs.csv.\n\n";
   t += "## runs.csv\n\n";
   t += "| Kolom | Betekenis |\n|---|---|\n";
   t += "| run_id | uniek nummer: starttijd (servertijd) + magic number, in de tester + een willekeurig getal |\n";
   t += "| log_format_version | versie van de kolomindeling van deze logbestanden (nu 7). Verandert als er kolommen bijkomen of wijzigen, zodat je oude en nieuwe logs kunt onderscheiden |\n";
   t += "| start_time_server / start_time_utc | tijdstip van de start (in de tester: begin van de test) |\n";
   t += "| server_gmt_offset_hours | verschil servertijd min UTC in uren bij de start, bijvoorbeeld 2.0 of 3.0 |\n";
   t += "| ea_name / ea_version | naam en versie van de EA |\n";
   t += "| mode | live, demo of tester |\n";
   t += "| broker / server / account_currency | brokernaam, handelsserver en rekeningvaluta |\n";
   t += "| initial_balance_usd | saldo van de rekening (in de rekeningvaluta) bij de start; in de tester het startkapitaal |\n";
   t += "| leverage | hefboom van de rekening, bijvoorbeeld 500 (betekent 1:500) |\n";
   t += "| symbol / timeframe | instrument en timeframe, bijvoorbeeld XAUUSD en H4 |\n";
   t += "| digits | aantal decimalen van de prijs van het symbool, bijvoorbeeld 2 |\n";
   t += "| point_size | grootte van een punt in prijseenheden, bijvoorbeeld 0.01. Alle kolommen met _points zijn in deze eenheid |\n";
   t += "| contract_size | contractgrootte: eenheden van het instrument per 1,00 lot (bij goud 100 ounce) |\n";
   t += "| tick_value | winst of verlies in rekeningvaluta per 1,00 lot bij een koersverandering van een tick (tick_size, meestal gelijk aan point_size) |\n";
   t += "| EntryLength, ExitLength, CheckOnTickLevel, UseDonchianExit, UseChandelier, ChandelierPeriod, ChandelierMode, ChandelierFactor, ChandelierMinStep, TradeLong, TradeShort, RiskMode, Lots, RiskPercent, RiskAtrPeriod, RiskAtrMultiple, UseCI, CI_Timeframe, CI_Period, CI_Level, UseER, ER_Timeframe, ER_Period, ER_Norm, MagicNumber, EnableLog, LogPrefix | de invoerparameters van de EA, een kolom per parameter met de parameternaam als kolomnaam |\n";
   t += "| test_from / test_to | alleen in de tester: begin en eind van de test in servertijd. De regel wordt in de tester pas aan het einde van de test geschreven, omdat dan pas bekend is waar de test eindigt |\n\n";
   t += "## trades.csv\n\n";
   t += "Een regel per trade, geschreven zodra de positie volledig gesloten is (ook bij handmatig sluiten in MT5). ";
   t += "Een positie die nog open is wanneer je de EA van de grafiek haalt, komt pas in het logboek als hij later alsnog sluit terwijl de EA draait.\n\n";
   t += "| Kolom | Eenheid | Betekenis |\n|---|---|---|\n";
   t += "| run_id | | koppeling met runs.csv |\n";
   t += "| ticket | | positienummer in MT5 |\n";
   t += "| direction | buy / sell | long of short |\n";
   t += "| lots | lot | omvang |\n";
   t += "| entry_time_server / entry_time_utc | tijd | moment van instappen |\n";
   t += "| exit_time_server / exit_time_utc | tijd | moment van sluiten |\n";
   t += "| duration_bars | bars | aantal bars tussen entry en exit op het gekozen timeframe |\n";
   t += "| signal_bar_time_server | tijd | opentijd (servertijd) van de signaalbar. Bij CheckOnTickLevel = true is dat de bar waarin de trade opent; anders de bar waarvan de slotkoers het signaal gaf |\n";
   t += "| signal_price | prijs | het kanaalniveau dat doorbroken werd (hoogste high van de vorige EntryLength bars bij buy, laagste low bij sell) |\n";
   t += "| entry_price | prijs | werkelijke instapprijs |\n";
   t += "| slippage_points | punten | instapprijs min de koers op het moment van versturen. Positief = slechter dan verwacht, negatief = beter |\n";
   t += "| exit_price | prijs | werkelijke sluitprijs |\n";
   t += "| exit_reason | tekst | channel_exit (de bot sloot op het exit-kanaal), stop_loss, chandelier_stop (uitgestopt door de chandelier), take_profit, stop_out, manual (handmatig), end_of_test (positie gesloten bij het einde van de test), other_expert of other |\n";
   t += "| spread_at_entry_points | punten | ask min bid bij het instappen |\n";
   t += "| atr14_at_entry_points | punten | ATR(14) over de laatste afgesloten bars bij het signaal, alleen ter informatie; de bot gebruikt hem niet |\n";
   t += "| mfe_points | punten | Maximum Favorable Excursion: grootste winst op papier tijdens de trade, vanaf de instapprijs, als positief getal. Bijgehouden per tick: bij buy de bid, bij sell de ask |\n";
   t += "| mae_points | punten | Maximum Adverse Excursion: grootste verlies op papier tijdens de trade, vanaf de instapprijs, als positief getal |\n";
   t += "| bars_to_mfe | bars | hoeveel bars na de entry-bar de MFE bereikt werd (0 = nog in de bar van de entry). Bij een gelijke stand telt de eerste keer |\n";
   t += "| bars_to_mae | bars | hetzelfde voor de MAE |\n";
   t += "| mfe_atr / mae_atr | ATR | mfe_points en mae_points gedeeld door atr14_at_entry_points |\n";
   t += "| profit_gross_usd | rekeningvaluta | winst of verlies zonder kosten |\n";
   t += "| commission_usd | rekeningvaluta | commissie en kosten (negatief = kosten) |\n";
   t += "| swap_usd | rekeningvaluta | swap (rente) over de nachten dat de positie openstond |\n";
   t += "| profit_net_usd | rekeningvaluta | profit_gross_usd + commission_usd + swap_usd |\n";
   t += "| ci_at_entry | 0-100 | Choppiness Index (CI_Timeframe, CI_Period) op het moment van instappen, ook als UseCI uit staat. Lager = meer trend. Leeg = niet te berekenen |\n";
   t += "| er_at_entry | 0-1 | Efficiency Ratio (ER_Timeframe, ER_Period) op het moment van instappen, ook als UseER uit staat. Hoger = meer trend. Leeg = niet te berekenen |\n";
   t += "| balance_after_usd | rekeningvaluta | saldo direct na het sluiten van de trade |\n\n";
   t += "**Eenheid punt:** de kleinste prijsstap van het symbool (_Point). Bij XAUUSD met twee decimalen is 1 punt 0,01 prijseenheid, dus 30,00 prijsverschil is 3000 punten.\n\n";
   t += "**Rekenvoorbeeld MFE en MAE.** Een buy op 2000,00. Tijdens de trade komt de bid op zijn hoogst op 2030,00 en op zijn laagst op 1990,00; de trade sluit op 2010,00. ";
   t += "Dan is mfe_points = 3000 (30,00 / 0,01) en mae_points = 1000 (10,00 / 0,01). Was de ATR(14) bij entry 20,00 (2000 punten), ";
   t += "dan is mfe_atr = 1,5 en mae_atr = 0,5. De trade sloot dus 1000 punten in winst, terwijl er op het hoogtepunt 3000 punten winst te halen was. ";
   t += "Een trade die direct ongunstig begint, heeft dus een kleine MFE en een grote MAE. ";
   t += "Werd de hoogste bid van 2030,00 bijvoorbeeld 12 bars na de entry-bar bereikt, dan is bars_to_mfe = 12; met bars_to_mae kun je zien of het verlies vroeg of laat in de trade viel.\n\n";
   t += "Als de bot werd gestart terwijl er al een positie openstond (herstart), zijn signal_bar_time_server, signal_price, slippage, spread, ATR, MFE, MAE, bars_to_mfe en bars_to_mae leeg omdat de bot die niet kan kennen.\n\n";
   t += "## daily.csv\n\n";
   t += "Een regel per handelsdag (dag waarop er koersen binnenkwamen), met de stand op de laatste tick van die dag. ";
   t += "De laatste regel van een run is de eindstand op het moment dat de EA stopt (in de tester na het sluiten van een openstaande positie), en kan dus van een onvolledige dag zijn.\n\n";
   t += "| Kolom | Eenheid | Betekenis |\n|---|---|---|\n";
   t += "| run_id | | koppeling met runs.csv |\n";
   t += "| date | datum | handelsdag in servertijd (YYYY-MM-DD) |\n";
   t += "| balance_usd | rekeningvaluta | saldo (zonder open winst of verlies) |\n";
   t += "| equity_usd | rekeningvaluta | saldo plus open winst of verlies |\n";
   t += "| open_positions | aantal | open posities van deze bot |\n";
   return t;
  }
//+------------------------------------------------------------------+
