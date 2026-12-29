using Kat.Desktop;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;

internal static class HistoryBrowserTests
{
    private static IEnumerable<DependencyObject> Descendants(DependencyObject root)
    {
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++){
            var child=VisualTreeHelper.GetChild(root,i);
            yield return child;
            foreach(var item in Descendants(child))yield return item;
        }
    }

    private static void Wait(Func<bool> done,string context)
    {
        var timer=Stopwatch.StartNew();
        do{
            Dispatcher.CurrentDispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);
            if(done())return;
            Thread.Sleep(10);
        }while(timer.ElapsedMilliseconds<10000);
        throw new TimeoutException("History browser: "+context);
    }

    internal static void Run(MainWindow main)
    {
        Storage();
        string full=string.Concat(Enumerable.Repeat("👨‍👩‍👧‍👦",HistoryPreview.Limit));
        if(HistoryPreview.Text(full)!=full||HistoryPreview.Text(full+" хвост")!=full+"…"||
            HistoryPreview.Text("а\r\nб\r\nв\r\nг")!="а б в г")
            throw new Exception("History preview damaged a grapheme or counted CRLF incorrectly.");

        var root=Directory.CreateTempSubdirectory("kat-history-browser-");
        try{
            var store=new HistoryFileStore(root.FullName);
            store.SaveOptions(new HistoryOptions(Text:true));
            for(int i=0;i<13;i++)
                if(!store.Record("Text","ru","en",i==0?full+" хвост":"текст "+i,i==11?"needle":"text "+i))
                    throw new Exception("Cannot seed isolated history.");
            var browser=new DesktopPanels(main,"History",history:store);
            try{
                browser.Show();
                IEnumerable<T> Find<T>(string prefix) where T:DependencyObject =>
                    Descendants(browser).OfType<T>().Where(x=>AutomationProperties.GetAutomationId(x).StartsWith(prefix,StringComparison.Ordinal));
                int Cards()=>Find<GroupBox>("HistoryEntry.").Count();
                void Click(string prefix){
                    var button=Find<Button>(prefix).Single();
                    if(!button.IsEnabled)throw new Exception("Disabled: "+prefix);
                    button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                }
                Wait(()=>Cards()==10,"first page");
                Click("HistoryNext");
                Wait(()=>Cards()==3,"last page");
                var search=Find<TextBox>("HistorySearch").Single();
                search.Text="unmatched";
                search.Text=" ХВОСТ ";
                Wait(()=>Cards()==1&&Find<Button>("HistoryExpand.").Any(),"match beyond preview");
                Click("HistoryExpand.");
                Wait(()=>Find<TextBox>("HistoryOriginal.").Single().Text==full+" хвост","full text");
                search.Text="NEEDLE";
                Wait(()=>Cards()==1&&Find<TextBox>("HistoryTranslation.").Single().Text=="needle","translation match");
                search.Text="unmatched";
                Wait(()=>Cards()==0&&Find<TextBlock>("HistoryNoMatches").Any(),"no results");
                Click("HistoryClearSearch");
                Wait(()=>Cards()==10,"reset page");
                search.Text="pending";
            }
            finally{browser.Close();}
            if(store.Entries().Count!=13)throw new Exception("Search changed stored history.");
        }
        finally{root.Delete(true);}
        Console.WriteLine("HISTORY_BROWSER_PASS paging, full-text search, Unicode, reset and close.");
    }

    private static void Storage()
    {
        var root=Directory.CreateTempSubdirectory("kat-history-storage-");
        try{
            var store=new HistoryFileStore(root.FullName);
            store.SaveOptions(new HistoryOptions(Text:true,RetainTranslatedAudio:true));
            const string original="Спасибо за помощь. 👋";
            var receipt=store.RecordTextAsync("ru","en",original,"Thank you.").GetAwaiter().GetResult();
            if(!receipt.saved||receipt.id==null||!store.SpeechEligible(receipt.id.Value,"Thank you.","en"))
                throw new Exception("Text completion lost optional speech eligibility.");
            string path=Path.Combine(root.FullName,"history.json");
            string json=File.ReadAllText(path);
            foreach(var encoding in new[]{System.Text.Encoding.Unicode,System.Text.Encoding.UTF8}){
                File.WriteAllText(path,json,encoding);
                if(store.Entries().Single().Original!=original)throw new Exception("Changed text with a byte order mark.");
            }
            File.WriteAllText(path,"[");
            if(store.RecordTextAsync("ru","en","текст","text").GetAwaiter().GetResult().saved||File.ReadAllText(path)!="[")
                throw new Exception("Overwrote invalid history.");
            var entries=Enumerable.Range(0,40).Select(i=>new HistoryEntry(Guid.NewGuid(),DateTimeOffset.UtcNow,"Text","ru","en",
                new string('я',6000),new string('a',12000))).ToArray();
            using(var output=File.Create(path))System.Text.Json.JsonSerializer.Serialize(output,entries);
            _=store.Entries();
            long start=GC.GetAllocatedBytesForCurrentThread();
            var reread=store.Entries();
            long bytes=GC.GetAllocatedBytesForCurrentThread()-start;
            if(reread.Count!=entries.Length||!entries.OrderByDescending(x=>x.Date).SequenceEqual(reread))
                throw new Exception("Streaming read changed history.");
            Console.WriteLine($"HISTORY_JSON_PASS rows={reread.Count} file_bytes={new FileInfo(path).Length} read_allocated_bytes={bytes}");
        }finally{root.Delete(true);}
    }
}
