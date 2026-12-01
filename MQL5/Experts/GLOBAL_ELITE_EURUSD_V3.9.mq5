//+------------------------------------------------------------------+
//| GLOBAL ELITE EURUSD V3.9                                        |
//| Execution-Aware Precision Pullbacks + Entry Diagnostics          |
//| Adaptive Recovery | Exness MT5 - Demo Development                |
//+------------------------------------------------------------------+
#include <Trade/Trade.mqh>
CTrade trade;

//--- Normal risk management
input double RiskPercent = 0.25;
input double DailyLossLimit = 1.0;
input double OverallDrawdownLimit = 5.0;
input double PeakEquityDrawdownLimit = 3.0;
input double RewardRisk = 2.0;

//--- Recovery settings
input double RecoveryRiskPercent = 0.10;
input double RecoveryMaxAdditionalLoss = 1.0;
input int RecoveryCooldownHours = 24;
input double RecoveryResumePeakBuffer = 1.0;
input double RecoveryMinimumADX = 25.0;
input double RecoveryDIDifference = 5.0;

//--- Trading controls
input int MagicNumber = 26002;
input int MaxSpreadPoints = 30;
input int SlippagePoints = 20;

//--- Trend indicators
input int FastEMA = 20;
input int MediumEMA = 50;
input int SlowEMA = 200;

//--- Market filters
input int ADXPeriod = 14;
input double MinimumADX = 22.0;
input double MaximumADX = 45.0;
input double MinimumDIDifference = 2.0;
input int ATRPeriod = 14;
input double ATRMultiplier = 2.0;

//--- Entry-quality filters
input double MinimumCandleBodyATR = 0.20;
input bool RequirePreviousCandleBreak = false;
input bool UseRSIFilter = true;
input int RSIPeriod = 14;
input double BuyRSIMinimum = 52.0;
input double BuyRSIMaximum = 68.0;
input double SellRSIMinimum = 32.0;
input double SellRSIMaximum = 48.0;
input bool UseCandleCloseStrength = true;
input double MinimumCloseLocation = 0.65;

//--- Precision pullback filters
input double PullbackTouchToleranceATR = 0.15;
input double BuyPullbackMaxPenetrationATR = 0.35;
input double SellPullbackMaxPenetrationATR = 0.35;
input double MaximumEntryDistanceATR = 0.75;
input double MaximumSignalCandleRangeATR = 1.50;

//--- Indicator handles
int h4EMA50 = INVALID_HANDLE;
int h4EMA200 = INVALID_HANDLE;
int h1EMA20 = INVALID_HANDLE;
int h1EMA50 = INVALID_HANDLE;
int m15EMA20 = INVALID_HANDLE;
int h1ADX = INVALID_HANDLE;
int m15ATR = INVALID_HANDLE;
int m15RSI = INVALID_HANDLE;

//--- State
datetime lastBar = 0;

string dailyKey;
string overallKey;
string peakKey;
string recoveryModeKey;
string recoveryStartKey;
string recoveryEquityKey;
string permanentLockKey;

#define MODE_NORMAL   0
#define MODE_RECOVERY 1
#define MODE_LOCKED   2

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   if(_Period != PERIOD_M15)
      Print("V3.9: Attach this EA to an M15 chart.");

   if(RiskPercent <= 0.0 || RecoveryRiskPercent <= 0.0 ||
      RewardRisk <= 0.0 || ATRMultiplier <= 0.0 ||
      DailyLossLimit <= 0.0 || OverallDrawdownLimit <= 0.0 ||
      PeakEquityDrawdownLimit <= 0.0 ||
      RecoveryMaxAdditionalLoss <= 0.0 ||
      RecoveryCooldownHours < 0 ||
      RecoveryResumePeakBuffer < 0.0 ||
      RecoveryResumePeakBuffer >= 100.0 ||
      RecoveryMinimumADX < 0.0 ||
      RecoveryDIDifference < 0.0 ||
      MinimumCloseLocation < 0.50 ||
      MinimumCloseLocation > 1.0 ||
      BuyRSIMinimum < 0.0 || BuyRSIMinimum > 100.0 ||
      BuyRSIMaximum < 0.0 || BuyRSIMaximum > 100.0 ||
      SellRSIMinimum < 0.0 || SellRSIMinimum > 100.0 ||
      SellRSIMaximum < 0.0 || SellRSIMaximum > 100.0 ||
      BuyRSIMinimum >= BuyRSIMaximum ||
      SellRSIMinimum >= SellRSIMaximum ||
      MinimumADX < 0.0 || MaximumADX <= MinimumADX ||
      PullbackTouchToleranceATR < 0.0 ||
      BuyPullbackMaxPenetrationATR <= 0.0 ||
      SellPullbackMaxPenetrationATR <= 0.0 ||
      MaximumEntryDistanceATR <= 0.0 ||
      MaximumSignalCandleRangeATR <= 0.0 ||
      MinimumCandleBodyATR < 0.0)
   {
      Print("V3.9: Invalid input parameter.");
      return INIT_PARAMETERS_INCORRECT;
   }

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);

   h4EMA50 = iMA(_Symbol, PERIOD_H4, MediumEMA, 0,
                 MODE_EMA, PRICE_CLOSE);

   h4EMA200 = iMA(_Symbol, PERIOD_H4, SlowEMA, 0,
                  MODE_EMA, PRICE_CLOSE);

   h1EMA20 = iMA(_Symbol, PERIOD_H1, FastEMA, 0,
                 MODE_EMA, PRICE_CLOSE);

   h1EMA50 = iMA(_Symbol, PERIOD_H1, MediumEMA, 0,
                 MODE_EMA, PRICE_CLOSE);

   m15EMA20 = iMA(_Symbol, PERIOD_M15, FastEMA, 0,
                  MODE_EMA, PRICE_CLOSE);

   h1ADX = iADX(_Symbol, PERIOD_H1, ADXPeriod);

   m15ATR = iATR(_Symbol, PERIOD_M15, ATRPeriod);

   m15RSI = iRSI(_Symbol, PERIOD_M15, RSIPeriod, PRICE_CLOSE);

   if(h4EMA50 == INVALID_HANDLE ||
      h4EMA200 == INVALID_HANDLE ||
      h1EMA20 == INVALID_HANDLE ||
      h1EMA50 == INVALID_HANDLE ||
      m15EMA20 == INVALID_HANDLE ||
      h1ADX == INVALID_HANDLE ||
      m15ATR == INVALID_HANDLE ||
      m15RSI == INVALID_HANDLE)
   {
      Print("V3.9: Indicator initialization failed.");
      return INIT_FAILED;
   }

   // Preserve existing GE32 protection keys.
   string account =
      IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN));

   string prefix = "GE32_" + account + "_" +
                   IntegerToString(MagicNumber) + "_" + _Symbol;

   overallKey = prefix + "_INITIAL";
   peakKey = prefix + "_PEAK";
   recoveryModeKey = prefix + "_MODE";
   recoveryStartKey = prefix + "_RECOVERY_TIME";
   recoveryEquityKey = prefix + "_RECOVERY_EQUITY";
   permanentLockKey = prefix + "_PERMANENT_LOCK";

   dailyKey = prefix + "_DAY_" +
              IntegerToString((long)(TimeCurrent() / 86400));

   // Strategy Tester starts with fresh baselines.
   if(MQLInfoInteger(MQL_TESTER))
   {
      double startEquity = AccountInfoDouble(ACCOUNT_EQUITY);

      GlobalVariableSet(overallKey, startEquity);
      GlobalVariableSet(peakKey, startEquity);
      GlobalVariableSet(recoveryModeKey, MODE_NORMAL);
      GlobalVariableSet(recoveryStartKey, 0.0);
      GlobalVariableSet(recoveryEquityKey, 0.0);
      GlobalVariableSet(permanentLockKey, 0.0);
      GlobalVariableSet(dailyKey, startEquity);

      Print("V3.9 TESTER: Fresh risk baselines initialized.");
   }
   else
   {
      if(!GlobalVariableCheck(overallKey))
         GlobalVariableSet(overallKey,
                           AccountInfoDouble(ACCOUNT_EQUITY));

      if(!GlobalVariableCheck(peakKey))
         GlobalVariableSet(peakKey,
                           AccountInfoDouble(ACCOUNT_EQUITY));

      if(!GlobalVariableCheck(recoveryModeKey))
         GlobalVariableSet(recoveryModeKey, MODE_NORMAL);

      if(!GlobalVariableCheck(recoveryStartKey))
         GlobalVariableSet(recoveryStartKey, 0.0);

      if(!GlobalVariableCheck(recoveryEquityKey))
         GlobalVariableSet(recoveryEquityKey, 0.0);

      if(!GlobalVariableCheck(permanentLockKey))
         GlobalVariableSet(permanentLockKey, 0.0);

      if(!GlobalVariableCheck(dailyKey))
         GlobalVariableSet(dailyKey,
                           AccountInfoDouble(ACCOUNT_EQUITY));
   }

   Print("GLOBAL ELITE EURUSD V3.9 INITIALIZED | ",
         "Execution-aware entry checks | ",
         "Precision pullbacks | Adaptive recovery.");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Deinitialization                                                  |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(h4EMA50 != INVALID_HANDLE)
      IndicatorRelease(h4EMA50);

   if(h4EMA200 != INVALID_HANDLE)
      IndicatorRelease(h4EMA200);

   if(h1EMA20 != INVALID_HANDLE)
      IndicatorRelease(h1EMA20);

   if(h1EMA50 != INVALID_HANDLE)
      IndicatorRelease(h1EMA50);

   if(m15EMA20 != INVALID_HANDLE)
      IndicatorRelease(m15EMA20);

   if(h1ADX != INVALID_HANDLE)
      IndicatorRelease(h1ADX);

   if(m15ATR != INVALID_HANDLE)
      IndicatorRelease(m15ATR);

   if(m15RSI != INVALID_HANDLE)
      IndicatorRelease(m15RSI);
}

//+------------------------------------------------------------------+
//| Read indicator                                                   |
//+------------------------------------------------------------------+
bool ReadIndicator(int handle,
                   int buffer,
                   int shift,
                   double &value)
{
   double data[];
   ArraySetAsSeries(data, true);

   if(CopyBuffer(handle, buffer, shift, 1, data) != 1)
      return false;

   value = data[0];

   return true;
}

//+------------------------------------------------------------------+
//| Permanent lockout                                                 |
//+------------------------------------------------------------------+
void ActivatePermanentLock(string reason)
{
   GlobalVariableSet(permanentLockKey, 1.0);
   GlobalVariableSet(recoveryModeKey, MODE_LOCKED);

   Print("V3.9 PERMANENT LOCKOUT ACTIVATED | ",
         reason, " | Manual reset required.");
}

//+------------------------------------------------------------------+
//| Risk protection                                                   |
//+------------------------------------------------------------------+
bool RiskProtection()
{
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   if(GlobalVariableCheck(permanentLockKey) &&
      GlobalVariableGet(permanentLockKey) >= 1.0)
   {
      static bool lockMessagePrinted = false;

      if(!lockMessagePrinted)
      {
         Print("V3.9 RISK BLOCK: Permanent lockout active.");
         lockMessagePrinted = true;
      }

      return false;
   }

   string account =
      IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN));

   string prefix = "GE32_" + account + "_" +
                   IntegerToString(MagicNumber) + "_" + _Symbol;

   dailyKey = prefix + "_DAY_" +
              IntegerToString((long)(TimeCurrent() / 86400));

   if(!GlobalVariableCheck(dailyKey))
   {
      GlobalVariableSet(dailyKey, equity);

      Print("V3.9 NEW DAILY EQUITY BASELINE: ",
            DoubleToString(equity, 2));
   }

   double dailyStart = GlobalVariableGet(dailyKey);

   if(dailyStart <= 0.0)
      return false;

   double dailyLoss =
      (dailyStart - equity) / dailyStart * 100.0;

   if(dailyLoss >= DailyLossLimit)
   {
      Print("V3.9 DAILY LOSS LIMIT REACHED | Loss=",
            DoubleToString(dailyLoss, 2),
            "% | Limit=", DoubleToString(DailyLossLimit, 2), "%");

      return false;
   }

   if(!GlobalVariableCheck(overallKey))
      return false;

   double initialEquity = GlobalVariableGet(overallKey);

   if(initialEquity <= 0.0)
      return false;

   double overallLoss =
      (initialEquity - equity) / initialEquity * 100.0;

   if(overallLoss >= OverallDrawdownLimit)
   {
      ActivatePermanentLock("OVERALL DRAWDOWN LIMIT REACHED");

      Print("Initial Equity=", DoubleToString(initialEquity, 2),
            " | Current Equity=", DoubleToString(equity, 2),
            " | Drawdown=", DoubleToString(overallLoss, 2),
            "% | Limit=", DoubleToString(OverallDrawdownLimit, 2), "%");

      return false;
   }

   if(!GlobalVariableCheck(recoveryModeKey) ||
      !GlobalVariableCheck(peakKey))
      return false;

   int mode = (int)GlobalVariableGet(recoveryModeKey);

   if(mode == MODE_LOCKED)
      return false;

   double peakEquity = GlobalVariableGet(peakKey);

   if(peakEquity <= 0.0)
      return false;

   if(mode == MODE_NORMAL)
   {
      if(equity > peakEquity)
      {
         peakEquity = equity;
         GlobalVariableSet(peakKey, peakEquity);
      }

      double peakDrawdown =
         (peakEquity - equity) / peakEquity * 100.0;

      if(peakDrawdown >= PeakEquityDrawdownLimit)
      {
         GlobalVariableSet(recoveryModeKey, MODE_RECOVERY);
         GlobalVariableSet(recoveryStartKey, (double)TimeCurrent());
         GlobalVariableSet(recoveryEquityKey, equity);

         Print("V3.9 RECOVERY MODE ACTIVATED | Peak Equity=",
               DoubleToString(peakEquity, 2),
               " | Current Equity=", DoubleToString(equity, 2),
               " | Drawdown=", DoubleToString(peakDrawdown, 2),
               "% | Cooldown=", RecoveryCooldownHours, " hours.");

         return false;
      }

      return true;
   }

   if(mode == MODE_RECOVERY)
   {
      if(!GlobalVariableCheck(recoveryEquityKey) ||
         !GlobalVariableCheck(recoveryStartKey))
         return false;

      double recoveryEquity =
         GlobalVariableGet(recoveryEquityKey);

      double recoveryStart =
         GlobalVariableGet(recoveryStartKey);

      if(recoveryEquity <= 0.0 || recoveryStart <= 0.0)
         return false;

      double recoveryLoss =
         (recoveryEquity - equity) / recoveryEquity * 100.0;

      if(recoveryLoss >= RecoveryMaxAdditionalLoss)
      {
         ActivatePermanentLock(
            "MAXIMUM ADDITIONAL RECOVERY LOSS REACHED");

         Print("Recovery Starting Equity=",
               DoubleToString(recoveryEquity, 2),
               " | Current Equity=", DoubleToString(equity, 2),
               " | Additional Loss=", DoubleToString(recoveryLoss, 2),
               "% | Maximum=",
               DoubleToString(RecoveryMaxAdditionalLoss, 2), "%");

         return false;
      }

      double recoveryTarget =
         peakEquity * (1.0 - RecoveryResumePeakBuffer / 100.0);

      if(equity >= recoveryTarget)
      {
         GlobalVariableSet(recoveryModeKey, MODE_NORMAL);
         GlobalVariableSet(recoveryStartKey, 0.0);
         GlobalVariableSet(recoveryEquityKey, 0.0);

         Print("V3.9 RECOVERY COMPLETED | Current Equity=",
               DoubleToString(equity, 2),
               " | Previous Peak=", DoubleToString(peakEquity, 2));

         return true;
      }

      long elapsed =
         (long)TimeCurrent() - (long)recoveryStart;

      long requiredSeconds =
         (long)RecoveryCooldownHours * 3600;

      if(elapsed < requiredSeconds)
         return false;

      return true;
   }

   return false;
}

//+------------------------------------------------------------------+
//| Check open positions                                              |
//+------------------------------------------------------------------+
bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         return true;
   }

   return false;
}

//+------------------------------------------------------------------+
//| Calculate trading volume                                          |
//+------------------------------------------------------------------+
double CalculateVolume(ENUM_ORDER_TYPE type,
                       double entry,
                       double stop,
                       double riskPercent)
{
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   double riskMoney = equity * riskPercent / 100.0;
   double loss = 0.0;

   if(riskMoney <= 0.0 ||
      !OrderCalcProfit(type, _Symbol, 1.0,
                       entry, stop, loss))
      return 0.0;

   double lossPerLot = MathAbs(loss);

   if(lossPerLot <= 0.0)
      return 0.0;

   double volume = riskMoney / lossPerLot;

   double minimum =
      SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   double maximum =
      SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   double step =
      SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(step <= 0.0 || minimum <= 0.0 || maximum < minimum)
      return 0.0;

   volume = MathFloor((volume + 1e-10) / step) * step;

   if(volume < minimum)
      return 0.0;

   volume = MathMin(volume, maximum);

   return NormalizeDouble(volume, 8);
}

//+------------------------------------------------------------------+
//| Main trading function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   if(_Period != PERIOD_M15)
      return;

   // Risk protection remains active on every tick.
   if(!RiskProtection())
   {
      datetime blockedBar = iTime(_Symbol, PERIOD_M15, 0);

      static datetime lastRiskBlockMessage = 0;

      if(blockedBar > 0 &&
         blockedBar != lastRiskBlockMessage)
      {
         Print("V3.9 ENTRY PAUSED BY RISK CONTROL | ",
               "Check preceding Journal messages.");

         lastRiskBlockMessage = blockedBar;
      }

      return;
   }

   datetime bar = iTime(_Symbol, PERIOD_M15, 0);

   if(bar == 0 || bar == lastBar)
      return;

   lastBar = bar;

   if(HasOpenPosition())
      return;

   MqlTick tick;

   if(!SymbolInfoTick(_Symbol, tick))
      return;

   double spread = (tick.ask - tick.bid) / _Point;

   if(spread > MaxSpreadPoints)
   {
      Print("V3.9 SPREAD FILTER REJECTED | Spread=",
            DoubleToString(spread, 1),
            " | Maximum=", MaxSpreadPoints);

      return;
   }

   int mode = (int)GlobalVariableGet(recoveryModeKey);

   bool recoveryMode = (mode == MODE_RECOVERY);

   double riskToUse =
      recoveryMode ? RecoveryRiskPercent : RiskPercent;

   double minimumADX =
      recoveryMode ? RecoveryMinimumADX : MinimumADX;

   double requiredDIDifference =
      recoveryMode ? RecoveryDIDifference : MinimumDIDifference;

   //--- Indicator values
   double h4Fast, h4Slow;
   double h1Fast, h1FastPrevious, h1Medium;
   double emaCurrent, emaPrevious;
   double adx, plusDI, minusDI;
   double atr, atrPrevious, rsi;

   if(!ReadIndicator(h4EMA50, 0, 1, h4Fast) ||
      !ReadIndicator(h4EMA200, 0, 1, h4Slow) ||
      !ReadIndicator(h1EMA20, 0, 1, h1Fast) ||
      !ReadIndicator(h1EMA20, 0, 2, h1FastPrevious) ||
      !ReadIndicator(h1EMA50, 0, 1, h1Medium) ||
      !ReadIndicator(m15EMA20, 0, 1, emaCurrent) ||
      !ReadIndicator(m15EMA20, 0, 2, emaPrevious) ||
      !ReadIndicator(h1ADX, 0, 1, adx) ||
      !ReadIndicator(h1ADX, 1, 1, plusDI) ||
      !ReadIndicator(h1ADX, 2, 1, minusDI) ||
      !ReadIndicator(m15ATR, 0, 1, atr) ||
      !ReadIndicator(m15ATR, 0, 2, atrPrevious) ||
      !ReadIndicator(m15RSI, 0, 1, rsi))
   {
      Print("V3.9: Indicator data unavailable.");
      return;
   }

   if(atr <= 0.0 || atrPrevious <= 0.0)
      return;

   //--- Market strength
   bool adxAcceptable =
      adx >= minimumADX && adx <= MaximumADX;

   if(!adxAcceptable)
   {
      Print("V3.9 MARKET FILTER | ADX rejected: ",
            DoubleToString(adx, 2),
            " | Required range: ",
            DoubleToString(minimumADX, 2), " - ",
            DoubleToString(MaximumADX, 2));

      return;
   }

   //--- Previous closed candle information
   double close1 = iClose(_Symbol, PERIOD_M15, 1);
   double close2 = iClose(_Symbol, PERIOD_M15, 2);

   double open1 = iOpen(_Symbol, PERIOD_M15, 1);

   double high1 = iHigh(_Symbol, PERIOD_M15, 1);
   double low1 = iLow(_Symbol, PERIOD_M15, 1);

   double high2 = iHigh(_Symbol, PERIOD_M15, 2);
   double low2 = iLow(_Symbol, PERIOD_M15, 2);

   if(close1 == 0.0 || close2 == 0.0 ||
      open1 == 0.0 || high1 == 0.0 ||
      low1 == 0.0 || high2 == 0.0 || low2 == 0.0)
      return;

   //===============================================================
   // TREND ANALYSIS
   //===============================================================

   bool bullishTrend =
      h4Fast > h4Slow &&
      h1Fast > h1Medium &&
      h1Fast > h1FastPrevious;

   bool bearishTrend =
      h4Fast < h4Slow &&
      h1Fast < h1Medium &&
      h1Fast < h1FastPrevious;

   //===============================================================
   // PULLBACK ANALYSIS
   //===============================================================

   double buyTouchTolerance =
      atrPrevious * PullbackTouchToleranceATR;

   double buyMaximumPenetration =
      atrPrevious * BuyPullbackMaxPenetrationATR;

   bool bullishPullback =
      low2 <= (emaPrevious + buyTouchTolerance) &&
      low2 >= (emaPrevious - buyMaximumPenetration) &&
      close1 > emaCurrent &&
      close1 > open1;

   double sellTouchTolerance =
      atrPrevious * PullbackTouchToleranceATR;

   double sellMaximumPenetration =
      atrPrevious * SellPullbackMaxPenetrationATR;

   bool bearishPullback =
      high2 >= (emaPrevious - sellTouchTolerance) &&
      high2 <= (emaPrevious + sellMaximumPenetration) &&
      close1 < emaCurrent &&
      close1 < open1;

   //===============================================================
   // DIRECTIONAL MOVEMENT
   //===============================================================

   bool bullishDI =
      (plusDI - minusDI) >= requiredDIDifference;

   bool bearishDI =
      (minusDI - plusDI) >= requiredDIDifference;

   //===============================================================
   // CANDLE QUALITY
   //===============================================================

   double candleBody = MathAbs(close1 - open1);

   bool strongBullishCandle =
      close1 > open1 &&
      candleBody >= atr * MinimumCandleBodyATR;

   bool strongBearishCandle =
      close1 < open1 &&
      candleBody >= atr * MinimumCandleBodyATR;

   bool bullishBreak =
      !RequirePreviousCandleBreak || close1 > high2;

   bool bearishBreak =
      !RequirePreviousCandleBreak || close1 < low2;

   //===============================================================
   // RSI FILTER
   //===============================================================

   bool bullishRSI =
      !UseRSIFilter ||
      (rsi >= BuyRSIMinimum && rsi <= BuyRSIMaximum);

   bool bearishRSI =
      !UseRSIFilter ||
      (rsi >= SellRSIMinimum && rsi <= SellRSIMaximum);

   //===============================================================
   // CANDLE CLOSE STRENGTH
   //===============================================================

   double candleRange = high1 - low1;

   double closeLocation = 0.5;

   if(candleRange > 0.0)
      closeLocation = (close1 - low1) / candleRange;

   bool bullishCloseStrength =
      !UseCandleCloseStrength ||
      closeLocation >= MinimumCloseLocation;

   bool bearishCloseStrength =
      !UseCandleCloseStrength ||
      closeLocation <= (1.0 - MinimumCloseLocation);

   //===============================================================
   // V3.9 EXECUTION-AWARE ENTRY DISTANCE
   //===============================================================

   // BUY uses the actual current Ask price.
   double buyExecutionDistanceATR =
      MathAbs(tick.ask - emaCurrent) / atr;

   // SELL uses the actual current Bid price.
   double sellExecutionDistanceATR =
      MathAbs(tick.bid - emaCurrent) / atr;

   bool buyEntryNotExtended =
      buyExecutionDistanceATR <= MaximumEntryDistanceATR;

   bool sellEntryNotExtended =
      sellExecutionDistanceATR <= MaximumEntryDistanceATR;

   //===============================================================
   // SIGNAL CANDLE RANGE
   //===============================================================

   bool candleRangeAcceptable =
      candleRange > 0.0 &&
      candleRange <= atr * MaximumSignalCandleRangeATR;

   //===============================================================
   // FINAL SIGNALS
   //===============================================================

   bool buySignal =
      bullishTrend &&
      bullishPullback &&
      bullishDI &&
      strongBullishCandle &&
      bullishBreak &&
      bullishRSI &&
      bullishCloseStrength &&
      buyEntryNotExtended &&
      candleRangeAcceptable;

   bool sellSignal =
      bearishTrend &&
      bearishPullback &&
      bearishDI &&
      strongBearishCandle &&
      bearishBreak &&
      bearishRSI &&
      bearishCloseStrength &&
      sellEntryNotExtended &&
      candleRangeAcceptable;

   //===============================================================
   // DETAILED ENTRY DIAGNOSTICS
   //===============================================================

   Print("================================================");

   Print("V3.9 SIGNAL DIAGNOSTICS | ",
         recoveryMode ? "RECOVERY" : "NORMAL",
         " | Risk=", DoubleToString(riskToUse, 2), "%");

   Print("MARKET | ADX=", DoubleToString(adx, 2),
         " | RSI=", DoubleToString(rsi, 2),
         " | ATR=", DoubleToString(atr, _Digits));

   Print("TREND | BUY=", bullishTrend,
         " | SELL=", bearishTrend);

   Print("PULLBACK | BUY=", bullishPullback,
         " | SELL=", bearishPullback);

   Print("DIRECTION | BUY=", bullishDI,
         " | SELL=", bearishDI);

   Print("CANDLE BODY | BUY=", strongBullishCandle,
         " | SELL=", strongBearishCandle);

   Print("BREAK | BUY=", bullishBreak,
         " | SELL=", bearishBreak);

   Print("RSI FILTER | BUY=", bullishRSI,
         " | SELL=", bearishRSI);

   Print("CLOSE STRENGTH | BUY=", bullishCloseStrength,
         " | SELL=", bearishCloseStrength);

   Print("EXECUTION DISTANCE | BUY=",
         DoubleToString(buyExecutionDistanceATR, 2),
         " ATR | SELL=",
         DoubleToString(sellExecutionDistanceATR, 2),
         " ATR");

   Print("ENTRY DISTANCE FILTER | BUY=", buyEntryNotExtended,
         " | SELL=", sellEntryNotExtended);

   Print("CANDLE RANGE FILTER=", candleRangeAcceptable,
         " | Range ATR=",
         DoubleToString(candleRange / atr, 2));

   Print("FINAL SIGNAL | BUY=", buySignal,
         " | SELL=", sellSignal);

   Print("================================================");

   if(!buySignal && !sellSignal)
      return;

   //===============================================================
   // STOP LOSS AND TAKE PROFIT
   // Preserved from V3.8
   //===============================================================

   double stopDistance = atr * ATRMultiplier;

   int minimumStop =
      (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);

   stopDistance =
      MathMax(stopDistance, (minimumStop + 2) * _Point);

   //===============================================================
   // BUY EXECUTION
   //===============================================================

   if(buySignal)
   {
      double entry = tick.ask;

      double sl =
         NormalizeDouble(entry - stopDistance, _Digits);

      double tp =
         NormalizeDouble(entry + stopDistance * RewardRisk, _Digits);

      double lot =
         CalculateVolume(ORDER_TYPE_BUY, entry, sl, riskToUse);

      if(lot > 0.0)
      {
         bool result = trade.Buy(
            lot,
            _Symbol,
            0,
            sl,
            tp,
            "Global Elite V3.9 BUY"
         );

         Print("V3.9 BUY RESULT | Sent=", result,
               " | Volume=", DoubleToString(lot, 2),
               " | Entry=", DoubleToString(entry, _Digits),
               " | SL=", DoubleToString(sl, _Digits),
               " | TP=", DoubleToString(tp, _Digits),
               " | Risk=", riskToUse,
               "% | Retcode=", trade.ResultRetcode(),
               " | ", trade.ResultRetcodeDescription());
      }
      else
      {
         Print("V3.9 BUY SKIPPED | Volume below broker minimum ",
               "or risk calculation failed.");
      }
   }

   //===============================================================
   // SELL EXECUTION
   //===============================================================

   if(sellSignal)
   {
      double entry = tick.bid;

      double sl =
         NormalizeDouble(entry + stopDistance, _Digits);

      double tp =
         NormalizeDouble(entry - stopDistance * RewardRisk, _Digits);

      double lot =
         CalculateVolume(ORDER_TYPE_SELL, entry, sl, riskToUse);

      if(lot > 0.0)
      {
         bool result = trade.Sell(
            lot,
            _Symbol,
            0,
            sl,
            tp,
            "Global Elite V3.9 SELL"
         );

         Print("V3.9 SELL RESULT | Sent=", result,
               " | Volume=", DoubleToString(lot, 2),
               " | Entry=", DoubleToString(entry, _Digits),
               " | SL=", DoubleToString(sl, _Digits),
               " | TP=", DoubleToString(tp, _Digits),
               " | Risk=", riskToUse,
               "% | Retcode=", trade.ResultRetcode(),
               " | ", trade.ResultRetcodeDescription());
      }
      else
      {
         Print("V3.9 SELL SKIPPED | Volume below broker minimum ",
               "or risk calculation failed.");
      }
   }
}
//+------------------------------------------------------------------+
