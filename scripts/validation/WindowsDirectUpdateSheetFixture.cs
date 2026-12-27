// Test-only WPF process. No network, package launch, user preferences or external UI.
using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Kat.Core;

namespace Kat.Desktop;

internal sealed class UpdateSheetService
{
    internal static string Outcome = "";
    internal static int Starts;
    internal static bool Cancelled;
    internal InstalledUpdateIdentity? Identity => new(new Version(0,1,0,47),RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant(),DirectUpdateChannel.Publisher,[]);
    internal bool Available => true;
    internal bool Busy => false;
    internal DirectUpdateCadence Preferences => new(false);
    internal DirectUpdateRelease Candidate { get; } = new(new Version(0,1,0,48), RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant(), 19041, 123,
        new string('0',64), DirectUpdateChannel.Publisher, new Dictionary<string,string>{{"en","Test only"}});
    internal void SetAutomatic(bool value) { }
    internal void Cancel() { }
    internal bool TryRememberOffer(DirectUpdateRelease release) => false;
    internal Task<DirectUpdateRelease?> CheckAsync(bool manual,CancellationToken cancel)
        => Task.FromResult<DirectUpdateRelease?>(Candidate);
    internal async Task StageAndOpenAsync(DirectUpdateRelease release,CancellationToken token)
    {
        Starts++;
        await Task.Delay(60,token);
        if(Outcome=="cancel")
        {
            try { await Task.Delay(Timeout.Infinite,token); }
            finally { Cancelled=token.IsCancellationRequested; }
        }
        if(Outcome=="launch-error")throw new InvalidOperationException();
        if(Outcome=="failure") throw new InvalidDataException();
        if(Outcome!="success") throw new InvalidOperationException();
    }
}

internal static class SheetProbe
{
    static Button? Find(DependencyObject root,string id)
    {
        if(root is Button b && AutomationProperties.GetAutomationId(b)==id)return b;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++)
            if(Find(VisualTreeHelper.GetChild(root,i),id) is Button match)return match;
        return null;
    }
    static void Press(Window window,string id)
    {
        window.UpdateLayout();
        var button=Find(window,id)??throw new Exception("Missing fixture button "+id);
        if(!button.IsEnabled)throw new Exception("Disabled "+id);
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }
    [STAThread] public static int Main(string[] args)
    {
        if(args.Length!=1 || args[0] is not ("decline" or "cancel" or "failure" or "launch-error" or "success"))return 77;
        var proof=Path.Combine(AppContext.BaseDirectory,"fixture-"+args[0]+".txt");
        File.WriteAllText(proof,"");
        void Note(string line)=>File.AppendAllText(proof,line+Environment.NewLine);
        Note("start "+args[0]);
        using var limit=new System.Threading.Timer(_=>{ Note("TIMEOUT"); Environment.Exit(44); }, null,20000,Timeout.Infinite);
        if(!VoxPackage.DirectUpdateFixture || !VoxPackage.DirectPreview)return 77;
        if(!Path.GetFullPath(VoxPackage.StorageRoot).StartsWith(AppContext.BaseDirectory,StringComparison.OrdinalIgnoreCase))return 77;
        try {
            UpdateSheetService.Outcome=args[0];
            var app=new App(true);
            app.InitializeComponent();
            app.ShutdownMode=ShutdownMode.OnExplicitShutdown;
            var w=new MainWindow();
            app.MainWindow=w;
            var events=new List<string>();
            w.Closed+=(_,_)=>events.Add("main");
            w.Show();
            var timer=new DispatcherTimer {Interval=TimeSpan.FromMilliseconds(140)};
            int stage=0,ticks=0;
            timer.Tick+=(_,_)=>{
                try {

                    if(++ticks>45)throw new TimeoutException("stage "+stage);
                    var settings=app.Windows.OfType<DesktopPanels>().SingleOrDefault();
                    if(stage==0 && settings!=null){
                        settings.Closed+=(_,_)=>events.Add("settings");
                        stage=1;
                        Press(settings,"SettingsAbout");
                    } else if(stage==1 && settings!=null){
                        stage=2;
                        // The confirmation runs a nested modal loop. Allow the timer to
                        // rearm before opening it, so it can also handle the answer.
                        settings.Dispatcher.BeginInvoke(new Action(()=>Press(settings,"UpdateInstall")));
                    } else if(stage==2 && app.Windows.OfType<KatDialog>().SingleOrDefault() is {} dialog){
                        stage=3;
                        Press(dialog,args[0]=="decline"?"DialogNo":"DialogYes");
                    } else if(stage==3 && settings!=null && args[0]=="cancel" && Find(settings,"UpdateCancel")?.IsEnabled==true){
                        Press(settings,"UpdateCancel");
                    } else if(stage==3 && settings!=null && Find(settings,"UpdateCheck")?.IsEnabled==true){
                        if(args[0]=="success")throw new Exception("Settings still open after handoff");
                        if(!w.IsVisible||events.Count!=0)throw new Exception("Premature close");
                        stage=4; settings.Close();
                    }
                } catch(Exception ex){Note(ex.ToString());Environment.Exit(4);}
            };
            timer.Start();
            typeof(MainWindow).GetMethod("OpenPanel",BindingFlags.NonPublic|BindingFlags.Instance)!.Invoke(w,["Settings",null,null]);
            timer.Stop();
            bool success=args[0]=="success";
            if(args[0]=="cancel" && !UpdateSheetService.Cancelled)throw new Exception("Cancellation not propagated");
            if(UpdateSheetService.Starts!=(args[0]=="decline"?0:1))throw new Exception("Unexpected launch count");
            if(success? !events.SequenceEqual(["settings","main"]) || w.IsVisible :
               stage!=4 || !events.SequenceEqual(["settings"]) || !w.IsVisible)throw new Exception("Incorrect close sequence "+string.Join(",",events));
            Note("PASS "+RuntimeInformation.ProcessArchitecture+" "+args[0]+" "+string.Join(",",events));
            if(w.IsVisible)w.Close();
            app.Shutdown();
            return 0;
        }catch(Exception e){Note(e.ToString());return 2;}
    }
}
