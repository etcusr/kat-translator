using Kat.Core;
using System.Text;

internal static class WhisperRepairTests
{
    internal static void Run()
    {
        const string original="Поезд прибудет 22.18.16 октября.";
        const string spoken="Поезд прибудет. Двадцать два восемнадцать шестнадцатого октября.";
        const string repaired="Поезд прибудет 22:18, 16 октября.";
        int calls=0;
        string? Retry(){calls++;return spoken;}
        string Apply(string text,bool enabled=true,string language="ru",int count=30*16000)=>
            WhisperDateTimeRepair.Apply(text,language,count,enabled,Retry,default);

        string[] guarded=[
            "Поезд № 22.18.16 октября.", "Рейс №22.18.16 октября.", "Бронь # 22.18.16 октября.",
            "Заявка ID: 22.18.16 октября.", "Номер +22.18.16 октября.", "−22.18.16 октября.",
            "Заказ AB_22.18.16 октября.", "Версия 22.18.16 октября.", "Код 22.18.16 октября.",
            "Билет 214, поезд прибудет 22.18.16 октября.", "Поезд прибудет 22.18.16 октября 2026 года.",
            "Поезд прибудет 22.18.16 октября2.", "Встреча 22.18.31 апреля.", "Встреча 22.18.30 февраля.",
            "Встреча 22.18.16 октября, поезд 21.10.17 октября."
        ];
        foreach(var value in guarded)
            if(WhisperDateTimeRepair.NeedsRetry(value,"ru",true)||Apply(value)!=value)
                throw new Exception("Retried an identifier, impossible match or ambiguous date.");
        if(Apply(original,false)!=original||Apply(original,language:"en")!=original||
            Apply(original,count:30*16000+1)!=original||calls!=0)
            throw new Exception("Second decode ran without sufficient evidence.");
        if(Apply(original)!=repaired||calls!=1)
            throw new Exception("Expected exactly one verification at 30 seconds.");

        (string source,string evidence,string expected)[] cases=[
            ("Приезжаю 0.05.4\u00a0МАЯ!", "Приезжаю ноль ноль пять четве\u0308ртого мая.", "Приезжаю 0:05, 4 МАЯ!"),
            ("Встреча в 9-00-31 января.", "Встреча в девять ноль тридцать первого января.", "Встреча в 9:00, 31 января."),
            ("Встреча в 23.59.29 февраля.", "Встреча в двадцать три пятьдесят девять двадцать девятого февраля.", "Встреча в 23:59, 29 февраля."),
            ("Поезд № 22.18.16 октября.", "Поезд двадцать два восемнадцать шестнадцатого октября.", "Поезд № 22.18.16 октября."),
            ("𠀀 "+original,"𠀁 "+spoken,"𠀀 "+original),
            ("𠀀 "+original,"𠀀 "+spoken,"𠀀 "+repaired),
            (original,spoken.Replace("октября","ноября"),original),
            (original,spoken.Replace("прибудет","не прибудет"),original),
            (original,spoken.Replace("шестнадцатого","шестнадцать"),original),
            (original,spoken+"...",original)
        ];
        foreach(var (source,evidence,expected) in cases)
            if(WhisperDateTimeRepair.Repair(source,evidence)!=expected)
                throw new Exception("Wrong date/time correction for "+source);

        foreach(var error in new Exception[]{new InvalidDataException(),new DecoderFallbackException(),new EntryPointNotFoundException()})
            if(WhisperDateTimeRepair.Apply(original,"ru",16000,true,()=>throw error,default)!=original)
                throw new Exception("Failed optional retry lost the primary transcript.");
        foreach(bool fail in new[]{false,true}){
            using var cancel=new CancellationTokenSource();
            try{
                WhisperDateTimeRepair.Apply(original,"ru",16000,true,()=>{
                    cancel.Cancel();
                    if(fail)throw new InvalidDataException();
                    return spoken;
                },cancel.Token);
                throw new Exception("Late cancellation during date verification was ignored.");
            }
            catch(OperationCanceledException e) when(e.CancellationToken==cancel.Token){}
        }
        Console.WriteLine($"WHISPER_REPAIR_PASS guarded={guarded.Length} evidence={cases.Length} failure=3 late_cancel=2");
    }
}
