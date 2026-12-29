using Kat.Core;
using Kat.Desktop;
using System.Diagnostics;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Threading;

internal static class Program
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
        lastPopup.IsOpen=false;
        window.Close();
        Check(visible>=3&&realized<50,"Compact window hides language choices or builds the entire catalog.");
    }

    static void Editors()
    {
        // Only a dedicated fixture build may create both windows. It cannot
        // change normal shortcuts, open the tray, or save user preferences.
        var main=new MainWindow();
        main.Show();Flush();
        Click(main.TextModeButton);
        main.SourceText.Text="   ";
        Check(!main.TranslateButton.IsEnabled,"Whitespace accepted.");
        main.SourceText.Text="one";
        Check(main.TranslateButton.IsEnabled,"Submit did not recover.");
        main.SourceText.AppendText(" two");
        Check(main.SourceCount.Text.EndsWith(" 7"),"Character count stopped updating.");
        main.SourceText.Clear();
        Check(!main.TranslateButton.IsEnabled,"Empty input accepted.");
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
        popup.Close();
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
        setup.Close();main.Close();Flush();
        Console.WriteLine("EDITORS_PASS main, quick, character count, empty input, shortcut and missing voice.");
    }

    [STAThread]
    static int Main()
    {
        var app=new App(true){ShutdownMode=ShutdownMode.OnExplicitShutdown};
        try{
            app.InitializeComponent();
            var timer=Stopwatch.StartNew();
            for(int i=0;i<200;i++)AdaptiveRecognition.Current("ru");
            Console.WriteLine($"PROFILE_CHECK 200 ru ms={timer.Elapsed.TotalMilliseconds:F1}");
            Picker();
            if(VoxPackage.IsolatedPackageFixture)Editors();
            Console.WriteLine("UI_PASS");
            return 0;
        }
        catch(Exception ex){Console.WriteLine(ex);return 1;}
        finally{app.Shutdown();}
    }
}
