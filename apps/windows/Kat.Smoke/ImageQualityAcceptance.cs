using System.Diagnostics;
using System.Text.Json;
using Kat.Core;

internal static class ImageQualityAcceptance
{
    internal static readonly string[][] Phrases=[
        ["图书馆每天上午九点开放。","门票价格为十元。"],
        ["图书馆今天不开门。","门票价格不是十元，而是十二元。"],
        ["博物馆今天不开放。","门票价格为12.50元。"]
    ];
    internal static void Policy()
    {
        string[] source=Phrases[0];
        string first="Библиотека открывается ежедневно в девять часов утра.";
        string second="Цена билета — десять.";
        string whole=first+" Стоимость билета — десять юаней.";
        var aligned=ImageOverlayPolicy.Plan(whole,new[]{first,second},"Vox",source,"ru");
        if(!aligned.FullAligned||aligned.Association!="anchors"||aligned.Labels[1]!="Стоимость билета — десять юаней."||
            string.Join(" ",aligned.Labels)!=whole)throw new Exception("Contextual currency association was not retained verbatim.");
        string neg1="Библиотека сегодня не работает.",neg2="Цена билета — не десять, а двенадцать.";
        string negWhole=neg1+" Цена билетов — не десять юаней, а двенадцать юаней.";
        var neg=ImageOverlayPolicy.Plan(negWhole,new[]{neg1,neg2},"Vox",Phrases[1],"ru");
        if(!neg.FullAligned||string.Join(" ",neg.Labels)!=negWhole)throw new Exception("Contextual negative association failed.");
        void Reject(string full,string[] standalone,string[]? original=null,string language="ru")
        {
            var value=ImageOverlayPolicy.Plan(full,standalone,"Vox",original??source,language);
            if(value.FullAligned||value.Association!="independent"||!value.Labels.SequenceEqual(standalone))throw new Exception("Ambiguous/critical mismatch must remain explicit independent view.");
        }
        Reject("Стоимость билета — десять юаней. Библиотека открывается ежедневно в девять часов утра.",new[]{first,second});
        Reject("Стоимость билета — десять юаней. Стоимость билета — десять долларов.",new[]{second,second});
        Reject(neg1+" Цена билетов — десять юаней, а двенадцать юаней.",new[]{neg1,neg2},Phrases[1]);
        Reject(first+" Стоимость билета — 12,50 юаней.",new[]{first,"Цена билета — 10,50 юаней."});
        Reject(first+" Стоимость билета — десять долларов.",new[]{first,"Цена билета — десять юаней."});
        Reject(whole,new[]{first,second},new[]{"Heading","Price"});
        Reject(whole,new[]{first,second},source,"de");
        var exact=ImageOverlayPolicy.Plan(first+"\n"+second,new[]{first,second},"Index",source,"ru");
        if(!exact.FullAligned||exact.Association!="exact")throw new Exception("Exact Index line alignment failed.");
        Console.WriteLine("IMAGE_OVERLAY_POLICY_PASS actual source unchanged, currency/negative retained verbatim; reordering, repeated/ambiguous units, changed numbers/negation/currency, fragment/unknown target rejected.");
    }
    internal static async Task Compare()
    {
        using var vox=new VoxTranslator();using var index=new IndexTranslator();
        await vox.LoadAsync(VoxPackage.InstalledPath,CancellationToken.None);
        foreach(var pair in Phrases)await Run("Vox",pair,(s,t)=>vox.TranslateAsync(s,"zh","ru",_=>{},t));
        await vox.UnloadAsync();
        string backend=await IndexCapability.LoadForTranslationAsync(index,CancellationToken.None);
        foreach(var pair in Phrases)await Run("Index:"+backend,pair,(s,t)=>index.TranslateAsync(s,"zh","ru",_=>{},t));
        await index.UnloadAsync();Console.WriteLine("IMAGE_QUALITY_COMPARE_PASS");
    }
    private static async Task Run(string backend,string[] lines,Func<string,CancellationToken,Task<string>> translate)
    {
        var clock=Stopwatch.StartNew();
        var whole=await translate(string.Join("\n",lines),CancellationToken.None);
        var wholeMs=clock.Elapsed.TotalMilliseconds;
        var translated=new List<string>();var times=new List<double>();
        foreach(string line in lines){clock.Restart();translated.Add(await translate(line,CancellationToken.None));times.Add(clock.Elapsed.TotalMilliseconds);}
        var alignment=ImageOverlayPolicy.Plan(whole,translated,backend,lines,"ru");
        Console.WriteLine(JsonSerializer.Serialize(new{backend,lines,whole,wholeMs,perLine=translated,perLineMs=times,alignment.FullAligned,alignment.Association,overlay=alignment.Labels}));
        if(!alignment.FullAligned||!alignment.Labels[1].Contains("юан"))throw new Exception("Expected tested contextual currency retained.");
    }
}
