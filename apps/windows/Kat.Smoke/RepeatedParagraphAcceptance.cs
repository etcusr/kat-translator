using Kat.Core;
using System.Diagnostics;

internal static class RepeatedParagraphAcceptance
{
    internal static async Task Run(string path)
    {
        using var engine=new VoxTranslator();
        await engine.LoadAsync(path,default);
        const string separator="\r\n\r\n\t";
        const string example="The train leaves at nine.";
        string english=await engine.TranslateAsync(example,"en","ru",_=>{},default);
        if(!english.Any(c=>c is >= 'А' and <= 'я'))throw new Exception("No Russian translation.");
        string last="";
        var timed=new List<double>();
        string input=string.Join(separator,Enumerable.Repeat(example,6));
        string expected=string.Join(separator,Enumerable.Repeat(english,6));
        for(int i=0;i<3;i++){
            last="";
            var clock=Stopwatch.StartNew();
            string actual=await engine.TranslateAsync(input,"en","ru",value=>last=value,default);
            timed.Add(clock.Elapsed.TotalMilliseconds);
            if(last!=actual||actual!=expected)throw new Exception("A repeated paragraph or final draft changed.");
        }
        string[] variants=["Please pay 12 euros.","Please pay 13 euros.","Please pay 12 euros!",
            "Please pay 12 euros.","PLEASE PAY 12 EUROS.","Please pay 13 euros."];
        var reference=new List<string>();
        foreach(string text in variants)
            reference.Add(await engine.TranslateAsync(text,"en","ru",_=>{},default));
        string mixed=await engine.TranslateAsync(string.Join(separator,variants),"en","ru",value=>last=value,default);
        if(mixed!=string.Join(separator,reference)||mixed!=last)throw new Exception("Distinct paragraphs merged.");
        string reverse=await engine.TranslateAsync(english,"ru","en",_=>{},default);
        string both=await engine.TranslateAsync(english+separator+english,"ru","en",value=>last=value,default);
        if(both!=reverse+separator+reverse||last!=both)throw new Exception("Stale data on direction change.");
        Console.WriteLine($"REPEATED_PASS copies=6 trials=3 median_ms={timed.Order().ElementAt(1):F2} variants={variants.Length} reverse=ok");
    }
}
