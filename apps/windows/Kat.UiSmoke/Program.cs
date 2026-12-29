using Kat.Core;
using Kat.Desktop;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Threading;

internal static partial class Program
{
    static IEnumerable<DependencyObject> Descendants(DependencyObject root)
    {
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++){
            var child=VisualTreeHelper.GetChild(root,i);
            yield return child;
            foreach(var d in Descendants(child))yield return d;
        }
    }

    static void Flush()=>Dispatcher.CurrentDispatcher.Invoke(()=>{}, DispatcherPriority.ApplicationIdle);
    static void Check(bool success,string message){if(!success)throw new Exception(message);}
    static void Click(Button b)=>b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    static void Press(FrameworkElement element,Key key,bool repeat=false)
    {
        var e=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(element)!,0,key)
            {RoutedEvent=Keyboard.PreviewKeyDownEvent};
        // WPF normally marks repeats in KeyboardDevice before routing the key.
        if(repeat){
            const BindingFlags flags=BindingFlags.Instance|BindingFlags.NonPublic;
            if(typeof(KeyEventArgs).GetMethod("SetRepeat",flags) is {} mark)mark.Invoke(e,[true]);
            else typeof(KeyEventArgs).GetField("_repeat",flags)?.SetValue(e,true);
            if(!e.IsRepeat)throw new Exception("Could not synthesize WPF key repeat.");
        }
        element.RaiseEvent(e);
        Check(e.Handled,"Shortcut was not handled: "+key);
        Flush();
    }
    static int VisibleRows(FrameworkElement panel)=>Descendants(panel).OfType<Button>().Count(b=>
        AutomationProperties.GetAutomationId(b).StartsWith("LanguageChoice.",StringComparison.Ordinal)
        &&b.TranslatePoint(new Point(0,b.ActualHeight/2),panel).Y is double y && y>=0 && y<panel.ActualHeight);

    static void Picker()
    {
        var select=new LanguageSelect{ItemsSource=new[]{TextLanguageDetector.Automatic}.Concat(IndexLanguages.All)};
        var window=new Window{Content=select,Width=440,Height=235,WindowStartupLocation=WindowStartupLocation.CenterScreen};
        window.Show();Flush();
        var open=typeof(LanguageSelect).GetMethod("OnClick",BindingFlags.NonPublic|BindingFlags.Instance)!;
        var field=typeof(LanguageSelect).GetField("picker",BindingFlags.NonPublic|BindingFlags.Instance)!;
        var measurements=new List<double>();
        int changes=0,visible=0,realized=0;
        select.UserSelected+=(_,_)=>changes++;
        for(int i=0;i<6;i++){
            long allocated=GC.GetAllocatedBytesForCurrentThread();
            var timer=Stopwatch.StartNew();
            open.Invoke(select,null);Flush();
            var popup=(Popup)field.GetValue(select)!;
            var panel=(FrameworkElement)popup.Child;
            double opened=timer.Elapsed.TotalMilliseconds;
            var search=Descendants(panel).OfType<TextBox>().Single();
            visible=VisibleRows(panel);
            realized=Descendants(panel).OfType<Button>().Count(b=>AutomationProperties.GetAutomationId(b).StartsWith("LanguageChoice."));
            timer.Restart();
            foreach(string query in new[]{"r","ru","rus","","zzzzzzzz","рус","русский"}){
                search.Text=query;Flush();
            }
            double elapsed=timer.Elapsed.TotalMilliseconds;
            long bytes=GC.GetAllocatedBytesForCurrentThread()-allocated;
            Console.WriteLine($"PICKER rows={realized} visible={visible} open_ms={opened:F1} search_ms={elapsed:F1} allocated_bytes={bytes}");
            if(i!=0)measurements.Add(elapsed);
            var choice=Descendants(panel).OfType<Button>().Single(b=>AutomationProperties.GetAutomationId(b)=="LanguageChoice.ru");
            if(i%2==0)Click(choice);
            else{
                search.Text="RU";Flush();
                var enter=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(search)!,0,Key.Enter){RoutedEvent=Keyboard.PreviewKeyDownEvent};
                search.RaiseEvent(enter);
                Check(enter.Handled,"Exact code + Enter was not accepted.");
            }
            Flush();
            Check(!popup.IsOpen&&select.SelectedItem is Language{Code:"ru"}&&changes==i+1,"Russian selection failed.");
        }
        Console.WriteLine($"PICKER median_search_ms={measurements.Order().ElementAt(2):F1}");
        open.Invoke(select,null);Flush();
        var lastPopup=(Popup)field.GetValue(select)!;
        var list=Descendants(lastPopup.Child).OfType<ItemsControl>().Single(c=>c.Items.Count>100);
        var viewer=Descendants(list).OfType<ScrollViewer>().First();
        viewer.ScrollToEnd();Flush();
        Check(viewer.VerticalOffset>0&&VisibleRows((FrameworkElement)lastPopup.Child)>0,"No choices at end of catalog.");
        var box=Descendants(lastPopup.Child).OfType<TextBox>().Single();
        box.Text="not-a-language-123";Flush();
        Check(!Descendants(lastPopup.Child).Any(c=>AutomationProperties.GetAutomationId(c)=="LanguageChoice.ru"),"Old result survived empty search.");
        box.Text="русский";Flush();
        Check(viewer.VerticalOffset==0&&VisibleRows((FrameworkElement)lastPopup.Child)==1,"Filtered results not reachable.");
        var single=list.ItemsSource;
        box.Text="русски";Flush();
        Check(ReferenceEquals(single,list.ItemsSource),"Rebuilt identical search results.");
        box.Text="РУССКИЙ";Flush();
        Check(ReferenceEquals(single,list.ItemsSource),"Rebuilt results after a case-only edit.");
        lastPopup.IsOpen=false;
        // The visible results stay the same here. Enter must become active
        // only after the name is unambiguous, even without rebuilding rows.
        select.ItemsSource=new Language[]{new("de","German","Deutsch"),new("en","German examples","Example")};
        open.Invoke(select,null);Flush();
        var exactPopup=(Popup)field.GetValue(select)!;
        var edit=Descendants(exactPopup.Child).OfType<TextBox>().Single();
        edit.Text="Germa";Flush();
        var ambiguous=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(edit)!,0,Key.Enter){RoutedEvent=Keyboard.PreviewKeyDownEvent};
        edit.RaiseEvent(ambiguous);Flush();
        Check(exactPopup.IsOpen&&changes==6,"Selected an ambiguous substring.");
        edit.Text="German";Flush();
        Press(edit,Key.Enter);
        Check(!exactPopup.IsOpen&&changes==7&&select.SelectedItem is Language{Code:"de"},"Full language name not selected.");
        window.Close();
        Check(visible>=3&&realized<50,"Compact window hides language choices or builds the entire catalog.");
    }

    static void CompletedText(MainWindow main)
    {
        // Seed the last completed result as if a two-way request were reversed.
        // No real text, weights, playback, credentials or clipboard needed.
        const BindingFlags flags=BindingFlags.Instance|BindingFlags.NonPublic;
        void Seed()
        {
            var window=typeof(MainWindow);
            window.GetField("finalText",flags)!.SetValue(main,"Hello");
            window.GetField("finalLanguage",flags)!.SetValue(main,"en");
            if(window.GetField("finalSource",flags) is {} source)
                source.SetValue(main,Activator.CreateInstance(source.FieldType,"ru","en","ru"));
            main.ResultText.Text="Hello";main.CopyButton.IsEnabled=true;
        }
        main.SourceLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="en");
        main.TargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="ru");
        main.SourceText.Text="Привет";
        Seed();
        main.SourceText.AppendText("!");
        Check(!main.CopyButton.IsEnabled&&!main.ResultShareButton.IsEnabled&&main.ResultText.Text=="",
            "A changed main draft could still copy the old translation.");
        Seed();
        main.TargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="ru");
        Check(main.CopyButton.IsEnabled&&main.SourceLabel.Text=="rus"&&main.ResultLabel.Text=="eng",
            "Reselecting the same pair lost the actual translation direction.");
        if(main.VoiceModeButton.IsEnabled){
            Click(main.VoiceModeButton);Flush();
            main.TargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="de");
            Click(main.TextModeButton);Flush();
            Check(main.CopyButton.IsEnabled&&main.ResultText.Text=="Hello"&&main.CurrentTargetCode=="ru"&&
                main.SourceLabel.Text=="rus"&&main.ResultLabel.Text=="eng","Switching modes dropped the saved text or direction.");
            Console.WriteLine("MODE_RESTORE_PASS");
        }
        main.TargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="de");
        Check(!main.CopyButton.IsEnabled&&main.ResultText.Text==""&&main.SourceLabel.Text=="eng",
            "The main result survived a language change.");
        main.SourceText.Clear();
    }

    static void QuickRetry(VoxTranslator engine,WhisperRecognizer recognizer)
    {
        bool fail=false;
        var popup=new QuickWindow(engine,recognizer,false,"Hello",null,null,externalLaunch:true,
            access:TranslationAccess.Online,approved:true,remoteConnected:()=>true,
            remoteTranslate:(text,from,to,draft,cancel)=>fail
                ?Task.FromException<PlanTextResult>(new PlanException(PlanProblem.Network))
                :Task.FromResult(new PlanTextResult(from.Code,"Привет","fixture",false,0,0)));
        popup.Show();Flush();
        popup.QuickAutoCopy.IsChecked=false;
        popup.QuickSourceLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="en");
        popup.QuickTargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="ru");
        void Run(){
            Click(popup.QuickTranslate);
            var timer=Stopwatch.StartNew();
            do{Flush();if(timer.ElapsedMilliseconds>10000)throw new TimeoutException("Quick retry did not finish.");}
            while(!popup.QuickTranslate.IsEnabled);
        }
        Run();
        Check(popup.QuickCopy.IsEnabled&&popup.QuickResultText.Text=="Привет","No quick fixture result.");
        fail=true;Run();
        Check(popup.QuickCopy.IsEnabled&&popup.QuickResultText.Text=="Привет","Retry lost the unchanged result.");
        popup.QuickSourceText.AppendText("!");
        Check(!popup.QuickCopy.IsEnabled&&popup.QuickResultText.Text=="","Quick edit retained a stale translation.");
        popup.QuickSourcePanel.IsExpanded=false;
        Run();
        Check(popup.QuickSourcePanel.IsExpanded&&popup.QuickTranslate.IsVisible&&popup.QuickTranslate.IsEnabled&&
            popup.QuickSourceText.Text=="Hello!"&&!popup.QuickCopy.IsEnabled,"Quick selection failed without a usable retry.");
        fail=false;Run();
        popup.QuickSourcePanel.IsExpanded=false;
        Click(popup.QuickSwap);Flush();
        Check(popup.QuickSourcePanel.IsExpanded&&!popup.QuickCopy.IsEnabled&&popup.QuickResultText.Text==""&&
            popup.QuickSourceLanguage.SelectedItem is Language{Code:"ru"},"Quick swap kept the old result.");
        popup.Close();Flush();
        Console.WriteLine("RESULTS_PASS edit, changed pair, reversed direction, retry, swap.");
    }

    static void TextRouting(VoxTranslator engine,WhisperRecognizer recognizer)
    {
        if(!TextLanguageDetector.Available)return;
        int remoteCalls=0;
        var requests=new List<QuickSetupRequest>();
        var popup=new QuickWindow(engine,recognizer,false,null,null,null,externalLaunch:true,
            access:TranslationAccess.Automatic,approved:true,remoteConnected:()=>true,
            remoteTranslate:(text,from,to,draft,cancel)=>{
                remoteCalls++;
                return Task.FromResult(new PlanTextResult("ru","Hello","fixture",false,0,0));
            },
            requestSetup:request=>{requests.Add(request);return Task.CompletedTask;},
            translationResolver:(from,to)=>TranslationModelRouting.Resolve(TranslationModelPreference.Auto,from,to,new(true,true,false,false)));
        popup.Show();Flush();
        popup.QuickAutoCopy.IsChecked=false;
        popup.QuickSourceLanguage.SelectedItem=TextLanguageDetector.Automatic;
        popup.QuickTargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="en");
        void Run(string input)
        {
            popup.QuickSourceText.Text=input;
            Click(popup.QuickTranslate);
            var clock=Stopwatch.StartNew();
            do{Flush();if(clock.Elapsed>TimeSpan.FromSeconds(15))throw new TimeoutException("Automatic text route did not finish.");}
            while(!popup.QuickTranslate.IsEnabled);
        }
        Run("https://example.org/invoice?order=42\r\nbill@example.org\t00042");
        Check(remoteCalls==0&&requests.Count==0&&!engine.IsLoaded&&popup.QuickCopy.IsEnabled&&
            popup.QuickResultText.Text==popup.QuickSourceText.Text,"Data-only list invoked a model, setup or network.");
        Run("  Please tell me where to find the nearest railway station.\r\n");
        Check(remoteCalls==0&&requests.Count==0&&!engine.IsLoaded&&popup.QuickCopy.IsEnabled&&
            popup.QuickResultText.Text==popup.QuickSourceText.Text,"Same-language input was changed, sent or requested a model.");
        Run("Подскажите, пожалуйста, где находится ближайшая железнодорожная станция?");
        Check(remoteCalls==1&&requests.Count==0&&popup.QuickResultText.Text=="Hello","Compatible automatic pair missed the online route.");
        if(IndexTranslator.RuntimeAvailable){
            Run("Helsinki on Suomen pääkaupunki ja maan suurin kaupunki. Huomenna matkustamme junalla Tampereelle.");
            Check(remoteCalls==1&&requests.Count==1&&requests[0]==new QuickSetupRequest("fi","en",false,true,true)&&
                popup.QuickSourceLanguage.SelectedItem is Language{Code:"auto"}&&popup.QuickSourceText.Text.StartsWith("Helsinki")&&
                !popup.QuickCopy.IsEnabled,"Automatic Finnish text did not request the right model or lost the draft.");
        }
        popup.Close();Flush();
        Console.WriteLine($"QUICK_ROUTE_PASS remote={remoteCalls} setup={requests.Count}");
    }

    static void QuickKeys(VoxTranslator engine,WhisperRecognizer recognizer)
    {
        int calls=0,cancels=0;
        var popup=new QuickWindow(engine,recognizer,false,"Selected text",null,null,externalLaunch:true,
            shortcuts:HotkeyPreferences.Defaults,access:TranslationAccess.Online,approved:true,remoteConnected:()=>true,
            remoteTranslate:(text,from,to,draft,cancel)=>{
                calls++;
                var wait=new TaskCompletionSource<PlanTextResult>();
                cancel.Register(()=>{cancels++;wait.TrySetCanceled(cancel);});
                return wait.Task;
            });
        popup.Show();Flush();
        popup.QuickAutoCopy.IsChecked=false;
        popup.QuickSourceLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="en");
        popup.QuickTargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="ru");
        popup.QuickSourcePanel.IsExpanded=false;
        var work=SystemParameters.WorkArea;
        popup.Height=235;popup.Top=work.Bottom-240;Flush();
        var expand=popup.FindName("QuickExpandSource") as Button;
        Check(expand?.IsVisible==true,"No way to access the selected original.");
        Click(expand!);Flush();
        Check(popup.QuickSourceText.IsVisible&&popup.QuickSourceText.Text=="Selected text"&&
            popup.QuickTranslate.IsVisible&&popup.Top+popup.ActualHeight<=work.Bottom+1&&calls==0,
            "Expanding the selected original changed it, translated it or hid controls below the screen.");
        Press(popup.QuickSourceText,Key.Enter,true);
        Check(calls==0,"A repeated Enter submitted text.");
        Press(popup.QuickSourceText,Key.Enter);
        Check(calls==1&&popup.QuickCancel.IsVisible,"Enter did not start a single request.");
        Press(popup.QuickSourceText,Key.Escape);
        Check(cancels==1&&popup.IsVisible&&popup.QuickTranslate.IsEnabled&&popup.QuickSourceText.Text=="Selected text",
            "Escape closed the active quick draft instead of cancelling.");
        Press(popup.QuickSourceText,Key.Escape,true);
        Check(popup.IsVisible,"Held Escape closed the recovered draft.");
        Press(popup.QuickSourceText,Key.Enter);
        popup.Close();Flush();
        Check(calls==2&&cancels==2&&!popup.IsVisible,"Quick close did not finish its pending request.");
        Console.WriteLine("QUICK_KEYS_PASS original, bottom edge, Enter, Escape, held keys.");
    }

    static void CloseDuringWork(MainWindow window)
    {
        // Drive the same inline continuation that can run inside Cancel().
        const BindingFlags flags=BindingFlags.Instance|BindingFlags.NonPublic;
        var field=window.GetType().GetField("active",flags)!;
        using var token=new CancellationTokenSource();
        field.SetValue(window,token);
        token.Token.Register(()=>typeof(MainWindow).GetMethod("Finish",flags)!.Invoke(window,[token]));
        window.Close();Flush();
        Check(token.IsCancellationRequested&&!window.IsVisible,"Window did not close after cancellation.");
    }

    static void RecordingHistory()
    {
        var root=Directory.CreateTempSubdirectory("kat-history-test-");
        try{
            var store=new HistoryFileStore(root.FullName);
            var samples=new float[65537];
            float[] levels=[-1f,-0.75f,-0.25f,0f,0.5f,1f];
            for(int i=0;i<samples.Length;i++)samples[i]=levels[i%levels.Length];
            var options=new HistoryOptions(Voice:true,RetainAudio:true,RetainTranslatedAudio:true);
            store.SaveOptions(options);
            var saved=store.RecordVoiceAsync("ru","en","Тест","Test",samples).GetAwaiter().GetResult();
            var entry=store.Entries().Single();
            Check(saved.saved&&saved.id==entry.Id&&entry.Payload?.Bytes==44+2*samples.Length,"Voice history id or WAV length changed.");
            var audio=store.ReadPayload(entry.Id);
            Check(audio.SequenceEqual(HistoryMedia.Audio(samples))&&BitConverter.ToInt32(audio,24)==16000&&
                BitConverter.ToInt16(audio,44)==short.MinValue&&BitConverter.ToInt16(audio,54)==short.MaxValue,
                "Streamed WAV differs from local playback.");
            samples[^1]=float.NaN;
            var broken=store.RecordVoiceAsync("ru","en","Ошибка","Error",samples).GetAwaiter().GetResult();
            Check(!broken.saved&&store.Entries().Single(e=>e.Original=="Ошибка").Payload==null&&
                root.GetFiles("*.part",SearchOption.AllDirectories).Length==0&&root.GetFiles("*.wav",SearchOption.AllDirectories).Length==1,
                "Interrupted WAV commit leaked a partial or discarded the text.");
            store.SaveOptions(options with{RetainAudio=false,RetainTranslatedAudio=false});
            var disabled=store.RecordVoiceAsync("ru","en","Только текст","Text only",samples).GetAwaiter().GetResult();
            Check(disabled.saved&&disabled.id==null&&store.Entries().Single(e=>e.Original=="Только текст").Payload==null,
                "Disabled audio retention attempted to encode the recording.");
            var longClip=new float[16000*60];
            long start=GC.GetAllocatedBytesForCurrentThread();
            var payload=HistoryMedia.WriteAudio(Stream.Null,longClip);
            long allocated=GC.GetAllocatedBytesForCurrentThread()-start;
            Check(payload.Bytes==1920044&&allocated<128*1024,"History allocated a recording-sized WAV.");
            Console.WriteLine($"HISTORY_WAV_PASS bytes={payload.Bytes} allocated_bytes={allocated}");
        }finally{root.Delete(true);}
    }

    static void FallbackPlayback()
    {
        // No sound device. The first Stop deliberately arrives before the
        // simulated native player has begun consuming the WAV.
        using var cancel=new CancellationTokenSource();
        using var entered=new ManualResetEventSlim();
        using var stopped=new ManualResetEventSlim();
        int attempts=0,plays=0;
        var playing=VoiceOutput.PlaySynchronous(()=>{
            entered.Set();
            if(!stopped.Wait(4000))throw new TimeoutException("Missed playback stop.");
        },()=>{if(Interlocked.Increment(ref attempts)>1)stopped.Set();},cancel.Token);
        Check(entered.Wait(4000),"Missing playback start.");
        cancel.Cancel();
        try{playing.GetAwaiter().GetResult();throw new Exception("Stop was ignored.");}
        catch(OperationCanceledException){}
        Check(attempts>=2&&stopped.IsSet,"Stop did not wait for playback to exit.");
        try{VoiceOutput.PlaySynchronous(()=>plays++,()=>{},cancel.Token).GetAwaiter().GetResult();}
        catch(OperationCanceledException){}
        Check(plays==0,"Started cancelled playback.");
        VoiceOutput.PlaySynchronous(()=>plays++,()=>throw new Exception("Stopped a completed fragment."),default).GetAwaiter().GetResult();
        Check(plays==1,"Lost uninterrupted playback.");
        Console.WriteLine("FALLBACK_PLAYBACK_PASS early stop, prior cancellation and normal completion.");
    }

    static void Editors()
    {
        // Only a dedicated fixture build may create both windows. It cannot
        // change normal shortcuts, open the tray, or save user preferences.
        var main=new MainWindow();
        main.Show();Flush();
        HistoryBrowserTests.Run(main);
        ImageInputTests.Run(main);
        RegionOverlay(main);
        main.StatusText.Text=UiText.T("Image translation complete · Offline")+" · VoxNexus"+UiText.T(" · History unavailable");
        Flush();
        Check(main.StatusText.Opacity>0&&main.StatusText.Height!=0,"Lost image history warning.");
        main.StatusText.Text="";
        Click(main.TextModeButton);
        main.SourceText.Text="   ";
        Check(!main.TranslateButton.IsEnabled,"Whitespace accepted.");
        // Bypass real model setup even if a regression invokes the disabled
        // action. The empty-input guard precedes any provider call.
        const BindingFlags flags=BindingFlags.Instance|BindingFlags.NonPublic;
        var access=typeof(MainWindow).GetField("textAccess",flags)!;
        var keysField=typeof(MainWindow).GetField("hotkeys",flags)!;
        var savedKeys=keysField.GetValue(main);
        var savedAccess=access.GetValue(main);
        keysField.SetValue(main,HotkeyPreferences.Defaults);
        access.SetValue(main,TranslationAccess.Online);
        var before=main.CurrentStatus;
        Press(main.SourceText,Key.Enter);
        Check(main.CurrentStatus==before,"Enter invoked a disabled translation.");
        access.SetValue(main,savedAccess);
        keysField.SetValue(main,savedKeys);
        main.SourceText.Text="one";
        Check(main.TranslateButton.IsEnabled,"Submit did not recover.");
        main.SourceText.AppendText(" two");
        Check(main.SourceCount.Text.EndsWith(" 7"),"Character count stopped updating.");
        main.SourceText.Clear();
        Check(!main.TranslateButton.IsEnabled,"Empty input accepted.");
        CompletedText(main);
        using var engine=new VoxTranslator();
        using var recognizer=new WhisperRecognizer();
        using var voice=new VoiceOutput();
        var keys=HotkeyPreferences.Defaults with{Submit=new HotkeyChoice(2,0x0d)};
        var popup=new QuickWindow(engine,recognizer,false,null,null,null,voiceOutput:voice,shortcuts:keys,externalLaunch:true);
        popup.Show();Flush();
        Check(popup.QuickShortcutHint.Text.Contains("Ctrl+Enter"),"Quick submit hint ignores shortcuts.");
        popup.QuickTargetLanguage.SelectedItem=VoxPackage.Languages.Single(l=>l.Code=="zh");
        Check(!popup.QuickSpeak.IsEnabled,"Unavailable voice appears enabled.");
        popup.QuickSourceText.Text="a";
        Check(popup.QuickTranslate.IsEnabled,"Quick text disabled.");
        popup.QuickSourceText.Clear();
        Check(!popup.QuickTranslate.IsEnabled,"Quick text accepted empty input.");
        Press(popup.QuickSourceText,Key.Escape);
        Check(!popup.IsVisible,"Escape did not close the idle window.");
        QuickRetry(engine,recognizer);
        TextRouting(engine,recognizer);
        QuickKeys(engine,recognizer);
        // Inspect before showing the sheet. No automatic verification or
        // authorized transfers are started in this test.
        var setup=new DesktopPanels(main,"Quick setup",quickSetup:new("auto","en",false,false,true));
        var container=(FrameworkElement)setup.Content;
        container.Measure(new Size(740,640));
        container.Arrange(new Rect(0,0,740,640));
        var pickers=Descendants(container).OfType<LanguageSelect>().ToArray();
        LanguageSelect Selector(string id)=>pickers.Single(p=>AutomationProperties.GetAutomationId(p)==id);
        Check(Selector("SetupPrimary").SelectedItem is Language{Code:"auto"}&&
            Selector("SetupTarget").SelectedItem is Language{Code:"en"},"Quick setup changed Auto → English.");
        container.Measure(new Size(380,310));
        container.Arrange(new Rect(0,0,380,310));
        container.UpdateLayout();
        var body=Descendants(container).OfType<ScrollViewer>().First();
        var download=Descendants(container).OfType<Button>().Single(b=>AutomationProperties.GetAutomationId(b)=="SetupDownloadMissing");
        Check(body.ScrollableHeight>0&&download.ActualWidth<=body.ViewportWidth+1&&download.Content is TextBlock{TextWrapping:TextWrapping.Wrap},
            "Small setup window clips its download action or cannot scroll.");
        Console.WriteLine("SETUP_VIEW_PASS 380x310, scrollable content and wrapped actions.");
        setup.Close();SetupInteractions(main);CloseDuringWork(main);
        Console.WriteLine("CLOSE_PASS inline cancellation in both windows.");
        Console.WriteLine("EDITORS_PASS main, quick, character count, empty input, shortcut and missing voice.");
    }

    [STAThread]
    static int Main()
    {
        var app=new App(true){ShutdownMode=ShutdownMode.OnExplicitShutdown};
        try{
            app.InitializeComponent();
            // This harness pumps the dispatcher explicitly without App.Run.
            // Async button handlers must resume on the same thread as WPF.
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
            var timer=Stopwatch.StartNew();
            for(int i=0;i<200;i++)AdaptiveRecognition.Current("ru");
            Console.WriteLine($"PROFILE_CHECK 200 ru ms={timer.Elapsed.TotalMilliseconds:F1}");
            Picker();
            if(VoxPackage.IsolatedPackageFixture){RecordingHistory();FallbackPlayback();Editors();}
            Console.WriteLine("UI_PASS");
            return 0;
        }
        catch(Exception ex){Console.WriteLine(ex);return 1;}
        finally{app.Shutdown();}
    }
}
