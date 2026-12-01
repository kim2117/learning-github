//+------------------------------------------------------------------+
//| GLOBAL ELITE AI FILTER V1.3                                      |
//| Historical-safe signal logger and forward outcome evaluator     |
//| ANALYSIS ONLY - NO TRADING                                       |
//+------------------------------------------------------------------+
#property strict
#property version   "1.30"
#property description "GLOBAL ELITE AI Filter V1.3 - analysis only, no orders"

input ENUM_TIMEFRAMES AnalysisTF = PERIOD_CURRENT;
input ENUM_TIMEFRAMES TrendTF = PERIOD_H1;
input int FastEMA = 20;
input int SlowEMA = 50;
input int RSIPeriod = 14;
input int ATRPeriod = 14;
input int StructureLookback = 10;
input double MinScore = 80.0;

// Session hours are explicitly interpreted in BROKER SERVER TIME.
// Adjust these four values if the broker server's UTC offset/DST changes.
input int LondonStartHour = 8;
input int LondonEndHour = 17;
input int NYStartHour = 13;
input int NYEndHour = 22;

input int OutcomeHorizonBars = 5;
input bool EvaluateOnlyQualifiedSignals = false;
input bool EnableCSVLogging = true;
input int MaxBarsPerTick = 100;
input int HistoryBarsToLoad = 2000;

int hFast=INVALID_HANDLE, hSlow=INVALID_HANDLE, hRSI=INVALID_HANDLE;
int hATR=INVALID_HANDLE, hHTFFast=INVALID_HANDLE, hHTFSlow=INVALID_HANDLE;
ENUM_TIMEFRAMES gTF=PERIOD_CURRENT;
string signalFile, outcomeFile, pendingFile, stateFile;
datetime lastProcessedBar=0;
datetime lastSeenCurrentBar=0;

struct SignalResult
{
   double trend,structure,momentum,pullback,volatility,session,confirmation,total;
};
struct PendingSignal
{
   datetime signalTime;
   int direction;
   double entryPrice,signalATR,score;
   int barsElapsed;
   double maxFavourable,maxAdverse;
   datetime lastUpdateTime; // prevents a retried candle being counted twice
};
PendingSignal pending[];

double Clamp(const double v,const double lo,const double hi)
{
   return MathMax(lo,MathMin(hi,v));
}
double Buf(const int handle,const int shift)
{
   double a[];
   ArraySetAsSeries(a,true);
   if(handle==INVALID_HANDLE || shift<0 || CopyBuffer(handle,0,shift,1,a)!=1)
      return EMPTY_VALUE;
   return a[0];
}
string Classify(const double s)
{
   if(s>=90) return "ELITE";
   if(s>=80) return "STRONG";
   if(s>=70) return "MODERATE";
   if(s>=60) return "WEAK";
   return "POOR";
}
string DirText(const int d) { return d>0 ? "BUY" : "SELL"; }

bool HasPending(const datetime t,const int d)
{
   for(int i=0;i<ArraySize(pending);i++)
      if(pending[i].signalTime==t && pending[i].direction==d) return true;
   return false;
}
void RemovePending(const int index)
{
   int n=ArraySize(pending);
   for(int j=index;j<n-1;j++) pending[j]=pending[j+1];
   ArrayResize(pending,n-1);
}

bool SaveState(const datetime t)
{
   if(!EnableCSVLogging) return true;
   ResetLastError();
   int f=FileOpen(stateFile,FILE_WRITE|FILE_TXT|FILE_COMMON);
   if(f==INVALID_HANDLE)
   {
      Print("V1.3 STATE ERROR: open failed, error ",GetLastError());
      return false;
   }
   FileWriteString(f,IntegerToString((long)t));
   FileFlush(f);
   bool ok=(GetLastError()==0);
   FileClose(f);
   return ok;
}
void LoadState()
{
   lastProcessedBar=0;
   if(!EnableCSVLogging) return;
   int f=FileOpen(stateFile,FILE_READ|FILE_TXT|FILE_COMMON);
   if(f==INVALID_HANDLE) return;
   string v=FileReadString(f);
   FileClose(f);
   if(v!="") lastProcessedBar=(datetime)StringToInteger(v);
}

bool SavePending()
{
   if(!EnableCSVLogging) return true;
   ResetLastError();
   int f=FileOpen(pendingFile,FILE_WRITE|FILE_CSV|FILE_COMMON,',');
   if(f==INVALID_HANDLE)
   {
      Print("V1.3 PENDING ERROR: save open failed, error ",GetLastError());
      return false;
   }
   FileWrite(f,"V1.3_PENDING","SignalTime","Direction","EntryPrice","SignalATR",
             "Score","BarsElapsed","MaxFavourable","MaxAdverse","LastUpdateTime");
   for(int i=0;i<ArraySize(pending);i++)
      FileWrite(f,"V1.3_PENDING",(long)pending[i].signalTime,pending[i].direction,
         DoubleToString(pending[i].entryPrice,_Digits),
         DoubleToString(pending[i].signalATR,_Digits),
         DoubleToString(pending[i].score,2),pending[i].barsElapsed,
         DoubleToString(pending[i].maxFavourable,_Digits),
         DoubleToString(pending[i].maxAdverse,_Digits),
         (long)pending[i].lastUpdateTime);
   FileFlush(f);
   bool ok=(GetLastError()==0);
   FileClose(f);
   return ok;
}
void LoadPending()
{
   ArrayResize(pending,0);
   if(!EnableCSVLogging) return;
   int f=FileOpen(pendingFile,FILE_READ|FILE_CSV|FILE_COMMON,',');
   if(f==INVALID_HANDLE) return;
   while(!FileIsEnding(f))
   {
      string tag=FileReadString(f);
      if(FileIsEnding(f)) break;
      string ts=FileReadString(f);
      string ds=FileReadString(f);
      string ps=FileReadString(f);
      string as=FileReadString(f);
      string ss=FileReadString(f);
      string bs=FileReadString(f);
      string fs=FileReadString(f);
      string ms=FileReadString(f);
      string us=FileReadString(f);
      if(tag!="V1.3_PENDING") continue; // skips header and unknown schema
      PendingSignal p;
      p.signalTime=(datetime)StringToInteger(ts);
      p.direction=(int)StringToInteger(ds);
      p.entryPrice=StringToDouble(ps);
      p.signalATR=StringToDouble(as);
      p.score=StringToDouble(ss);
      p.barsElapsed=(int)StringToInteger(bs);
      p.maxFavourable=StringToDouble(fs);
      p.maxAdverse=StringToDouble(ms);
      p.lastUpdateTime=(datetime)StringToInteger(us);
      if(p.signalTime<=0 || (p.direction!=1 && p.direction!=-1) ||
         p.entryPrice<=0 || p.signalATR<=0 || p.barsElapsed<0) continue;
      bool duplicate=false;
      for(int k=0;k<ArraySize(pending);k++)
         if(pending[k].signalTime==p.signalTime && pending[k].direction==p.direction)
            duplicate=true;
      if(!duplicate)
      {
         int n=ArraySize(pending);
         ArrayResize(pending,n+1);
         pending[n]=p;
      }
   }
   FileClose(f);
   Print("V1.3 restored pending evaluations: ",ArraySize(pending));
}

bool AppendSignal(const datetime t,SignalResult &b,SignalResult &s,
                  const double price,const double rsi,const double atr,
                  const double fast,const double slow,const double hf,const double hs)
{
   if(!EnableCSVLogging) return true;
   ResetLastError();
   int f=FileOpen(signalFile,FILE_READ|FILE_WRITE|FILE_CSV|FILE_COMMON,',');
   if(f==INVALID_HANDLE)
   {
      Print("V1.3 SIGNAL ERROR: open failed, error ",GetLastError());
      return false;
   }
   bool fresh=(FileSize(f)==0);
   FileSeek(f,0,SEEK_END);
   if(fresh)
      FileWrite(f,"SignalTime","Symbol","Timeframe","Close","RSI","ATR","FastEMA",
       "SlowEMA","HTFFastEMA","HTFSlowEMA","BUY_Score","SELL_Score",
       "BUY_Trend","BUY_Structure","BUY_Momentum","BUY_Pullback","BUY_Volatility",
       "BUY_Session","BUY_Confirmation","SELL_Trend","SELL_Structure",
       "SELL_Momentum","SELL_Pullback","SELL_Volatility","SELL_Session",
       "SELL_Confirmation","BUY_Class","SELL_Class","BUY_Qualified","SELL_Qualified");
   FileWrite(f,TimeToString(t,TIME_DATE|TIME_MINUTES),_Symbol,EnumToString(gTF),
      DoubleToString(price,_Digits),DoubleToString(rsi,4),DoubleToString(atr,_Digits),
      DoubleToString(fast,_Digits),DoubleToString(slow,_Digits),
      DoubleToString(hf,_Digits),DoubleToString(hs,_Digits),
      DoubleToString(b.total,2),DoubleToString(s.total,2),
      b.trend,b.structure,b.momentum,b.pullback,b.volatility,b.session,b.confirmation,
      s.trend,s.structure,s.momentum,s.pullback,s.volatility,s.session,s.confirmation,
      Classify(b.total),Classify(s.total),(b.total>=MinScore?1:0),(s.total>=MinScore?1:0));
   FileFlush(f);
   bool ok=(GetLastError()==0);
   FileClose(f);
   return ok;
}
bool AppendOutcome(PendingSignal &p,const datetime evalTime,const double exitPrice)
{
   if(!EnableCSVLogging) return true;
   ResetLastError();
   int f=FileOpen(outcomeFile,FILE_READ|FILE_WRITE|FILE_CSV|FILE_COMMON,',');
   if(f==INVALID_HANDLE)
   {
      Print("V1.3 OUTCOME ERROR: open failed, error ",GetLastError());
      return false;
   }
   bool fresh=(FileSize(f)==0);
   FileSeek(f,0,SEEK_END);
   if(fresh)
      FileWrite(f,"SignalTime","EvaluationTime","Symbol","Timeframe","Direction",
       "Score","Classification","Qualified","EntryPrice","ExitPrice","BarsEvaluated",
       "NetMovePrice","NetMoveATR","MaxFavourableATR","MaxAdverseATR",
       "Method","Outcome");
   double net=p.direction*(exitPrice-p.entryPrice);
   double netATR=net/p.signalATR;
   string outcome="FLAT";
   if(netATR>0.05) outcome="FAVOURABLE";
   else if(netATR< -0.05) outcome="UNFAVOURABLE";
   FileWrite(f,TimeToString(p.signalTime,TIME_DATE|TIME_MINUTES),
      TimeToString(evalTime,TIME_DATE|TIME_MINUTES),_Symbol,EnumToString(gTF),
      DirText(p.direction),DoubleToString(p.score,2),Classify(p.score),
      (p.score>=MinScore?1:0),DoubleToString(p.entryPrice,_Digits),
      DoubleToString(exitPrice,_Digits),p.barsElapsed,DoubleToString(net,_Digits),
      DoubleToString(netATR,4),DoubleToString(p.maxFavourable/p.signalATR,4),
      DoubleToString(p.maxAdverse/p.signalATR,4),
      "Fixed horizon close; not TP/SL barrier",outcome);
   FileFlush(f);
   bool ok=(GetLastError()==0);
   FileClose(f);
   if(ok) Print("V1.3 OUTCOME: ",DirText(p.direction)," score ",
      DoubleToString(p.score,1)," ",outcome," net ATR ",DoubleToString(netATR,2));
   return ok;
}

void ScoreSignal(const bool buy,SignalResult &s,MqlRates &r[],const int shift,
 const double fast,const double slow,const double fastPrev,const double rsi,
 const double rsiPrev,const double atr,const double atrAvg,
 const double htfFast,const double htfSlow)
{
   s.trend=0;s.structure=0;s.momentum=0;s.pullback=0;
   s.volatility=0;s.session=0;s.confirmation=0;s.total=0;
   double c=r[shift].close,o=r[shift].open,h=r[shift].high,l=r[shift].low;
   if(atr<=0 || atrAvg<=0) return;

   if(buy ? htfFast>htfSlow : htfFast<htfSlow) s.trend+=10;
   if(buy ? fast>slow : fast<slow) s.trend+=5;
   if(buy ? fast>fastPrev : fast<fastPrev) s.trend+=5;

   double sh=-DBL_MAX,sl=DBL_MAX;
   for(int j=shift+1;j<=shift+StructureLookback;j++)
   { sh=MathMax(sh,r[j].high); sl=MathMin(sl,r[j].low); }
   if(buy ? c>sh : c<sl) s.structure+=8;
   if(buy ? c>slow : c<slow) s.structure+=7;
   if(buy ? r[shift].low>r[shift+1].low : r[shift].high<r[shift+1].high)
      s.structure+=5;

   if(buy ? (rsi>=52 && rsi<=68) : (rsi>=32 && rsi<=48)) s.momentum+=5;
   if(buy ? rsi>rsiPrev : rsi<rsiPrev) s.momentum+=5;
   if(buy ? c>fast : c<fast) s.momentum+=5;

   double dist=MathAbs(c-fast)/atr;
   if(dist>=0.15 && dist<=1.0) s.pullback+=5;
   if(MathAbs(l-fast)<=0.35*atr || MathAbs(h-fast)<=0.35*atr) s.pullback+=5;
   if(buy ? (c>o && c>r[shift+1].close) : (c<o && c<r[shift+1].close))
      s.pullback+=5;

   double ratio=atr/atrAvg;
   if(ratio>=0.80 && ratio<=1.50) s.volatility+=4;
   if(ratio>=0.90 && ratio<=1.30) s.volatility+=3;
   if(ratio<1.80) s.volatility+=3;

   MqlDateTime tm; TimeToStruct(r[shift].time,tm);
   bool london=(tm.hour>=LondonStartHour && tm.hour<LondonEndHour);
   bool ny=(tm.hour>=NYStartHour && tm.hour<NYEndHour);
   if(london && ny) s.session=10;
   else if(london) s.session=5;
   else if(ny) s.session=3;
   else s.session=1;

   double range=h-l;
   if(range>0)
   {
      if(MathAbs(c-o)/range>=0.50) s.confirmation+=4;
      if(buy ? c>(l+range*0.65) : c<(l+range*0.35)) s.confirmation+=3;
      if(dist<=1.0) s.confirmation+=3;
   }
   s.total=Clamp(s.trend+s.structure+s.momentum+s.pullback+
      s.volatility+s.session+s.confirmation,0,100);
}

void UpdatePending(MqlRates &bar)
{
   for(int i=ArraySize(pending)-1;i>=0;i--)
   {
      if(bar.time<=pending[i].signalTime ||
         bar.time<=pending[i].lastUpdateTime) continue;
      pending[i].lastUpdateTime=bar.time;
      pending[i].barsElapsed++;
      if(pending[i].direction>0)
      {
         pending[i].maxFavourable=MathMax(pending[i].maxFavourable,bar.high-pending[i].entryPrice);
         pending[i].maxAdverse=MathMax(pending[i].maxAdverse,pending[i].entryPrice-bar.low);
      }
      else
      {
         pending[i].maxFavourable=MathMax(pending[i].maxFavourable,pending[i].entryPrice-bar.low);
         pending[i].maxAdverse=MathMax(pending[i].maxAdverse,bar.high-pending[i].entryPrice);
      }
      if(pending[i].barsElapsed>=OutcomeHorizonBars)
      {
         if(AppendOutcome(pending[i],bar.time,bar.close))
            RemovePending(i); // retain item for retry if output failed
      }
   }
}

bool RegisterPending(const datetime t,const int d,const double price,
                     const double atr,const double score)
{
   if((EvaluateOnlyQualifiedSignals && score<MinScore) || HasPending(t,d)) return true;
   PendingSignal p;
   p.signalTime=t;p.direction=d;p.entryPrice=price;p.signalATR=atr;p.score=score;
   p.barsElapsed=0;p.maxFavourable=0;p.maxAdverse=0;p.lastUpdateTime=0;
   int n=ArraySize(pending); ArrayResize(pending,n+1); pending[n]=p;
   return true;
}

bool ProcessBar(MqlRates &rates[],const int sh)
{
   double fast=Buf(hFast,sh),slow=Buf(hSlow,sh),fastPrev=Buf(hFast,sh+1);
   double rsi=Buf(hRSI,sh),rsiPrev=Buf(hRSI,sh+1),atr=Buf(hATR,sh);
   int htfShift=iBarShift(_Symbol,TrendTF,rates[sh].time,false);
   if(htfShift<0) return false;
   double hf=Buf(hHTFFast,htfShift),hs=Buf(hHTFSlow,htfShift);
   if(fast==EMPTY_VALUE || slow==EMPTY_VALUE || fastPrev==EMPTY_VALUE ||
      rsi==EMPTY_VALUE || rsiPrev==EMPTY_VALUE || atr==EMPTY_VALUE ||
      hf==EMPTY_VALUE || hs==EMPTY_VALUE || atr<=0) return false;

   double av=0;
   for(int k=0;k<20;k++)
   {
      double v=Buf(hATR,sh+k);
      if(v==EMPTY_VALUE || v<=0) return false;
      av+=v;
   }
   av/=20.0;
   SignalResult b,s;
   ScoreSignal(true,b,rates,sh,fast,slow,fastPrev,rsi,rsiPrev,atr,av,hf,hs);
   ScoreSignal(false,s,rates,sh,fast,slow,fastPrev,rsi,rsiPrev,atr,av,hf,hs);

   UpdatePending(rates[sh]);
   if(!AppendSignal(rates[sh].time,b,s,rates[sh].close,rsi,atr,fast,slow,hf,hs))
      return false;
   RegisterPending(rates[sh].time,1,rates[sh].close,atr,b.total);
   RegisterPending(rates[sh].time,-1,rates[sh].close,atr,s.total);

   if(!SavePending()) return false;
   if(!SaveState(rates[sh].time)) return false;
   lastProcessedBar=rates[sh].time;

   Print("V1.3 ANALYSIS ",TimeToString(rates[sh].time,TIME_DATE|TIME_MINUTES),
      " | BUY ",DoubleToString(b.total,1)," ",Classify(b.total),
      " | SELL ",DoubleToString(s.total,1)," ",Classify(s.total),
      " | pending ",ArraySize(pending)," | NO ORDERS");
   return true;
}

int OnInit()
{
   if(FastEMA<1 || SlowEMA<=FastEMA || RSIPeriod<1 || ATRPeriod<1 ||
      StructureLookback<2 || MinScore<0 || MinScore>100 ||
      OutcomeHorizonBars<1 || MaxBarsPerTick<1 || HistoryBarsToLoad<100 ||
      LondonStartHour<0 || LondonStartHour>23 || LondonEndHour<1 || LondonEndHour>24 ||
      NYStartHour<0 || NYStartHour>23 || NYEndHour<1 || NYEndHour>24 ||
      TrendTF==PERIOD_CURRENT)
   { Print("V1.3 ERROR: invalid input configuration."); return INIT_PARAMETERS_INCORRECT; }

   gTF=(AnalysisTF==PERIOD_CURRENT ? (ENUM_TIMEFRAMES)_Period : AnalysisTF);
   hFast=iMA(_Symbol,gTF,FastEMA,0,MODE_EMA,PRICE_CLOSE);
   hSlow=iMA(_Symbol,gTF,SlowEMA,0,MODE_EMA,PRICE_CLOSE);
   hRSI=iRSI(_Symbol,gTF,RSIPeriod,PRICE_CLOSE);
   hATR=iATR(_Symbol,gTF,ATRPeriod);
   hHTFFast=iMA(_Symbol,TrendTF,FastEMA,0,MODE_EMA,PRICE_CLOSE);
   hHTFSlow=iMA(_Symbol,TrendTF,SlowEMA,0,MODE_EMA,PRICE_CLOSE);
   if(hFast==INVALID_HANDLE || hSlow==INVALID_HANDLE || hRSI==INVALID_HANDLE ||
      hATR==INVALID_HANDLE || hHTFFast==INVALID_HANDLE || hHTFSlow==INVALID_HANDLE)
   { Print("V1.3 ERROR: indicator handle creation failed: ",GetLastError()); return INIT_FAILED; }

   string suffix=_Symbol+"_"+EnumToString(gTF);
   signalFile="GlobalElite_AI_Filter_V1_3_Signals_"+suffix+".csv";
   outcomeFile="GlobalElite_AI_Filter_V1_3_Outcomes_"+suffix+".csv";
   pendingFile="GlobalElite_AI_Filter_V1_3_Pending_"+suffix+".csv";
   stateFile="GlobalElite_AI_Filter_V1_3_State_"+suffix+".txt";
   LoadState(); LoadPending();

   Print("==================================================");
   Print("GLOBAL ELITE AI FILTER V1.3 INITIALIZED");
   Print("ANALYSIS ONLY - NO ORDERS WILL BE PLACED OR MODIFIED");
   Print("Symbol ",_Symbol," | Analysis ",EnumToString(gTF),
      " | Trend ",EnumToString(TrendTF));
   Print("Session hours use BROKER SERVER TIME; configure DST/offset manually.");
   Print("Outcome horizon ",OutcomeHorizonBars,
      " completed bars; fixed-horizon close outcome, NOT TP/SL labels.");
   Print("Catch-up limit ",MaxBarsPerTick," bars/tick; history request ",HistoryBarsToLoad);
   Print("Files use V1.3 names; V1.2.1 files and GE32 variables are untouched.");
   Print("Signals: Common\\Files\\",signalFile);
   Print("Outcomes: Common\\Files\\",outcomeFile);
   Print("Pending: Common\\Files\\",pendingFile);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   SavePending();
   if(hFast!=INVALID_HANDLE) IndicatorRelease(hFast);
   if(hSlow!=INVALID_HANDLE) IndicatorRelease(hSlow);
   if(hRSI!=INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hATR!=INVALID_HANDLE) IndicatorRelease(hATR);
   if(hHTFFast!=INVALID_HANDLE) IndicatorRelease(hHTFFast);
   if(hHTFSlow!=INVALID_HANDLE) IndicatorRelease(hHTFSlow);
   Print("GLOBAL ELITE AI FILTER V1.3 STOPPED. No orders placed or modified.");
}

void OnTick()
{
   datetime current=iTime(_Symbol,gTF,0);
   if(current<=0) return;
   // Continue catch-up on subsequent ticks even when the current candle is unchanged.
   MqlRates rates[];
   ArraySetAsSeries(rates,true);
   int need=HistoryBarsToLoad;
   if(need<StructureLookback+30) need=StructureLookback+30;
   int copied=CopyRates(_Symbol,gTF,0,need,rates);
   if(copied<StructureLookback+25) return;

   // First installation establishes a clean baseline instead of silently
   // fabricating a large historical sample. Subsequent restarts catch up.
   if(lastProcessedBar==0)
   {
      lastProcessedBar=rates[1].time;
      if(!SaveState(lastProcessedBar))
         Print("V1.3 WARNING: initial baseline state could not be saved.");
      lastSeenCurrentBar=current;
      Print("V1.3 baseline set at ",TimeToString(lastProcessedBar,TIME_DATE|TIME_MINUTES),
            ". New closed bars will now be processed.");
      return;
   }

   int processed=0;
   // CopyRates with AS_SERIES: highest index is oldest; iterate oldest to newest.
   for(int sh=copied-1;sh>=1 && processed<MaxBarsPerTick;sh--)
   {
      if(rates[sh].time<=lastProcessedBar) continue;
      if(sh+StructureLookback>=copied) continue;
      if(!ProcessBar(rates,sh))
      {
         Print("V1.3 processing paused at ",TimeToString(rates[sh].time,
            TIME_DATE|TIME_MINUTES),"; will retry on next tick.");
         break;
      }
      processed++;
   }
   lastSeenCurrentBar=current;
}
//+------------------------------------------------------------------+

