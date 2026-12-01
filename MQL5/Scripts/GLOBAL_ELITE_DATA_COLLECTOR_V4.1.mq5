//+------------------------------------------------------------------+
//| GLOBAL ELITE DATA COLLECTOR V4.1                                 |
//| Historical M15 Feature + Forward-Outcome Export                  |
//| DATA COLLECTION ONLY - DOES NOT PLACE TRADES                     |
//| Exness MT5 / EURUSDm development                                 |
//+------------------------------------------------------------------+
#property strict
#property version   "4.10"
#property script_show_inputs

//--- Collection settings
input datetime FromDate = D'2025.01.01 00:00';
input datetime ToDate = 0;                 // 0 = current broker-server time
input int      MaxM15Bars = 60000;         // Maximum recent M15 bars to request
input int      ForwardHorizonBars = 16;    // 16 M15 bars = 4 hours
input string   OutputFileName = "GlobalElite_EURUSDm_M15_AI_Training.csv";

//--- Feature settings (kept aligned with the V3.9/V4.0 strategy defaults)
input int      FastEMA = 20;
input int      MediumEMA = 50;
input int      SlowEMA = 200;
input int      ADXPeriod = 14;
input int      ATRPeriod = 14;
input int      RSIPeriod = 14;

//--- Outcome-label settings: 1R stop and 2R target by default
input double   LabelStopATR = 2.0;
input double   LabelRewardRisk = 2.0;

//--- Indicator handles
int h4EMA50  = INVALID_HANDLE;
int h4EMA200 = INVALID_HANDLE;
int h1EMA20  = INVALID_HANDLE;
int h1EMA50  = INVALID_HANDLE;
int h1ADX    = INVALID_HANDLE;
int m15EMA20 = INVALID_HANDLE;
int m15ATR   = INVALID_HANDLE;
int m15RSI   = INVALID_HANDLE;

//+------------------------------------------------------------------+
//| Copy a complete indicator buffer into a series array            |
//+------------------------------------------------------------------+
bool LoadBuffer(const int handle,
                const int bufferNumber,
                const int count,
                double &values[])
{
   if(handle == INVALID_HANDLE || count <= 0)
      return false;

   ArrayResize(values, count);
   ArraySetAsSeries(values, true);

   int copied = CopyBuffer(handle, bufferNumber, 0, count, values);
   return (copied == count);
}

//+------------------------------------------------------------------+
//| Validate indicator output                                        |
//+------------------------------------------------------------------+
bool ValidValue(const double value)
{
   return MathIsValidNumber(value) && value != EMPTY_VALUE;
}

//+------------------------------------------------------------------+
//| Determine first barrier touched: 1=TP, 0=SL, -1=neither, -2=both |
//| If TP and SL occur in the same OHLC bar, outcome is ambiguous.   |
//+------------------------------------------------------------------+
int FirstHitBuy(const MqlRates &rates[],
                const int signalIndex,
                const int horizon,
                const double entry,
                const double stopDistance,
                const double targetDistance)
{
   const double stopPrice = entry - stopDistance;
   const double targetPrice = entry + targetDistance;

   for(int step = 1; step <= horizon; step++)
   {
      int idx = signalIndex - step;
      bool hitTP = (rates[idx].high >= targetPrice);
      bool hitSL = (rates[idx].low  <= stopPrice);

      if(hitTP && hitSL) return -2;
      if(hitTP) return 1;
      if(hitSL) return 0;
   }
   return -1;
}

int FirstHitSell(const MqlRates &rates[],
                 const int signalIndex,
                 const int horizon,
                 const double entry,
                 const double stopDistance,
                 const double targetDistance)
{
   const double stopPrice = entry + stopDistance;
   const double targetPrice = entry - targetDistance;

   for(int step = 1; step <= horizon; step++)
   {
      int idx = signalIndex - step;
      bool hitTP = (rates[idx].low  <= targetPrice);
      bool hitSL = (rates[idx].high >= stopPrice);

      if(hitTP && hitSL) return -2;
      if(hitTP) return 1;
      if(hitSL) return 0;
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Release all indicator handles                                    |
//+------------------------------------------------------------------+
void ReleaseHandles()
{
   if(h4EMA50  != INVALID_HANDLE) IndicatorRelease(h4EMA50);
   if(h4EMA200 != INVALID_HANDLE) IndicatorRelease(h4EMA200);
   if(h1EMA20  != INVALID_HANDLE) IndicatorRelease(h1EMA20);
   if(h1EMA50  != INVALID_HANDLE) IndicatorRelease(h1EMA50);
   if(h1ADX    != INVALID_HANDLE) IndicatorRelease(h1ADX);
   if(m15EMA20 != INVALID_HANDLE) IndicatorRelease(m15EMA20);
   if(m15ATR   != INVALID_HANDLE) IndicatorRelease(m15ATR);
   if(m15RSI   != INVALID_HANDLE) IndicatorRelease(m15RSI);
}

//+------------------------------------------------------------------+
//| Script entry                                                     |
//+------------------------------------------------------------------+
void OnStart()
{
   if(MaxM15Bars < 500 || ForwardHorizonBars < 1 ||
      ForwardHorizonBars >= MaxM15Bars - 32 ||
      LabelStopATR <= 0.0 || LabelRewardRisk <= 0.0 ||
      FastEMA < 2 || MediumEMA < 2 || SlowEMA < 2 ||
      ADXPeriod < 2 || ATRPeriod < 2 || RSIPeriod < 2 ||
      OutputFileName == "")
   {
      Print("V4.1 COLLECTOR ERROR: Invalid input settings.");
      return;
   }

   datetime endTime = (ToDate == 0 ? TimeCurrent() : ToDate);
   if(FromDate <= 0 || endTime <= FromDate)
   {
      Print("V4.1 COLLECTOR ERROR: ToDate must be later than FromDate.");
      return;
   }

   // Request extra bars for forward labels, prior-return features and EMA warm-up.
   int m15Request = MaxM15Bars + ForwardHorizonBars + 64;
   int h1Request  = (MaxM15Bars / 4) + 700;
   int h4Request  = (MaxM15Bars / 16) + 500;

   MqlRates m15Rates[];
   MqlRates h1Rates[];
   MqlRates h4Rates[];
   ArraySetAsSeries(m15Rates, true);
   ArraySetAsSeries(h1Rates, true);
   ArraySetAsSeries(h4Rates, true);

   Print("V4.1 COLLECTOR: Requesting historical bars for ", _Symbol,
         " | M15 bars requested=", m15Request);

   int m15Count = CopyRates(_Symbol, PERIOD_M15, 0, m15Request, m15Rates);
   int h1Count  = CopyRates(_Symbol, PERIOD_H1,  0, h1Request,  h1Rates);
   int h4Count  = CopyRates(_Symbol, PERIOD_H4,  0, h4Request,  h4Rates);

   if(m15Count <= ForwardHorizonBars + 32 || h1Count < 300 || h4Count < 300)
   {
      Print("V4.1 COLLECTOR ERROR: Insufficient price history. M15=", m15Count,
            " H1=", h1Count, " H4=", h4Count,
            ". Open the symbol/timeframes and allow MT5 to download history, then rerun.");
      return;
   }

   //--- Create indicators
   h4EMA50  = iMA(_Symbol, PERIOD_H4, MediumEMA, 0, MODE_EMA, PRICE_CLOSE);
   h4EMA200 = iMA(_Symbol, PERIOD_H4, SlowEMA,   0, MODE_EMA, PRICE_CLOSE);
   h1EMA20  = iMA(_Symbol, PERIOD_H1, FastEMA,   0, MODE_EMA, PRICE_CLOSE);
   h1EMA50  = iMA(_Symbol, PERIOD_H1, MediumEMA, 0, MODE_EMA, PRICE_CLOSE);
   h1ADX    = iADX(_Symbol, PERIOD_H1, ADXPeriod);
   m15EMA20 = iMA(_Symbol, PERIOD_M15, FastEMA, 0, MODE_EMA, PRICE_CLOSE);
   m15ATR   = iATR(_Symbol, PERIOD_M15, ATRPeriod);
   m15RSI   = iRSI(_Symbol, PERIOD_M15, RSIPeriod, PRICE_CLOSE);

   if(h4EMA50 == INVALID_HANDLE || h4EMA200 == INVALID_HANDLE ||
      h1EMA20 == INVALID_HANDLE || h1EMA50 == INVALID_HANDLE ||
      h1ADX == INVALID_HANDLE || m15EMA20 == INVALID_HANDLE ||
      m15ATR == INVALID_HANDLE || m15RSI == INVALID_HANDLE)
   {
      Print("V4.1 COLLECTOR ERROR: Failed to create one or more indicator handles.");
      ReleaseHandles();
      return;
   }

   //--- Indicator arrays, all indexed as time series: [0] = newest bar.
   double h4Fast[], h4Slow[], h1Fast[], h1Medium[];
   double adx[], plusDI[], minusDI[];
   double m15Fast[], atr[], rsi[];

   bool buffersOK =
      LoadBuffer(h4EMA50,  0, h4Count,  h4Fast)  &&
      LoadBuffer(h4EMA200, 0, h4Count,  h4Slow)  &&
      LoadBuffer(h1EMA20,  0, h1Count,  h1Fast)  &&
      LoadBuffer(h1EMA50,  0, h1Count,  h1Medium)&&
      LoadBuffer(h1ADX,    0, h1Count,  adx)     &&
      LoadBuffer(h1ADX,    1, h1Count,  plusDI)  &&
      LoadBuffer(h1ADX,    2, h1Count,  minusDI) &&
      LoadBuffer(m15EMA20, 0, m15Count, m15Fast) &&
      LoadBuffer(m15ATR,   0, m15Count, atr)     &&
      LoadBuffer(m15RSI,   0, m15Count, rsi);

   if(!buffersOK)
   {
      Print("V4.1 COLLECTOR ERROR: Indicator buffers are not fully calculated. ",
            "Wait for history/indicators to load, then rerun.");
      ReleaseHandles();
      return;
   }

   //--- Open a CSV in the MT5 shared Common\Files directory.
   int fileHandle = FileOpen(OutputFileName,
                             FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON,
                             ',');
   if(fileHandle == INVALID_HANDLE)
   {
      Print("V4.1 COLLECTOR ERROR: Cannot open output file. Error=", GetLastError());
      ReleaseHandles();
      return;
   }

   //--- CSV header. Feature columns use only information available at signal close.
   FileWrite(fileHandle,
      "symbol", "bar_time", "open", "high", "low", "close", "tick_volume", "spread_points",
      "m15_ema20_dist_atr", "m15_ema20_slope_atr", "atr_price", "atr_pct", "rsi14",
      "adx14_h1", "plus_di_h1", "minus_di_h1", "di_diff_h1",
      "h1_ema20_dist_atr", "h1_ema20_50_gap_atr", "h1_ema20_slope_atr",
      "h4_ema50_200_gap_atr", "h4_ema50_slope_atr",
      "trend_h4_bull", "trend_h1_bull", "trend_h4_bear", "trend_h1_bear",
      "body_signed_atr", "range_atr", "upper_wick_atr", "lower_wick_atr", "close_location",
      "return_1_atr", "return_4_atr", "return_8_atr", "return_16_atr",
      "entry_next_open",
      "fwd_return_4_atr", "fwd_return_8_atr", "fwd_return_horizon_atr",
      "mfe_buy_horizon_atr", "mae_buy_horizon_atr", "mfe_sell_horizon_atr", "mae_sell_horizon_atr",
      "buy_tp2r_before_sl1r_horizon", "sell_tp2r_before_sl1r_horizon");

   int rowsWritten = 0;
   int skippedRows = 0;
   // Walk chronologically from the oldest usable M15 bar towards the newest.
   int oldestIndex = m15Count - 17;
   int newestIndex = ForwardHorizonBars + 1;

   for(int i = oldestIndex; i >= newestIndex; i--)
   {
      datetime barTime = m15Rates[i].time;
      if(barTime < FromDate || barTime > endTime)
         continue;

      // Map the signal bar's close time to the last fully closed H1/H4 candles.
      datetime signalCloseTime = barTime + PeriodSeconds(PERIOD_M15);
      int h1ContainingShift = iBarShift(_Symbol, PERIOD_H1, signalCloseTime, false);
      int h4ContainingShift = iBarShift(_Symbol, PERIOD_H4, signalCloseTime, false);
      if(h1ContainingShift < 0 || h4ContainingShift < 0)
      {
         skippedRows++;
         continue;
      }

      int hs = h1ContainingShift + 1;
      int qs = h4ContainingShift + 1;
      if(hs + 1 >= h1Count || qs + 1 >= h4Count ||
         i + 16 >= m15Count || i + 1 >= m15Count)
      {
         skippedRows++;
         continue;
      }

      double currentATR = atr[i];
      if(!ValidValue(currentATR) || currentATR <= 0.0 ||
         !ValidValue(m15Fast[i]) || !ValidValue(m15Fast[i+1]) ||
         !ValidValue(rsi[i]) ||
         !ValidValue(adx[hs]) || !ValidValue(plusDI[hs]) || !ValidValue(minusDI[hs]) ||
         !ValidValue(h1Fast[hs]) || !ValidValue(h1Fast[hs+1]) ||
         !ValidValue(h1Medium[hs]) ||
         !ValidValue(h4Fast[qs]) || !ValidValue(h4Fast[qs+1]) || !ValidValue(h4Slow[qs]))
      {
         skippedRows++;
         continue;
      }

      const MqlRates signalBar = m15Rates[i];
      double candleRange = signalBar.high - signalBar.low;
      if(candleRange <= 0.0)
      {
         skippedRows++;
         continue;
      }

      double closeLocation = (signalBar.close - signalBar.low) / candleRange;
      double bodySignedATR = (signalBar.close - signalBar.open) / currentATR;
      double upperWickATR = (signalBar.high - MathMax(signalBar.open, signalBar.close)) / currentATR;
      double lowerWickATR = (MathMin(signalBar.open, signalBar.close) - signalBar.low) / currentATR;

      // Prior returns are measured from the signal close to earlier closed M15 closes.
      double ret1  = (signalBar.close - m15Rates[i+1].close)  / currentATR;
      double ret4  = (signalBar.close - m15Rates[i+4].close)  / currentATR;
      double ret8  = (signalBar.close - m15Rates[i+8].close)  / currentATR;
      double ret16 = (signalBar.close - m15Rates[i+16].close) / currentATR;

      // Next-bar open is the hypothetical entry price for all forward labels.
      double entry = m15Rates[i-1].open;
      double fwd4  = (m15Rates[i-4].close  - entry) / currentATR;
      double fwd8  = (m15Rates[i-8].close  - entry) / currentATR;
      double fwdHorizon = (m15Rates[i-ForwardHorizonBars].close - entry) / currentATR;

      double maxHigh = entry;
      double minLow = entry;
      for(int step = 1; step <= ForwardHorizonBars; step++)
      {
         int futureIndex = i - step;
         maxHigh = MathMax(maxHigh, m15Rates[futureIndex].high);
         minLow = MathMin(minLow, m15Rates[futureIndex].low);
      }

      double mfeBuy  = (maxHigh - entry) / currentATR;
      double maeBuy  = (entry - minLow) / currentATR;
      double mfeSell = (entry - minLow) / currentATR;
      double maeSell = (maxHigh - entry) / currentATR;

      double labelStopDistance = LabelStopATR * currentATR;
      double labelTargetDistance = labelStopDistance * LabelRewardRisk;
      int buyLabel = FirstHitBuy(m15Rates, i, ForwardHorizonBars,
                                 entry, labelStopDistance, labelTargetDistance);
      int sellLabel = FirstHitSell(m15Rates, i, ForwardHorizonBars,
                                   entry, labelStopDistance, labelTargetDistance);

      double diDiff = plusDI[hs] - minusDI[hs];
      double m15Slope = (m15Fast[i] - m15Fast[i+1]) / currentATR;
      double h1Slope = (h1Fast[hs] - h1Fast[hs+1]) / currentATR;
      double h4Slope = (h4Fast[qs] - h4Fast[qs+1]) / currentATR;

      bool h4Bull = (h4Fast[qs] > h4Slow[qs]);
      bool h1Bull = (h1Fast[hs] > h1Medium[hs]);
      bool h4Bear = (h4Fast[qs] < h4Slow[qs]);
      bool h1Bear = (h1Fast[hs] < h1Medium[hs]);

      FileWrite(fileHandle,
         _Symbol,
         TimeToString(barTime, TIME_DATE | TIME_MINUTES),
         DoubleToString(signalBar.open, _Digits),
         DoubleToString(signalBar.high, _Digits),
         DoubleToString(signalBar.low, _Digits),
         DoubleToString(signalBar.close, _Digits),
         (long)signalBar.tick_volume,
         (int)signalBar.spread,
         DoubleToString((signalBar.close - m15Fast[i]) / currentATR, 6),
         DoubleToString(m15Slope, 6),
         DoubleToString(currentATR, _Digits),
         DoubleToString((currentATR / signalBar.close) * 100.0, 6),
         DoubleToString(rsi[i], 4),
         DoubleToString(adx[hs], 4),
         DoubleToString(plusDI[hs], 4),
         DoubleToString(minusDI[hs], 4),
         DoubleToString(diDiff, 4),
         DoubleToString((h1Rates[hs].close - h1Fast[hs]) / currentATR, 6),
         DoubleToString((h1Fast[hs] - h1Medium[hs]) / currentATR, 6),
         DoubleToString(h1Slope, 6),
         DoubleToString((h4Fast[qs] - h4Slow[qs]) / currentATR, 6),
         DoubleToString(h4Slope, 6),
         (int)h4Bull, (int)h1Bull, (int)h4Bear, (int)h1Bear,
         DoubleToString(bodySignedATR, 6),
         DoubleToString(candleRange / currentATR, 6),
         DoubleToString(upperWickATR, 6),
         DoubleToString(lowerWickATR, 6),
         DoubleToString(closeLocation, 6),
         DoubleToString(ret1, 6),
         DoubleToString(ret4, 6),
         DoubleToString(ret8, 6),
         DoubleToString(ret16, 6),
         DoubleToString(entry, _Digits),
         DoubleToString(fwd4, 6),
         DoubleToString(fwd8, 6),
         DoubleToString(fwdHorizon, 6),
         DoubleToString(mfeBuy, 6),
         DoubleToString(maeBuy, 6),
         DoubleToString(mfeSell, 6),
         DoubleToString(maeSell, 6),
         buyLabel,
         sellLabel);

      rowsWritten++;
      if((rowsWritten % 1000) == 0)
         FileFlush(fileHandle);
   }

   FileFlush(fileHandle);
   FileClose(fileHandle);
   ReleaseHandles();

   Print("============================================================");
   Print("GLOBAL ELITE V4.1 DATA COLLECTION COMPLETE");
   Print("Symbol: ", _Symbol, " | M15 bars copied: ", m15Count);
   Print("Date range: ", TimeToString(FromDate, TIME_DATE), " to ",
         TimeToString(endTime, TIME_DATE));
   Print("Rows written: ", rowsWritten, " | Rows skipped: ", skippedRows);
   Print("Forward horizon: ", ForwardHorizonBars, " M15 bars");
   Print("Label rule: ", DoubleToString(LabelStopATR, 2), " ATR stop / ",
         DoubleToString(LabelRewardRisk, 2), "R target");
   Print("Output: Common\\Files\\", OutputFileName);
   Print("Label values: 1=TP first, 0=SL first, -1=no barrier hit, -2=both in same bar (ambiguous).");
   Print("DATA COLLECTION ONLY: No orders were placed or modified.");
   Print("============================================================");
}
//+------------------------------------------------------------------+

