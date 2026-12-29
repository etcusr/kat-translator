using Kat.Core;

namespace Kat.Smoke;

internal static class BoundaryAcceptance
{
    internal static void Overlap()
    {
        (string before,string after,string expected)[] cases=[
            ("Цена 1.2","12 рублей","12 рублей"),
            ("Температура −5","5 градусов","5 градусов"),
            ("amount .5","5 dollars","5 dollars"),
            ("Порог -3","3 процента","3 процента"),
            ("в 12:30","1230 единиц","1230 единиц"),
            ("Скидка 20%","20 билетов","20 билетов"),
            ("meet at A-12","A12 today","A12 today"),
            ("I can't","cant see","cant see"),
            ("Use C++","C next","C next"),
            ("make a résumé","résumé now","now"),
            ("один ДВА.","два, потом три","потом три"),
            ("до конца","до конца",""),
            ("one two","two   three\n  four","three\n  four"),
            ("..." ,"... ещё","... ещё"),
            ("слово","   ",""),
        ];
        int failed=0;
        foreach(var (before,after,expected) in cases){
            if(NemoRecognizer.NewWords(before,after,true)!=expected){
                Console.WriteLine($"OVERLAP_MISMATCH {before} / {after}");failed++;
            }
            if(NemoRecognizer.NewWords(before,after,false)!=after.Trim())throw new Exception("Pause removed a repeated word.");
        }
        if(failed!=0)throw new Exception($"Changed {failed} of {cases.Length} overlap cases.");
        (string before,string after,string expected)[] joins=[
            ("明天","开会。","明天开会。"),("一行目。","次です。","一行目。次です。"),
            ("東京で","会います","東京で会います"),("今天","，我们","今天，我们"),
            ("𠀀","今天","𠀀今天"),("我说","我说","我说我说"),("第 12","34 页","第 12 34 页"),
            ("API","v2","API v2"),("좋은","아침","좋은 아침"),("ещё","ещё","ещё ещё")
        ];
        foreach(var (before,after,expected) in joins){
            var transcript=new RecordingTranscript();
            transcript.Add(before,false);transcript.Add(after,false);
            if(transcript.Text!=expected)throw new Exception($"Spurious spacing or dropped speech: {expected}");
        }
        Console.WriteLine($"SPEECH_SPACING_PASS {joins.Length}");
        Console.WriteLine($"OVERLAP_PASS {cases.Length} boundaries, with and without forced overlap.");
    }

    internal static async Task LiteralText(string model)
    {
        using var engine=new VoxTranslator();
        await engine.LoadAsync(model,CancellationToken.None);
        string[] data=["https://example.org/how-to-order?order=AB-407&lang=en#section",
            "support+orders@example.org","004 007 010","−12.50%","09:05 – 12:45","2026-03-05","192.0.2.1:8080","📍 ✅",
            "https://example.org/invoice?a=2\r\nbill+b@example.org\t00042"];
        int matched=0;
        var clock=System.Diagnostics.Stopwatch.StartNew();
        foreach(var value in data){
            string output=await engine.TranslateAsync(value,"en","ru",_=>{},CancellationToken.None);
            if(value==output)matched++;
            else Console.WriteLine($"LITERAL_CHANGED {value} => {output}");
        }
        Console.WriteLine($"LITERAL_RESULTS {matched}/{data.Length} elapsed_ms={clock.Elapsed.TotalMilliseconds:F1}");
        var actual=await engine.TranslateAsync("Please do not cancel the order.\n\n"+string.Join("\n\n",data),
            "en","ru",_=>{},CancellationToken.None);
        if(matched!=data.Length||!actual.EndsWith("\n\n"+string.Join("\n\n",data),StringComparison.Ordinal)
           ||!actual.Any(c=>c is >= 'А' and <= 'я'))throw new Exception("Standalone information changed.");
    }

    internal static async Task Detect()
    {
        const string line="Pay 12 €.";
        var plan=RepeatedParagraphs.Plan(VoxTranslator.Paragraphs(line+"\n\n"+line))??throw new Exception("Missed duplicate.");
        var textBuffer=new System.Text.StringBuilder("one\n\n");
        int start=textBuffer.Length;
        if(plan.Append(line,textBuffer))throw new Exception("Used uncommitted text.");
        textBuffer.Append("Оплатите 12 €.");
        plan.Remember(line,textBuffer,start);
        foreach(string value in new[]{"pay 12 €.","Pay 13 €.","Pay 12 €!","Pay 12 $."})
            if(plan.Append(value,textBuffer))throw new Exception("Reused a different amount, case or punctuation.");
        textBuffer.Append("\r\n\r\n");
        if(!plan.Append(line,textBuffer)||textBuffer.ToString()!="one\n\nОплатите 12 €.\r\n\r\nОплатите 12 €."||
           RepeatedParagraphs.Plan(VoxTranslator.Paragraphs(line+"\n"+line))!=null||
           RepeatedParagraphs.Plan(new[]{line,"\n\n",line})!.Append(line,textBuffer))
            throw new Exception("Paragraph content, boundaries or request isolation changed.");
        var sample=TextLanguageDetector.Sample(new string('a',3999)+"😀 text",CancellationToken.None);
        if(sample.Length!=3999||sample.Any(char.IsSurrogate))throw new Exception("Cut a surrogate in the language sample.");
        if(TextLanguageDetector.Sample("Встреча\n<HTTPS://example.org>\tзавтра",CancellationToken.None)!="Встреча завтра")
            throw new Exception("Lost text adjacent to a link.");
        if(TextLanguageDetector.Sample("<https://example.org>Встреча https://example.org。请告诉我",CancellationToken.None)!="Встреча 请告诉我")
            throw new Exception("Stripped words touching links.");
        (string code,string text)[] phrases=[
            ("ru","Встречу перенесли на пятницу, пожалуйста, сообщите коллегам об изменении времени."),
            ("en","Please let me know when the train arrives at the station tomorrow morning."),
            ("de","Bitte teilen Sie uns mit, wann der Zug morgen am Bahnhof ankommt."),
            ("fr","Veuillez nous indiquer à quelle heure le train arrivera demain matin."),
            ("es","Por favor, avísame cuando el tren llegue a la estación mañana por la mañana."),
            ("zh","请告诉我明天早上火车几点到达车站。"),
        ];
        string[] prefixes=["",new string(' ',4100),string.Concat(Enumerable.Repeat("2026-12-29 17:30:12   0000 | ",148)),
            string.Concat(Enumerable.Repeat("https://example.org/downloads/notes/news-and-articles\n",16))];
        int correct=0,wrong=0;
        for(int i=0;i<prefixes.Length;i++){
            foreach(var (code,text) in phrases){
                var actual=await TextLanguageDetector.DetectAsync(prefixes[i]+text,CancellationToken.None);
                if(actual?.Code==code)correct++;
                else {if(actual!=null)wrong++;Console.WriteLine($"LID_CASE {i} {code} => {actual?.Code??"unknown"}");}
            }
        }
        Console.WriteLine($"LID_QUALITY {correct}/{phrases.Length*prefixes.Length}, wrong={wrong}");
        foreach(var input in new[]{"!","12345","chat","gift","😀","https://example.org/news-and-articles/downloads/last-week-in-the-world","https://example.org/article\n123 456 789"}){
            if(await TextLanguageDetector.DetectAsync(input,CancellationToken.None)!=null)throw new Exception("Ambiguous input accepted: "+input);
        }
        if(wrong!=0||correct!=phrases.Length*prefixes.Length)throw new Exception("Source language detection regression.");
    }
}
