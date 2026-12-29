using Kat.Core;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace Kat.Desktop;

/// Mac-like settings navigation; only actual implemented settings/pages appear.
/// Other parity features are tracked in MACOS-PARITY.md, not dummy buttons.
internal sealed class DesktopPanels : Window
{
    private readonly StackPanel rows=new();
    private readonly ScrollViewer scroll=new(){VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalContentAlignment=HorizontalAlignment.Stretch};
    private readonly DockPanel historyTools=new(){Visibility=Visibility.Collapsed,MaxWidth=740};
    private CancellationTokenSource? historySearch;
    private bool historyImagePending;
    private readonly TextBlock heading=new(){FontSize=18,FontWeight=FontWeights.SemiBold,VerticalAlignment=VerticalAlignment.Center};
    private readonly Button back=new(){Content=KatIcon.Create("Back",18),Width=32,Height=32,MinHeight=32,Padding=new Thickness(4),Margin=new Thickness(0,0,10,0),Background=new SolidColorBrush(Color.FromRgb(201,250,51)),Foreground=Brushes.Black};
    private readonly MainWindow main;
    internal bool QuitForUpdate { get; private set; }
    private CancellationTokenSource? activeDownload;
    private bool removingPackage;
    private readonly HistoryAudioPlayback historyAudio;
    private readonly HistoryFileStore historyStore;
    private readonly SemaphoreSlim historyThumbnailBudget=new(1,1);
    private readonly VoiceSamplePlayback voiceSample;
    private readonly string? initialVoiceLanguage;
    private readonly bool setupForCurrentPair;
    // A package prompt belongs to the active request. Only Settings can edit the profile.
    internal SetupSelectionStore? SetupProfile { get; }
    private readonly QuickSetupRequest? quickSetup;
    private Action? refreshVoiceSample;
    private readonly List<Action> historyAudioControls=new();
    private int pageGeneration;
    private bool audioSharePreparing;
    private readonly Stack<Action> pages=new();
    private Func<bool>? beforeLeave;
    private readonly Brush muted=new SolidColorBrush(Color.FromRgb(167,174,160));
    internal DesktopPanels(MainWindow owner,string page,HistoryAudioPlayback? playback=null,string? voiceLanguage=null,VoiceSamplePlayback? sample=null,HistoryFileStore? history=null,QuickSetupRequest? quickSetup=null,SetupSelectionStore? setupProfile=null)
    {
        main=owner;setupForCurrentPair=page=="Quick setup"||quickSetup!=null;this.quickSetup=quickSetup;
        SetupProfile=setupForCurrentPair?null:setupProfile??new SetupSelectionStore(VoxPackage.StorageRoot);
        historyStore=history??LocalHistory.Store;historyAudio=playback??new(read:id=>historyStore.ReadPayload(id),readSpeech:historyStore.ReadSpeechPayload);historyAudio.Changed+=RefreshHistoryAudio;
        voiceSample=sample??new();initialVoiceLanguage=voiceLanguage;voiceSample.Changed+=RefreshVoiceSample;
        Owner=owner;Title=UiText.T(page);Width=860;Height=720;MinWidth=380;MinHeight=300;WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;FontFamily=(FontFamily)FindResource("KatFont");FontSize=16;
        Width=Math.Min(Width,owner.ActualWidth-24);Height=Math.Min(Height,owner.ActualHeight-24);
        // A high-DPI notebook can have less usable height than the main
        // window minimum. Let the body scroll with the header still in reach.
        var area=KatDialog.WorkArea(owner);
        Height=Math.Max(MinHeight,Math.Min(Height,area.Height-24));
        Width=Math.Max(MinWidth,Math.Min(Width,area.Width-24));
        Loaded+=(_,_)=>{
            var work=KatDialog.WorkArea(this);
            if(double.IsFinite(Top))Top=Math.Clamp(Top,work.Top,Math.Max(work.Top,work.Bottom-ActualHeight));
            if(double.IsFinite(Left))Left=Math.Clamp(Left,work.Left,Math.Max(work.Left,work.Right-ActualWidth));
        };
        WindowStartupLocation=WindowStartupLocation.CenterOwner;Background=new SolidColorBrush(Color.FromRgb(28,28,28));
        Foreground=Brushes.White;ShowInTaskbar=false;
        var panel=new DockPanel{Margin=new Thickness(16,12,16,16)};
        var header=new DockPanel{Margin=new Thickness(0,0,0,12)};
        var close=new Button{Content=KatIcon.Create("Close",21),Style=(Style)FindResource("IconAction"),Width=32,Height=32};
        AutomationProperties.SetName(close,UiText.T("Close"));AutomationProperties.SetName(back,UiText.T("Back"));AutomationProperties.SetAutomationId(back,"PanelBack");
        AutomationProperties.SetAutomationId(close,"PanelClose");close.Click+=(_,_)=>Close();
        DockPanel.SetDock(close,Dock.Right);header.Children.Add(close);
        back.Click+=(_,_)=>{if(pages.Count>0&&(beforeLeave?.Invoke()??true))pages.Pop()();};
        DockPanel.SetDock(back,Dock.Left);header.Children.Add(back);header.Children.Add(heading);heading.FontSize=16;
        DockPanel.SetDock(header,Dock.Top);panel.Children.Add(header);
        rows.MaxWidth=740;rows.HorizontalAlignment=HorizontalAlignment.Stretch;rows.Margin=new Thickness(0,12,0,10);
        DockPanel.SetDock(historyTools,Dock.Top);panel.Children.Add(historyTools);
        scroll.Content=rows;panel.Children.Add(scroll);
        Closing+=(_,e)=>{if(removingPackage){activeDownload?.Cancel();e.Cancel=true;return;}if(beforeLeave?.Invoke()==false){e.Cancel=true;return;}pageGeneration++;historySearch?.Cancel();activeDownload?.Cancel();historyAudio.Stop();voiceSample.Stop();};
        Closed+=(_,_)=>{historyAudio.Changed-=RefreshHistoryAudio;historyAudioControls.Clear();voiceSample.Changed-=RefreshVoiceSample;refreshVoiceSample=null;};
        Content=new Border{Child=panel,BorderBrush=new SolidColorBrush(Color.FromRgb(56,56,56)),BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(14),Background=new SolidColorBrush(Color.FromRgb(28,28,28))};PreviewKeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Escape){Close();e.Handled=true;}};
        switch(page){case "ChatGPT":Account();break;case "History":History();break;case "About":About();break;case "Diagnostics":Diagnostics();break;case "Speech recognition":Recognition();break;case "Offline voices":SpeechVoices();break;case "Models and voices":Models();break;case "Quick setup":Setup();break;default:Settings();break;}
    }
    private void RefreshHistoryAudio(){foreach(var refresh in historyAudioControls)refresh();}
    private void RefreshVoiceSample()=>refreshVoiceSample?.Invoke();
    private void Start(string title){beforeLeave=null;pageGeneration++;historySearch?.Cancel();historyTools.Visibility=Visibility.Collapsed;historyTools.Children.Clear();rows.IsEnabled=true;voiceSample.Stop();refreshVoiceSample=null;historyAudio.Stop();historyAudioControls.Clear();heading.Text=UiText.T(title);Title=heading.Text;rows.Children.Clear();scroll.ScrollToTop();back.Visibility=pages.Count==0?Visibility.Collapsed:Visibility.Visible;}
    private void Note(string text){rows.Children.Add(new TextBlock{Text=UiText.T(text),Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(8,7,8,7)});}
    private static void WrapLabel(ContentControl control)
    {
        if(control.Content is not string label)return;
        AutomationProperties.SetName(control,label);
        control.Content=new TextBlock{Text=label,TextWrapping=TextWrapping.Wrap,
            TextAlignment=control.HorizontalContentAlignment==HorizontalAlignment.Center?TextAlignment.Center:TextAlignment.Left};
    }
    private void ActionRow(string text,string id,Action action)
    {
        var b=new Button{Content=UiText.T(text),HorizontalContentAlignment=HorizontalAlignment.Left,MinHeight=44};
        WrapLabel(b);AutomationProperties.SetAutomationId(b,id);b.Click+=(_,_)=>action();rows.Children.Add(b);
    }
    private void Navigate(Action from,Action to){if(activeDownload!=null)return;pages.Push(from);to();}
    private void CategoryGroup(params (string title,string id,string icon,Color color,Action action)[] entries)
    {
        var group=new StackPanel();
        foreach(var entry in entries){
            if(group.Children.Count>0)group.Children.Add(new Border{Height=1,Background=new SolidColorBrush(Color.FromRgb(54,54,54)),Margin=new Thickness(50,0,12,0)});
            var row=new DockPanel{LastChildFill=true};
            var icon=new Border{Width=30,Height=30,CornerRadius=new CornerRadius(7),Background=new SolidColorBrush(entry.color),Margin=new Thickness(0,0,12,0),
                Child=new KatIcon{Kind=entry.icon,Size=20,Foreground=Brushes.White,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,IsHitTestVisible=false}};
            DockPanel.SetDock(icon,Dock.Left);row.Children.Add(icon);
            var chevron=KatIcon.Create("Next",13);chevron.Foreground=muted;chevron.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(chevron,Dock.Right);row.Children.Add(chevron);
            if(entry.id=="SettingsOnline"){var value=new TextBlock{Text=main.CurrentAccessTitle,Foreground=muted,Margin=new Thickness(9,0,9,0),VerticalAlignment=VerticalAlignment.Center};DockPanel.SetDock(value,Dock.Right);row.Children.Add(value);}
            row.Children.Add(new TextBlock{Text=UiText.T(entry.title),Foreground=Brushes.White,FontSize=16,VerticalAlignment=VerticalAlignment.Center,TextWrapping=TextWrapping.Wrap});
            var button=new Button{Content=row,Style=(Style)FindResource("IconAction"),HorizontalContentAlignment=HorizontalAlignment.Stretch,
                Padding=new Thickness(12,7,12,7),Margin=new Thickness(0),MinHeight=44};
            AutomationProperties.SetName(button,UiText.T(entry.title));AutomationProperties.SetAutomationId(button,entry.id);
            button.Click+=(_,_)=>entry.action();group.Children.Add(button);
        }
        rows.Children.Add(new Border{Child=group,CornerRadius=new CornerRadius(12),Background=new SolidColorBrush(Color.FromRgb(38,38,38)),Margin=new Thickness(4,0,4,14)});
    }
    private static Color Hue(byte r,byte g,byte b)=>Color.FromRgb(r,g,b);
    private void Settings()
    {
        Start("Settings");
        CategoryGroup(
            ("Quick setup","SettingsSetup","Wand",Hue(89,86,208),()=>Navigate(Settings,Setup)),
            ("Models and voices","SettingsModels","Models",Hue(32,132,233),()=>Navigate(Settings,Models)),
            ("Translation and ChatGPT","SettingsOnline","Chat",Hue(40,146,153),()=>Navigate(Settings,Account)));
        CategoryGroup(
            ("Voice recording","SettingsRecording","Mic",Hue(225,74,79),()=>Navigate(Settings,Recording)),
            ("Interface","SettingsInterface","Palette",Hue(141,84,211),()=>Navigate(Settings,Interface)),
            ("Keyboard shortcuts","SettingsShortcuts","Keyboard",Hue(119,119,124),()=>Navigate(Settings,Shortcuts)),
            ("Memory","SettingsMemory","Memory",Hue(37,156,164),()=>Navigate(Settings,Memory)),
            ("Translation history","SettingsHistory","Clock",Hue(239,149,51),()=>Navigate(Settings,HistorySettings)));
        CategoryGroup(
            ("Experimental","SettingsExperimental","Flask",Hue(239,149,51),()=>Navigate(Settings,Experimental)),
            ("About","SettingsAbout","Info",Hue(117,117,122),()=>Navigate(Settings,About)));
    }
    private void Account()
    {
        Start("Translation and ChatGPT");
        Note(UiText.T("Connect your own ChatGPT account using the normal browser sign-in. Kat stores the local account grant encrypted for this Windows user. No imported browser cookies or API keys. Entered or selected text and separately approved recognized image text may be sent only in Online/Auto mode; image files and voice remain local."));
        var status=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(status,"ChatGPTAccountStatus");rows.Children.Add(status);
        var signIn=new Button{Content=UiText.T("Sign in through ChatGPT…")};AutomationProperties.SetAutomationId(signIn,"ChatGPTSignIn");
        var signOut=new Button{Content=UiText.T("Sign out…")};AutomationProperties.SetAutomationId(signOut,"ChatGPTSignOut");
        var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};AutomationProperties.SetAutomationId(cancel,"ChatGPTCancel");
        void Refresh()
        {
            try{bool connected=main.Plan.Connected;status.Text=connected?UiText.T("Local account session present. Provider access is validated when translating."):UiText.T("Not signed in.");signIn.IsEnabled=!connected;signOut.IsEnabled=connected;}
            catch(PlanException ex){status.Text=UiText.T(ex.Message);signIn.IsEnabled=signOut.IsEnabled=false;}
        }
        async Task Perform(bool login)
        {
            if(activeDownload!=null)return;
            using var token=new CancellationTokenSource();activeDownload=token;back.IsEnabled=false;signIn.IsEnabled=signOut.IsEnabled=false;cancel.IsEnabled=true;cancel.Visibility=Visibility.Visible;
            string? notice=null;
            try
            {
                status.Text=login?UiText.T("Opening official ChatGPT sign-in in your browser… Return here after approving."):UiText.T("Signing out locally…");
                if(login)await main.Plan.SignInAsync(token.Token);
                else if(!await main.Plan.SignOutAsync(token.Token))notice=UiText.T("Signed out locally; provider revocation could not be confirmed.");
            }
            catch(OperationCanceledException){notice=UiText.T("Sign-in or sign-out cancelled.");}
            catch(PlanException ex){notice=UiText.T(ex.Message);}
            catch(Exception){notice=UiText.T("ChatGPT account flow failed. No alternative registration attempted.");}
            finally{activeDownload=null;back.IsEnabled=true;cancel.IsEnabled=false;Refresh();if(notice!=null)status.Text=notice;}
        }
        signIn.Click+=async(_,_)=>await Perform(true);
        signOut.Click+=async(_,_)=>{
            if(KatDialog.Show(this,UiText.T("Sign out and revoke this local ChatGPT session?"),"ChatGPT",MessageBoxButton.YesNo)==MessageBoxResult.Yes)await Perform(false);
        };
        cancel.Click+=(_,_)=>activeDownload?.Cancel();
        rows.Children.Add(signIn);rows.Children.Add(signOut);rows.Children.Add(cancel);Refresh();
    }
    private void Models()
    {
        Start("Models and voices");
        CategoryGroup(
            ("Translation","SettingsTranslationModels","Translation",Hue(32,132,233),()=>Navigate(Models,TranslationModels)),
            ("Speech recognition","SettingsRecognition","Wave",Hue(225,74,79),()=>Navigate(Models,Recognition)),
            ("Text recognition","SettingsOCRModels","Scan",Hue(37,156,164),()=>Navigate(Models,OcrModels)),
            ("Voices and samples","SettingsSpeechVoices","Speaker",Hue(141,84,211),()=>Navigate(Models,SpeechVoices)));
        CategoryGroup(("Downloads","SettingsDownloads","Download",Hue(32,132,233),()=>Navigate(Models,Downloads)));
    }
    private void VoxModel()
    {
        Start("Translation · VoxNexus Q4_0");
        Note("Powered by VoxNexus · 0.6B · Q4_0");
        Note("A verified local model is required. Kat never downloads the gated VoxNexus package automatically.");
        var status=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(status,"VoxBundleStatus");rows.Children.Add(status);
        var verify=new Button{Content=UiText.T("Verify installed model")};
        var install=new Button{Content=UiText.T("Install bundled model")};
        var licenses=new Button{Content=UiText.T("Model license and notices")};
        var import=new Button{Content=UiText.T("Import verified translation package")};
        var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};
        foreach(var (button,id) in new[]{(verify,"VoxBundleVerify"),(install,"VoxBundleInstall"),(licenses,"VoxBundleLicenses"),(import,"VoxBundleImport"),(cancel,"VoxBundleCancel")}){
            AutomationProperties.SetAutomationId(button,id);rows.Children.Add(button);
        }
        Button? remove=null;
        void Refresh(){
            bool bundled=VoxBundledPackage.Available;
            install.Visibility=licenses.Visibility=bundled?Visibility.Visible:Visibility.Collapsed;
            bool installed=File.Exists(VoxPackage.InstalledPath);
            verify.IsEnabled=installed;install.IsEnabled=licenses.IsEnabled=bundled;import.IsEnabled=true;if(remove!=null)remove.IsEnabled=installed;
            status.Text=UiText.T(installed?"Available locally":bundled?"Local bundle available · verified on installation":"No local bundle. Import the verified VoxNexus package.");
            if(installed&&bundled)status.Text+=" · "+UiText.T("Local bundle available · verified on installation");
        }
        async Task Work(bool copying){
            if(activeDownload!=null)return;
            using var token=new CancellationTokenSource();activeDownload=token;int page=pageGeneration;
            verify.IsEnabled=install.IsEnabled=licenses.IsEnabled=import.IsEnabled=back.IsEnabled=false;if(remove!=null)remove.IsEnabled=false;cancel.IsEnabled=true;
            string message;
            try{
                if(copying){
                    status.Text=UiText.T("Installing bundled model locally…");
                    await VoxBundledPackage.InstallAsync(new Progress<long>(n=>{if(page==pageGeneration&&activeDownload==token)status.Text=UiText.T("Installing bundled model locally…")+" "+(100d*n/VoxPackage.Bytes).ToString("0")+"%";}),token.Token);
                }else{status.Text=UiText.T("Checking model size and SHA-256…");await VoxPackage.VerifyAsync(VoxPackage.InstalledPath,token.Token);}
                message=UiText.T("Installed · SHA-256 verified");
            }catch(OperationCanceledException){message=UiText.T("Cancelled. Verified installed files retained; verify again.");}
            catch(Exception){message=UiText.T("Local bundle verification or installation failed. Existing model retained.");}
            finally{activeDownload=null;if(page==pageGeneration){cancel.IsEnabled=false;back.IsEnabled=true;Refresh();}}
            if(page==pageGeneration)status.Text=message;
        }
        verify.Click+=async(_,_)=>await Work(false);
        install.Click+=async(_,_)=>{if(KatDialog.Show(this,UiText.T("Install the bundled VoxNexus model from local files? No network transfer. Existing verified files remain until the new model is checked."),UiText.T("Install bundled model"),MessageBoxButton.YesNo)==MessageBoxResult.Yes)await Work(true);};
        licenses.Click+=async(_,_)=>{
            if(activeDownload!=null)return;
            using var token=new CancellationTokenSource();activeDownload=token;int page=pageGeneration;
            verify.IsEnabled=install.IsEnabled=licenses.IsEnabled=import.IsEnabled=back.IsEnabled=false;if(remove!=null)remove.IsEnabled=false;cancel.IsEnabled=true;
            string? terms=null;
            try{terms=await VoxBundledPackage.VerifiedNoticesAsync(token.Token);}
            catch(OperationCanceledException){}
            catch(Exception){if(page==pageGeneration)Note(UiText.T("Local bundle verification or installation failed. Existing model retained."));}
            finally{activeDownload=null;if(page==pageGeneration){cancel.IsEnabled=false;back.IsEnabled=true;Refresh();}}
            if(terms!=null&&page==pageGeneration&&IsVisible){
                var text=new TextBox{Text=terms,IsReadOnly=true,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,Margin=new Thickness(14)};
                var window=new Window{Owner=this,Title=UiText.T("Model license and notices"),Width=Math.Min(620,ActualWidth),Height=Math.Min(520,ActualHeight),WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,Content=text};
                window.ShowDialog();
            }
        };
        import.Click+=(_,_)=>{if(activeDownload==null){Close();main.OpenModelImport("text");}};
        cancel.Click+=(_,_)=>activeDownload?.Cancel();
        remove=RemovePackageButton("VoxBundleRemove","VoxNexus · Q4_0",()=>File.Exists(VoxPackage.InstalledPath),ModelPackageRemoval.RemoveVox,Refresh,status,verify,install,licenses,import);rows.Children.Add(remove);
        Refresh();
    }
    private void TranslationModels()
    {
        Start("Translation");
        Note(UiText.T("Verified local packages. Models remain on your device. Download transfers only model files, never translation text."));
        Note(UiText.T("Translation model"));
        var indexState=IndexCapability.Status();
        var modelChoices=new List<RadioButton>();bool restoringModelChoice=false;
        foreach(var choice in Enum.GetValues<TranslationModelPreference>())
        {
            if(choice==TranslationModelPreference.Index9B&&!main.HasIndexRuntime)continue;
            var option=new RadioButton{Content=choice switch{TranslationModelPreference.Auto=>UiText.T("Auto"),TranslationModelPreference.VoxNexus=>"VoxNexus · 0.6B",_=>"Index-Translate 9B"},GroupName="TranslationModel",Margin=new Thickness(10,5,10,5),IsChecked=main.TranslationPreference==choice};
            if(choice==TranslationModelPreference.Index9B)option.IsEnabled=indexState.available;
            AutomationProperties.SetAutomationId(option,"TranslationModel."+choice);modelChoices.Add(option);rows.Children.Add(option);
            option.Checked+=(_,_)=>{if(restoringModelChoice)return;if(!main.ChangeTranslationPreference(choice)){restoringModelChoice=true;try{foreach(var radio in modelChoices)radio.IsChecked=AutomationProperties.GetAutomationId(radio)=="TranslationModel."+main.TranslationPreference;}finally{restoringModelChoice=false;}Note(UiText.T("Could not save setting."));}};
        }
        Note(UiText.T("Auto uses a ready compatible VoxNexus model first, otherwise Index9B. Manual choice is retained."));
        ActionRow(UiText.T("Quick setup")+" ›","SettingsVoxPerformance",()=>{if(activeDownload==null)Navigate(TranslationModels,Setup);});
        ActionRow(UiText.T("Translation · VoxNexus Q4_0")+"   "+(File.Exists(VoxPackage.InstalledPath)?UiText.T("Available locally"):UiText.T("Not installed"))+" ›","SettingsVox",()=>Navigate(TranslationModels,VoxModel));
        Note(UiText.T("VoxNexus requires the verified local package import."));
        if(main.HasIndexRuntime)
        {
            if(indexState.available||File.Exists(IndexPackage.InstalledPath))PackageRow(ModelDownload.Index,"SettingsIndex","index",indexState.available);
            var readiness=new TextBlock{Text=UiText.IndexReason(indexState.reason),Foreground=muted,Margin=new Thickness(10),TextWrapping=TextWrapping.Wrap};
            AutomationProperties.SetAutomationId(readiness,"IndexReadiness");rows.Children.Add(readiness);

        }
    }
    private void OcrModels()
    {
        Start("Text recognition");
        Note(UiText.T("OCR recognizes text in the selected source language. Accents, punctuation and similar characters can be misread; review important text."));
        if(main.HasOcrRuntime){PackageRow(ModelDownload.Detector,"SettingsDetector","image");foreach(var model in ModelDownload.OcrRecognitionModels)PackageRow(model,model==ModelDownload.English?"SettingsOCR":model==ModelDownload.Russian?"SettingsRussian":"SettingsOCR."+Path.GetFileNameWithoutExtension(model.Path),"image");}
        else Note(UiText.T("OCR runtime not included in this development build."));
    }
    private void Downloads()
    {
        Start("Downloads");
        Note(UiText.T("Verified local packages. Download transfers only model files, never translation text."));
        ActionRow(UiText.T("Translation · VoxNexus Q4_0")+" ›","DownloadsVox",()=>{if(activeDownload==null)Navigate(Downloads,VoxModel);});
        bool indexAvailable=IndexCapability.Status().available;
        if(main.HasIndexRuntime&&(indexAvailable||File.Exists(IndexPackage.InstalledPath)))PackageRow(ModelDownload.Index,"DownloadIndex","index",indexAvailable);
        if(main.HasSpeechRuntime)PackageRow(ModelDownload.Whisper,"DownloadWhisper","voice");
        if(main.HasOcrRuntime){PackageRow(ModelDownload.Detector,"DownloadDetector","image");foreach(var model in ModelDownload.OcrRecognitionModels)PackageRow(model,"DownloadOCR."+Path.GetFileNameWithoutExtension(model.Path),"image");}
        ActionRow(UiText.T("Speech recognition")+" ›","DownloadsRecognition",()=>Navigate(Downloads,Recognition));
        ActionRow(UiText.T("Voices and samples")+" ›","DownloadsVoices",()=>Navigate(Downloads,SpeechVoices));
    }
    private void IndexPerformance()
    {
        Start(UiText.T("Benchmark Index9B locally"));
        var readiness=new TextBlock{Text=UiText.IndexReason(IndexCapability.Status().reason),Foreground=muted,Margin=new Thickness(10),TextWrapping=TextWrapping.Wrap};
        AutomationProperties.SetAutomationId(readiness,"IndexReadiness");rows.Children.Add(readiness);
            var bench=new Button{Content=UiText.T("Benchmark Index9B locally"),IsEnabled=File.Exists(IndexPackage.InstalledPath)&&IndexCapability.TotalUsableMemory>=12348030976};
            AutomationProperties.SetAutomationId(bench,"IndexBenchmark");
            var portable=new Button{Content=UiText.T("Benchmark portable Index9B CPU"),IsEnabled=bench.IsEnabled&&IndexTranslator.OptimizedAvailable};
            AutomationProperties.SetAutomationId(portable,"IndexBenchmarkPortable");
            var abort=new Button{Content=UiText.T("Cancel benchmark"),IsEnabled=false};AutomationProperties.SetAutomationId(abort,"IndexBenchmarkCancel");
            abort.Click+=(_,_)=>activeDownload?.Cancel();
            async Task Benchmark(string? backend){
                if(activeDownload!=null)return;
                using var token=new CancellationTokenSource();activeDownload=token;portable.IsEnabled=bench.IsEnabled=false;abort.IsEnabled=true;back.IsEnabled=false;
                try{readiness.Text=UiText.T("Verifying model and measuring local decoding…");await main.ProbeIndex(token.Token,backend);readiness.Text=UiText.IndexReason(IndexCapability.Status().reason);}
                catch(OperationCanceledException){readiness.Text=UiText.T("Benchmark cancelled.");}
                catch(IOException){readiness.Text=UiText.T("Cannot benchmark now. Free local memory; fresh load requires ")+(IndexCapability.RequiredHeadroom/1073741824d).ToString("0.#")+" GiB available.";}
                catch(Exception){readiness.Text=UiText.T("Benchmark failed. Check exact verified model and memory."); }
                finally{activeDownload=null;bench.IsEnabled=File.Exists(IndexPackage.InstalledPath)&&IndexCapability.TotalUsableMemory>=12348030976;abort.IsEnabled=false;portable.IsEnabled=bench.IsEnabled&&IndexTranslator.OptimizedAvailable;back.IsEnabled=true;}
            }
            bench.Click+=async(_,_)=>await Benchmark(null);portable.Click+=async(_,_)=>await Benchmark(IndexTranslator.PortableBackend);
            rows.Children.Add(bench);if(IndexTranslator.OptimizedAvailable)rows.Children.Add(portable);rows.Children.Add(abort);
    }
    private void VoxPerformance(string target)
    {
        Start("Local model performance");
        var pair=VoxBenchmark.Pair(target);
        Note("VoxNexus · 0.6B · Q4_0 · CPU");
        Note(string.Format(UiText.T("Benchmark language pair: {0} → {1}."),pair.source,pair.target));
        Note("Measures verified model loading and three short synthetic translations. No user text or network. Speed only, not translation quality.");
        var run=new Button{Content=UiText.T("Run local benchmark"),IsEnabled=main.CanVoxBenchmark};
        var abort=new Button{Content=UiText.T("Cancel benchmark"),IsEnabled=false};
        AutomationProperties.SetAutomationId(run,"VoxBenchmarkRun");AutomationProperties.SetAutomationId(abort,"VoxBenchmarkCancel");
        var status=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(status,"VoxBenchmarkStatus");
        var measures=new StackPanel{Margin=new Thickness(9)};rows.Children.Add(run);rows.Children.Add(abort);rows.Children.Add(status);rows.Children.Add(measures);
        if(!run.IsEnabled)status.Text=UiText.T("Import the verified translation package first.");
        void Metric(string id,string label,double value)
        {
            var text=new TextBlock{Text=UiText.T(label)+": "+value.ToString("0.000",System.Globalization.CultureInfo.InvariantCulture),TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,3,0,3)};
            AutomationProperties.SetAutomationId(text,"VoxBenchmark."+id);measures.Children.Add(text);
        }
        abort.Click+=(_,_)=>activeDownload?.Cancel();
        run.Click+=async(_,_)=>
        {
            if(activeDownload!=null||!main.CanVoxBenchmark)return;
            using var token=new CancellationTokenSource();activeDownload=token;run.IsEnabled=back.IsEnabled=false;abort.IsEnabled=true;measures.Children.Clear();
            status.Text=UiText.T("Verifying model and measuring local decoding…");
            try
            {
                var report=await main.ProbeVox(target,token.Token);
                token.Token.ThrowIfCancellationRequested();
                Metric("Load","Verified cold load (s)",report.LoadSeconds);
                Metric("Warm","Median warm translation (s)",report.MedianSeconds);
                Metric("First","Median first visible output (s)",report.FirstPrefixSeconds);
                Metric("Rate","Output characters per second",report.CharactersPerSecond);
                status.Text=UiText.T("Local benchmark complete.");
            }
            catch(OperationCanceledException){status.Text=UiText.T("Benchmark cancelled.");}
            catch(Exception){status.Text=UiText.T("Benchmark failed. Check exact verified model and memory.");}
            finally{activeDownload=null;run.IsEnabled=main.CanVoxBenchmark;abort.IsEnabled=false;back.IsEnabled=true;}
        };
    }
    private void SpeechPerformance(string initial,string[]? requestedLanguages=null)
    {
        Start(UiText.T("Auto speech calibration"));
        Note(UiText.T("Tests run only when you start them in Quick setup. Auto uses the last compatible completed profile or the verified prior; changing language, mode or two-way translation never starts a test. No personal audio, downloads or history."));
        var selector=new ComboBox{ItemsSource=VoxPackage.Languages.Where(l=>AdaptiveRecognition.Supports(l.Code)).ToArray(),DisplayMemberPath="Name",Margin=new Thickness(8)};
        selector.SelectedItem=VoxPackage.Languages.First(l=>l.Code==(AdaptiveRecognition.Supports(initial)?initial:"en"));
        AutomationProperties.SetAutomationId(selector,"SpeechCalibrationLanguage");rows.Children.Add(selector);
        var run=new Button{Content=UiText.T("Run full local speech test")};AutomationProperties.SetAutomationId(run,"SpeechCalibrationRun");
        string[] group=(requestedLanguages??new[]{initial}).Where(AdaptiveRecognition.Supports).Distinct().ToArray();
        var runAll=new Button{Content=UiText.T("Test selected languages"),Visibility=group.Length>1?Visibility.Visible:Visibility.Collapsed};AutomationProperties.SetAutomationId(runAll,"SpeechCalibrationRunAll");
        var abort=new Button{Content=UiText.T("Cancel"),IsEnabled=false};AutomationProperties.SetAutomationId(abort,"SpeechCalibrationCancel");
        var status=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};AutomationProperties.SetAutomationId(status,"SpeechCalibrationStatus");
        var metrics=new StackPanel{Margin=new Thickness(9)};rows.Children.Add(run);rows.Children.Add(runAll);rows.Children.Add(abort);rows.Children.Add(status);rows.Children.Add(metrics);
        string Code()=>((Language)selector.SelectedItem).Code;
        void Render()
        {
            metrics.Children.Clear();
            var profile=AdaptiveRecognition.Current(Code());run.IsEnabled=main.CanCalibrateRecognition(Code());runAll.IsEnabled=group.Length>1&&group.All(main.CanCalibrateRecognition);
            status.Text=profile==null?UiText.T("No completed local speech calibration yet. The verified prior remains active."):profile.Winner==null?UiText.T("No measured candidate passed all quality and speed gates."):UiText.T("Recommended measured model")+": "+RecognitionRoute.Label(profile.Winner);
            if(profile!=null)foreach(var score in profile.Scores)
            {
                var value=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,4,0,4),
                    Text=RecognitionRoute.Label(score.Id)+" · "+UiText.T("Word errors")+": "+score.Errors+"/"+score.Words+" · "+UiText.T("Critical failures")+": "+score.Critical+
                    "\n"+UiText.T("Verified cold load (s)")+": "+(score.ColdMs/1000d).ToString("0.000")+" · "+UiText.T("Median speech latency (ms)")+": "+score.WarmMs+" · "+UiText.T("Slowest speech clip (ms)")+": "+score.TailMs+
                    " · RTF "+score.Rtf.ToString("0.000")+" · "+UiText.T("Sampled working set (MiB)")+": "+(score.PeakWorkingBytes/1048576d).ToString("0.#")};
                AutomationProperties.SetAutomationId(value,"SpeechCalibrationScore."+score.Id);metrics.Children.Add(value);
            }
            if(!run.IsEnabled&&profile==null)status.Text+=" "+UiText.T("Install two supported models and make local RAM available.");
        }
        selector.SelectionChanged+=(_,_)=>{if(activeDownload==null)Render();};
        abort.Click+=(_,_)=>activeDownload?.Cancel();
        async Task Perform(string[] languages){
            if(activeDownload!=null||languages.Length==0||!languages.All(main.CanCalibrateRecognition))return;
            using var cancel=new CancellationTokenSource();activeDownload=cancel;int page=pageGeneration;run.IsEnabled=runAll.IsEnabled=selector.IsEnabled=back.IsEnabled=false;abort.IsEnabled=true;
            bool VisiblePage()=>page==pageGeneration&&IsVisible&&activeDownload==cancel;
            bool Current()=>VisiblePage()&&!cancel.IsCancellationRequested;
            status.Text=UiText.T("Measuring verified local speech models…");
            int completed=0;
            try{
                foreach(var language in languages){
                    cancel.Token.ThrowIfCancellationRequested();if(!Current())break;
                    selector.SelectedItem=VoxPackage.Languages.Single(l=>l.Code==language);
                    var result=await main.CalibrateRecognitionFromQuickSetup(language,new Progress<string>(id=>{if(Current())status.Text=UiText.T("Measuring verified local speech models…")+" "+language+" · "+RecognitionRoute.Label(id);}),cancel.Token,Current);
                    if(result==null)break;completed++;
                }
                if(VisiblePage()){
                    Render();if(completed!=languages.Length)status.Text=UiText.T("Speech calibration not completed. Previous profile retained.");
                    else if(languages.Length>1)status.Text+=" · "+UiText.T("Selected languages tested");
                }
            }catch(OperationCanceledException){if(VisiblePage()){Render();status.Text=UiText.T("Speech calibration not completed. Previous profile retained.");}}
            catch(Exception){if(VisiblePage()){Render();status.Text=UiText.T("Speech calibration failed. Previous profile retained.");}}
            finally{bool visible=VisiblePage();if(activeDownload==cancel)activeDownload=null;if(visible){run.IsEnabled=main.CanCalibrateRecognition(Code());runAll.IsEnabled=group.Length>1&&group.All(main.CanCalibrateRecognition);selector.IsEnabled=back.IsEnabled=true;abort.IsEnabled=false;}}
        }
        run.Click+=async(_,_)=>await Perform(new[]{Code()});runAll.Click+=async(_,_)=>await Perform(group);
        Render();
    }
    private void Recognition()
    {
        Start(UiText.T("Speech recognition"));
        if(!main.HasSpeechRuntime){Note(UiText.T("Speech runtime not included in this development build."));return;}
        PackageRow(ModelDownload.Whisper,"SettingsWhisper","voice");
        Note(UiText.T("Auto selects a measured verified local model when available. Until calibration completes, the safe prior is preferred EN/RU models, then Whisper, then tested TinyASR. Other languages use Whisper. Manual choices never change; Parakeet v3 is never Auto."));
        if(main.RuntimeSettings.Recognition=="Auto"&&AdaptiveRecognition.Supports(main.CurrentSourceCode)){
            var suggested=new List<string>();
            var fast=NemoPackages.Find(main.CurrentSourceCode=="en"?AutoSpeechPolicy.English:AutoSpeechPolicy.Russian);
            if(NemoRecognizer.RuntimeAvailable&&fast!=null&&!fast.Present)suggested.Add(fast.Title+" · "+(fast.Bytes/1048576d).ToString("0.#")+" MiB");
            var compact=TinyPackages.All.First(x=>x.Slug=="en-ru-uk");
            if(TinyRecognizer.RuntimeAvailable&&!compact.Present)suggested.Add("TinyASR · "+(compact.Bytes/1048576d).ToString("0.#")+" MiB");
            if(suggested.Count!=0){
                Note(UiText.T("Recommended models for local Auto (download only with your approval):")+"\n"+string.Join("\n",suggested));
                ActionRow(UiText.T("Quick setup")+" ›","RecognitionRecommendedSetup",()=>Navigate(Recognition,Setup));
            }
        }
        if(NemoRecognizer.RuntimeAvailable)Note(UiText.T("Parakeet v3 detects language internally. Severe noise can change the language or meaning, including a negative answer. Review important recognized text. It is not selected automatically."));
        var status=new TextBlock{Foreground=muted,Margin=new Thickness(9)};AutomationProperties.SetAutomationId(status,"RecognitionStatus");rows.Children.Add(status);
        void Refresh()=>status.Text=UiText.T("Selected speech engine")+": "+RecognitionRoute.Label(main.RuntimeSettings.Recognition)+(main.RuntimeSettings.Recognition=="Auto"?" · "+main.AutoSpeechStatus:"");
        foreach(string choice in new[]{"Whisper","Auto"}.Concat(TinyRecognizer.RuntimeAvailable?new[]{"TinyASR"}:Array.Empty<string>()).Concat(NemoRecognizer.RuntimeAvailable?NemoPackages.All.Select(p=>p.Id):Array.Empty<string>()))
        {
            var b=new Button{Content=RecognitionRoute.Label(choice)};AutomationProperties.SetAutomationId(b,"Recognition."+choice);
            b.Click+=async(_,_)=>{if(await main.ChangeRecognition(choice))Refresh();else status.Text=UiText.T("Could not save setting.");};rows.Children.Add(b);
        }
        Refresh();
        ActionRow(UiText.T("Quick setup")+" ›","SettingsSpeechCalibration",()=>Navigate(Recognition,Setup));
        if(NemoRecognizer.RuntimeAvailable)ActionRow(UiText.T("Other speech model packages")+"  ›","SettingsNemo",()=>Navigate(Recognition,NemoModels));
        if(!TinyRecognizer.RuntimeAvailable)return;
        var selector=new ComboBox{ItemsSource=TinyPackages.All,DisplayMemberPath="Slug",SelectedItem=TinyPackages.ForLanguage(main.CurrentSourceCode)??TinyPackages.All[0],Margin=new Thickness(8)};
        AutomationProperties.SetAutomationId(selector,"TinyLanguagePack");rows.Children.Add(selector);
        var details=new StackPanel();rows.Children.Add(details);
        void ShowPack()
        {
            if(selector.SelectedItem is not TinyModelPack pack)return;
            details.Children.Clear();
            var text=new TextBlock{Text=pack.Id+" · "+(pack.Bytes/1048576d).ToString("0.#")+" MiB",Foreground=muted,Margin=new Thickness(8)};details.Children.Add(text);
            var open=new Button{Content=UiText.T("Import…")};AutomationProperties.SetAutomationId(open,"TinyImport");
            var verify=new Button{Content=UiText.T("Verify")};AutomationProperties.SetAutomationId(verify,"TinyVerify");
            var dl=new Button{Content=UiText.T("Download…")};AutomationProperties.SetAutomationId(dl,"TinyDownload");
            var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};AutomationProperties.SetAutomationId(cancel,"TinyCancel");
            var result=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(8)};AutomationProperties.SetAutomationId(result,"TinyPackageStatus");
            result.Text=pack.Present?UiText.T("Available locally"):UiText.T("Not installed");
            var transfer=new ModelTransferView("Tiny");var remove=RemovePackageButton("TinyRemove",pack.Id,()=>File.Exists(pack.Path),()=>ModelPackageRemoval.Remove(pack.Download),()=>{},result,open,verify,dl,selector);
            async Task Work(Func<CancellationToken,DownloadPauseControl?,Task> action,bool downloading=false)
            {
                if(activeDownload!=null)return;
                using var token=new CancellationTokenSource();activeDownload=token;
                selector.IsEnabled=back.IsEnabled=open.IsEnabled=verify.IsEnabled=dl.IsEnabled=remove.IsEnabled=false;cancel.IsEnabled=true;var pause=downloading?transfer.Begin(pack.Bytes):null;
                try{await action(token.Token,pause);result.Text=UiText.T("Installed · SHA-256 verified");}
                catch(OperationCanceledException){result.Text=UiText.T("Download cancelled. Existing model retained.");}
                catch(Exception){result.Text=UiText.T("Missing or invalid model file. Import or download verified bytes.");}
                finally{transfer.Finish(pause);activeDownload=null;selector.IsEnabled=back.IsEnabled=open.IsEnabled=verify.IsEnabled=dl.IsEnabled=true;remove.IsEnabled=File.Exists(pack.Path);cancel.IsEnabled=false;main.RefreshModelPackages();}
            }
            open.Click+=async(_,_)=>{var picker=new Microsoft.Win32.OpenFileDialog{Filter="TinyASR model (*.tzf.gz)|*.tzf.gz",CheckFileExists=true,Multiselect=false};if(picker.ShowDialog(this)==true)await Work((t,_)=>pack.ImportAsync(picker.FileName,t));};
            verify.Click+=async(_,_)=>await Work((t,_)=>ModelDownload.VerifyAsync(pack.Download,t));
            dl.Click+=async(_,_)=>{if(activeDownload!=null)return;if(KatDialog.Show(this,string.Format(UiText.T("Download {0} ({1} MiB) from its pinned publisher? This uses your network. Existing verified files remain until the new file is checked."),pack.Id,(pack.Bytes/1048576d).ToString("0.#")),UiText.T("Download model"),MessageBoxButton.YesNo)==MessageBoxResult.Yes)await Work((t,pause)=>ModelDownload.InstallAsync(pack.Download,new Progress<long>(n=>transfer.Update(pause!,n)),t,pause),true);};
            cancel.Click+=(_,_)=>activeDownload?.Cancel();
            foreach(var b in new[]{open,verify,dl,cancel,remove})details.Children.Add(b);details.Children.Add(transfer.Element);details.Children.Add(result);
        }
        selector.SelectionChanged+=(_,_)=>ShowPack();ShowPack();
    }
    private void NemoModels()
    {
        Start(UiText.T("Other speech model packages"));
        Note(UiText.T("Parakeet v3 detects language internally. Severe noise can change the language or meaning, including a negative answer. Review important recognized text. It is not selected automatically."));
        foreach(var pack in NemoPackages.All)
        {
            Note(pack.Title+" · "+string.Join(" / ",pack.Languages)+" · "+(pack.Bytes/1048576d).ToString("0.#")+" MiB · "+pack.License);
            var import=new Button{Content=UiText.T("Import verified speech package")};AutomationProperties.SetAutomationId(import,"NemoImport."+pack.Id);
            var verify=new Button{Content=UiText.T("Verify")};AutomationProperties.SetAutomationId(verify,"NemoVerify."+pack.Id);
            var download=new Button{Content=UiText.T("Download…")};AutomationProperties.SetAutomationId(download,"NemoDownload."+pack.Id);
            var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};AutomationProperties.SetAutomationId(cancel,"NemoCancel."+pack.Id);
            var status=new TextBlock{Foreground=muted,Margin=new Thickness(9),TextWrapping=TextWrapping.Wrap,Text=pack.Present?UiText.T("Available locally"):UiText.T("Not installed")};AutomationProperties.SetAutomationId(status,"NemoStatus."+pack.Id);
            var transfer=new ModelTransferView("Nemo."+pack.Id);var remove=RemovePackageButton("NemoRemove."+pack.Id,pack.Title,()=>Directory.Exists(pack.Path),()=>ModelPackageRemoval.Remove(pack),()=>{},status,import,verify,download);
            async Task Work(Func<CancellationToken,DownloadPauseControl?,Task> action,bool downloading=false)
            {
                if(activeDownload!=null)return;
                using var token=new CancellationTokenSource();activeDownload=token;back.IsEnabled=import.IsEnabled=verify.IsEnabled=download.IsEnabled=remove.IsEnabled=false;cancel.IsEnabled=true;var pause=downloading?transfer.Begin(pack.Bytes):null;
                try{await action(token.Token,pause);status.Text=UiText.T("Installed · SHA-256 verified");}
                catch(OperationCanceledException){status.Text=UiText.T("Download cancelled. Existing model retained.");}
                catch(Exception){status.Text=UiText.T("Missing or invalid model file. Import or download verified bytes.");}
                finally{transfer.Finish(pause);activeDownload=null;back.IsEnabled=import.IsEnabled=verify.IsEnabled=download.IsEnabled=true;remove.IsEnabled=Directory.Exists(pack.Path);cancel.IsEnabled=false;main.RefreshModelPackages();}
            }
            import.Click+=async(_,_)=>{var picker=new Microsoft.Win32.OpenFolderDialog{Title=UiText.T("Import verified speech package")};if(picker.ShowDialog(this)==true)await Work((t,_)=>pack.ImportAsync(picker.FolderName,t));};
            verify.Click+=async(_,_)=>await Work((t,_)=>pack.VerifyAsync(t));
            download.Click+=async(_,_)=>{if(activeDownload!=null)return;if(KatDialog.Show(this,string.Format(UiText.T("Download {0} ({1} MiB) from its pinned publisher? This uses your network. Existing verified files remain until the new file is checked."),pack.Title,(pack.Bytes/1048576d).ToString("0.#")),UiText.T("Download model"),MessageBoxButton.YesNo)==MessageBoxResult.Yes)await Work((t,pause)=>pack.DownloadAsync(new Progress<long>(n=>transfer.Update(pause!,n)),t,pause),true);};
            cancel.Click+=(_,_)=>activeDownload?.Cancel();
            var actions=new WrapPanel();foreach(var b in new[]{import,verify,download,cancel,remove})actions.Children.Add(b);rows.Children.Add(actions);rows.Children.Add(transfer.Element);rows.Children.Add(status);
        }
    }
    private void SpeechVoices()
    {
        Start(UiText.T("Voices and samples"));
        if(!SpeechService.RuntimeAvailable){Note(UiText.T("Offline voices unavailable on this device."));return;}
        Note(UiText.T("Supertonic 3 INT8 · MIT · 31 supported languages. Verified on this device. No speech text is sent online."));
        var status=new TextBlock{Foreground=muted,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(status,"SpeechVoiceStatus");rows.Children.Add(status);
        var import=new Button{Content=UiText.T("Import verified voice archive…")};
        AutomationProperties.SetAutomationId(import,"SpeechVoiceImport");
        var download=new Button{Content=UiText.T("Download verified voices…")};
        AutomationProperties.SetAutomationId(download,"SpeechVoiceDownload");
        var verify=new Button{Content=UiText.T("Verify installed voices")};
        AutomationProperties.SetAutomationId(verify,"SpeechVoiceVerify");
        var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};
        AutomationProperties.SetAutomationId(cancel,"SpeechVoiceCancel");
        var transfer=new ModelTransferView("SpeechVoice");Button? remove=null;
        bool HasLocalVoices()=>Directory.Exists(SpeechVoicePackage.InstalledPath)||File.Exists(SpeechVoicePackage.Download.Path);
        void Refresh(){status.Text=SpeechVoicePackage.Installed?UiText.T("Local voice files present; checked before use"):UiText.T("Not installed");verify.IsEnabled=SpeechVoicePackage.Installed;if(remove!=null)remove.IsEnabled=HasLocalVoices()&&voiceSample.Playing==null;}
        remove=RemovePackageButton("SpeechVoiceRemove","Supertonic 3",HasLocalVoices,ModelPackageRemoval.RemoveVoices,()=>{Refresh();RefreshVoiceSample();},status,import,download,verify);
        async Task Perform(Func<CancellationToken,DownloadPauseControl?,Task> job,bool downloading=false)
        {
            if(activeDownload!=null||voiceSample.Playing!=null)return;
            using var token=new CancellationTokenSource();activeDownload=token;back.IsEnabled=import.IsEnabled=download.IsEnabled=verify.IsEnabled=remove.IsEnabled=false;cancel.IsEnabled=true;var pause=downloading?transfer.Begin(SpeechVoicePackage.ArchiveBytes):null;RefreshVoiceSample();
            string message;
            try{await main.VoiceOutput.Unload();status.Text=UiText.T("Checking exact voice package…");await job(token.Token,pause);message="Installed · SHA-256 verified";}
            catch(OperationCanceledException){message="Cancelled.";}catch(Exception){message="Voice package unavailable or invalid; use the exact verified archive.";}
            finally{transfer.Finish(pause);activeDownload=null;back.IsEnabled=import.IsEnabled=download.IsEnabled=true;cancel.IsEnabled=false;Refresh();RefreshVoiceSample();main.RefreshModelPackages();}
            status.Text=UiText.T(message);
        }
        import.Click+=async(_,_)=>{var picker=new Microsoft.Win32.OpenFileDialog{Filter="Supertonic archive (*.tar.bz2)|*.tar.bz2",CheckFileExists=true,Multiselect=false};if(picker.ShowDialog(this)==true)await Perform((t,_)=>SpeechVoicePackage.InstallAsync(picker.FileName,t));};
        download.Click+=async(_,_)=>{if(activeDownload!=null)return;if(KatDialog.Show(this,UiText.T("Download the pinned Supertonic package (123 MiB)? Only model files are transferred."),UiText.T("Offline voices"),MessageBoxButton.YesNo)==MessageBoxResult.Yes)await Perform((t,pause)=>SpeechVoicePackage.DownloadAndInstallAsync(new Progress<long>(n=>transfer.Update(pause!,n)),t,pause),true);};
        verify.Click+=async(_,_)=>await Perform((t,_)=>SpeechVoicePackage.VerifyAsync(t));cancel.Click+=(_,_)=>activeDownload?.Cancel();
        rows.Children.Add(import);rows.Children.Add(download);rows.Children.Add(verify);rows.Children.Add(cancel);rows.Children.Add(remove);rows.Children.Add(transfer.Element);
        Note(UiText.T("Speaking speed"));
        var speedButtons=new WrapPanel{Margin=new Thickness(9)};rows.Children.Add(speedButtons);
        var speeds=new List<(double value,Button button)>();
        void UpdateSpeed(){foreach(var item in speeds)item.button.Content=(main.RuntimeSettings.SpeechSpeed==item.value?"✓ ":"")+item.value.ToString("0.##")+"×";}
        foreach(double value in new[]{1d,1.25,1.5,2d})
        {
            var button=new Button();AutomationProperties.SetAutomationId(button,"SpeechVoiceSpeed."+(int)(value*100));
            button.Click+=(_,_)=>{if(main.VoiceOutput.CanSelectSpeed(value)&&main.ChangeRuntime(main.RuntimeSettings with{SpeechSpeed=value}))UpdateSpeed();else Note(UiText.T("Could not save setting."));};
            speeds.Add((value,button));speedButtons.Children.Add(button);
        }
        UpdateSpeed();Refresh();
        Note("Listen to bundled voice samples before downloading. The chosen sample does not change your translation languages.");
        var sampleLanguages=IndexLanguages.All.Where(l=>SpeechVoicePackage.Supports(l.Code)).ToArray();
        var selector=new LanguageSelect{ItemsSource=sampleLanguages,PickerTitle=UiText.T("Voice sample language")};
        selector.SelectedItem=sampleLanguages.FirstOrDefault(l=>l.Code==(initialVoiceLanguage??main.CurrentTargetCode))??sampleLanguages.Single(l=>l.Code=="en");
        AutomationProperties.SetAutomationId(selector,"VoiceSampleLanguage");rows.Children.Add(selector);
        var preview=new Button();AutomationProperties.SetAutomationId(preview,"VoiceSamplePlay");rows.Children.Add(preview);
        var sampleStatus=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(sampleStatus,"VoiceSampleStatus");rows.Children.Add(sampleStatus);
        void UpdateSample()
        {
            string code=(selector.SelectedItem as Language)?.Code??"";
            bool playing=voiceSample.Playing!=null;
            selector.IsEnabled=activeDownload==null&&!playing;
            preview.Content=UiText.T(playing?"Stop voice sample":"Listen to voice sample");
            preview.IsEnabled=activeDownload==null&&(playing||VoiceSamplePlayback.Available(code));
            if(!playing&&activeDownload==null){import.IsEnabled=download.IsEnabled=true;verify.IsEnabled=SpeechVoicePackage.Installed;remove.IsEnabled=HasLocalVoices();}
            else if(playing){import.IsEnabled=download.IsEnabled=verify.IsEnabled=remove.IsEnabled=false;}
            sampleStatus.Text=UiText.T(playing?"Playing voice sample…":VoiceSamplePlayback.Available(code)?"Voice sample available":"Voice sample unavailable");
        }
        refreshVoiceSample=UpdateSample;selector.SelectionChanged+=(_,_)=>UpdateSample();UpdateSample();
        preview.Click+=async(_,_)=>
        {
            if(activeDownload!=null||selector.SelectedItem is not Language l)return;
            try{await voiceSample.ToggleAsync(l.Code,main.VoiceOutput.Unload);}
            catch(Exception){sampleStatus.Text=UiText.T("Voice sample playback failed.");}
        };

    }
    private void Setup()
    {
        Start(UiText.T("Quick setup"));
        if(!setupForCurrentPair)Note(UiText.T("Plan local packages for your primary language and selected target languages. Nothing is downloaded or changed until you choose an action."));
        if(quickSetup!=null)Note(UiText.T("Prepare this quick translation pair without changing the main workspace."));
        bool automaticSpeechSource=quickSetup is {Voice:true,Source:"auto"};
        if(automaticSpeechSource)Note(UiText.T("Automatic speech language checks the recording with verified Whisper; the current source choice is retained."));
        bool localRequired=quickSetup?.RequiresTranslation??(!setupForCurrentPair||main.LocalTranslationRequired);
        var languages=IndexLanguages.All;var saved=SetupProfile?.Load();
        string caption=setupForCurrentPair?UiText.T("Source language"):UiText.T("Your main language");
        var primary=new LanguageSelect{ItemsSource=languages,PickerTitle=caption,Caption=caption};
        var target=new LanguageSelect{ItemsSource=languages,PickerTitle=UiText.T("Target language"),Caption=UiText.T("Target language")};
        string sourceCode=saved?.Primary??quickSetup?.Source??
            (setupForCurrentPair?main.CurrentSourceCode:
                SetupSelection.InitialPrimary(CultureInfo.CurrentUICulture.Name,CultureInfo.CurrentCulture.Name));
        var first=quickSetup!=null&&sourceCode=="auto"?TextLanguageDetector.Automatic:
            languages.FirstOrDefault(l=>l.Code==sourceCode)??languages.Single(l=>l.Code=="en");
        var second=languages.FirstOrDefault(l=>l.Code==(saved?.Targets.FirstOrDefault()??quickSetup?.Target??main.CurrentTargetCode)&&l.Code!=first.Code)??languages.First(l=>l.Code==(first.Code=="ru"?"en":"ru"));
        var targets=saved?.Targets.Select(code=>languages.Single(l=>l.Code==code)).ToList()??new List<Language>{second};
        primary.SelectedItem=first;target.SelectedItem=second;
        AutomationProperties.SetAutomationId(primary,"SetupPrimary");AutomationProperties.SetAutomationId(target,"SetupTarget");
        var device=string.Format(UiText.T("Device: {0} · {1} logical processors · {2:0.#} GiB RAM"),System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture,Environment.ProcessorCount,IndexCapability.TotalUsableMemory/1073741824d);
        Note(device);
        var pair=new System.Windows.Controls.Primitives.UniformGrid{Columns=2};
        pair.SizeChanged+=(_,e)=>pair.Columns=e.NewSize.Width<480?1:2;
        pair.Children.Add(primary);pair.Children.Add(target);rows.Children.Add(pair);
        var selectedList=new WrapPanel{Margin=new Thickness(9)};rows.Children.Add(selectedList);
        var add=new LanguageSelect{PickerTitle=UiText.T("Add target language"),HorizontalContentAlignment=HorizontalAlignment.Center};
        AutomationProperties.SetAutomationId(add,"SetupAddTarget");rows.Children.Add(add);
        var saveLanguages=new Button{HorizontalAlignment=HorizontalAlignment.Left};
        if(SetupProfile!=null){
            AutomationProperties.SetAutomationId(saveLanguages,"SetupSaveLanguages");
            rows.Children.Add(saveLanguages);
        }
        var indexState=IndexCapability.Status();
        if(main.HasIndexRuntime&&!indexState.available)Note(UiText.IndexReason(indexState.reason));
        var index=new CheckBox{Content=UiText.T("More accurate translation")+" · Index9B",IsChecked=indexState.available&&(quickSetup?.Accurate??(localRequired&&main.AccuratePreference)),IsEnabled=indexState.available,Margin=new Thickness(8)};
        bool indexTouched=false;
        TranslationModelPreference SetupModelPreference()=>indexTouched?(index.IsChecked==true?TranslationModelPreference.Index9B:TranslationModelPreference.VoxNexus):main.TranslationPreference;
        var speech=new CheckBox{Content=UiText.T("Voice"),IsChecked=main.HasSpeechRuntime&&(quickSetup?.Voice??saved?.Speech??(!setupForCurrentPair||main.IsVoiceMode)),IsEnabled=main.HasSpeechRuntime,Margin=new Thickness(8)};
        var image=new CheckBox{Content=UiText.T("Image"),IsChecked=main.HasOcrRuntime&&(quickSetup is null&&(saved?.Images??(!setupForCurrentPair||main.IsImageMode))),IsEnabled=main.HasOcrRuntime,Margin=new Thickness(8)};
        var voices=new CheckBox{Content=UiText.T("Offline voices"),IsChecked=SpeechService.RuntimeAvailable&&(saved?.Voices??false),IsEnabled=SpeechService.RuntimeAvailable,Margin=new Thickness(8)};
        var twoWay=new CheckBox{Content=UiText.T("Two-way translation"),IsChecked=quickSetup is null&&main.RuntimeSettings.TwoWay,Margin=new Thickness(8)};
        var autoVoice=new CheckBox{Content=UiText.T("Speak automatically"),IsChecked=main.RuntimeSettings.SpeakAutomatically(true),Margin=new Thickness(8)};
        var recognitionDraft=main.RuntimeSettings.Recognition;
        foreach(var (check,id) in new[]{(twoWay,"SetupTwoWay"),(speech,"SetupSpeech"),(autoVoice,"SetupAutomaticSpeech"),(index,"SetupIndex"),(image,"SetupImage"),(voices,"SetupVoices")}){AutomationProperties.SetAutomationId(check,id);rows.Children.Add(check);}
        var routeLabel=new TextBlock{Text=UiText.T("Selected speech engine"),TextWrapping=TextWrapping.Wrap,Foreground=muted,Margin=new Thickness(9)};rows.Children.Add(routeLabel);
        var routePicker=new ComboBox{Margin=new Thickness(9)};
        var choices=new[]{"Auto"}.Concat(main.HasSpeechRuntime?new[]{"Whisper"}:Array.Empty<string>()).Concat(TinyRecognizer.RuntimeAvailable?new[]{"TinyASR"}:Array.Empty<string>()).Concat(NemoRecognizer.RuntimeAvailable?NemoPackages.All.Select(p=>p.Id):Array.Empty<string>()).Append(recognitionDraft).Distinct().ToArray();
        foreach(string choice in choices){var item=new ComboBoxItem{Tag=choice,Content=RecognitionRoute.Label(choice)};routePicker.Items.Add(item);}
        routePicker.SelectedItem=routePicker.Items.OfType<ComboBoxItem>().FirstOrDefault(i=>(string)i.Tag==recognitionDraft)??routePicker.Items[0];
        AutomationProperties.SetAutomationId(routePicker,"SetupRecognition");rows.Children.Add(routePicker);
        // The quick window resumes its existing request. Done never applies
        // language or runtime preferences, so do not offer edits it would ignore.
        if(quickSetup!=null){
            pair.IsEnabled=false;
            selectedList.Visibility=add.Visibility=twoWay.Visibility=autoVoice.Visibility=Visibility.Collapsed;
            routeLabel.Visibility=routePicker.Visibility=Visibility.Collapsed;
            image.Visibility=speech.Visibility=index.Visibility=Visibility.Collapsed;
        }
        else if(recognitionDraft=="Auto"&&!LocalHistory.Options.Diagnostics){routeLabel.Visibility=routePicker.Visibility=Visibility.Collapsed;Note(UiText.T("Auto speech model selected. Test speed and quality for your chosen languages."));}
        var details=new StackPanel();rows.Children.Add(details);
        var remember=new CheckBox{Content=UiText.T("Remember consent for these exact packages on unrestricted networks"),Margin=new Thickness(8)};
        AutomationProperties.SetAutomationId(remember,"SetupRememberConsent");rows.Children.Add(remember);
        var revoke=new Button{Content=UiText.T("Forget automatic download permissions"),HorizontalAlignment=HorizontalAlignment.Left};
        AutomationProperties.SetAutomationId(revoke,"SetupForgetConsent");rows.Children.Add(revoke);
        foreach(var option in new ContentControl[]{index,autoVoice,twoWay,voices,speech,image,remember,revoke})WrapLabel(option);
        revoke.Click+=(_,_)=>{try{ModelSetupConsent.Save(Array.Empty<string>());remember.IsChecked=false;}catch(IOException){summaryFailure();}catch(UnauthorizedAccessException){summaryFailure();}};
        void summaryFailure()=>KatDialog.Show(this,UiText.T("Could not save setting."));
        var summary=new TextBlock{Foreground=muted,Margin=new Thickness(8),TextWrapping=TextWrapping.Wrap};AutomationProperties.SetAutomationId(summary,"SetupSummary");rows.Children.Add(summary);
        var verify=new Button{Content=UiText.T("Verify selected packages")};AutomationProperties.SetAutomationId(verify,"SetupVerify");
        var download=new Button{Content=UiText.T("Download missing selected packages…"),IsEnabled=false};AutomationProperties.SetAutomationId(download,"SetupDownloadMissing");
        var localInstall=new Button{Content=UiText.T("Install bundled model"),IsEnabled=false,Visibility=Visibility.Collapsed};AutomationProperties.SetAutomationId(localInstall,"SetupInstallBundled");
        var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};AutomationProperties.SetAutomationId(cancel,"SetupCancel");
        var apply=new Button{Content=UiText.T(quickSetup==null?"Apply first language pair":"Done"),IsEnabled=false};AutomationProperties.SetAutomationId(apply,"SetupApply");
        var actions=new WrapPanel();
        foreach(var button in new[]{verify,download,localInstall,cancel,apply}){
            WrapLabel(button);
            actions.Children.Add(button);
        }
        rows.Children.Add(actions);
        var transferView=new ModelTransferView("Setup");rows.Children.Add(transferView.Element);
        SetupPlan? plan=null;var missing=new List<SetupRequirement>();var statuses=new Dictionary<string,TextBlock>();bool verified=false;
        var importVox=new Button{Content=UiText.T("Import verified translation package"),HorizontalContentAlignment=HorizontalAlignment.Left};
        WrapLabel(importVox);AutomationProperties.SetAutomationId(importVox,"SetupTranslation");rows.Children.Add(importVox);
        importVox.Click+=async(_,_)=>{
            if(activeDownload!=null)return;
            if(quickSetup==null){Close();main.OpenModelImport("text");return;}
            var picker=new Microsoft.Win32.OpenFileDialog{Filter="VoxNexus model (*.gguf)|*.gguf",CheckFileExists=true,Multiselect=false};
            if(picker.ShowDialog(this)!=true)return;
            using var token=new CancellationTokenSource();activeDownload=token;importVox.IsEnabled=back.IsEnabled=primary.IsEnabled=target.IsEnabled=add.IsEnabled=index.IsEnabled=speech.IsEnabled=image.IsEnabled=voices.IsEnabled=twoWay.IsEnabled=autoVoice.IsEnabled=routePicker.IsEnabled=selectedList.IsEnabled=verify.IsEnabled=download.IsEnabled=localInstall.IsEnabled=apply.IsEnabled=remember.IsEnabled=revoke.IsEnabled=false;cancel.IsEnabled=true;
            bool installed=false;string? failure=null;
            try{summary.Text=UiText.T("Checking model size and SHA-256…");await VoxPackage.ImportAsync(picker.FileName,VoxPackage.InstalledPath,token.Token);installed=true;}
            catch(OperationCanceledException){failure=UiText.T("Model import cancelled.");}
            catch(Exception){failure=UiText.T("Model import failed: use the exact Kat VoxNexus Q4_0 package.");}
            finally{activeDownload=null;importVox.IsEnabled=back.IsEnabled=primary.IsEnabled=target.IsEnabled=add.IsEnabled=twoWay.IsEnabled=autoVoice.IsEnabled=routePicker.IsEnabled=selectedList.IsEnabled=verify.IsEnabled=remember.IsEnabled=revoke.IsEnabled=true;
                index.IsEnabled=indexState.available;speech.IsEnabled=main.HasSpeechRuntime;image.IsEnabled=main.HasOcrRuntime;voices.IsEnabled=SpeechService.RuntimeAvailable;cancel.IsEnabled=false;}
            if(IsVisible){Render();if(installed)await Work(false);else if(failure!=null)summary.Text=failure;}
        };
        if(quickSetup==null)ActionRow(UiText.T("Test speech speed and quality")+" ›","SetupSpeechCalibration",()=>{
            if(activeDownload==null){
                string primaryCode=(primary.SelectedItem as Language)?.Code??first.Code;
                string[] scope=twoWay.IsChecked==true?new[]{primaryCode}.Concat(targets.Select(l=>l.Code)).ToArray():new[]{primaryCode};
                VisitSetupPage(()=>SpeechPerformance(primaryCode,scope));
            }
        });
        ActionRow(UiText.T("Local model performance")+" ›","SetupVoxPerformance",()=>VisitSetupPage(()=>VoxPerformance(targets[0].Code)));
        if(indexState.available)ActionRow(UiText.T("Benchmark Index9B locally")+" ›","SetupIndexPerformance",()=>VisitSetupPage(IndexPerformance));
        if(quickSetup==null)ActionRow(UiText.T("Models and voices")+" ›","SetupManage",()=>VisitSetupPage(Models));
        void VisitSetupPage(Action open)
        {
            if(activeDownload!=null)return;
            // Return to the in-memory draft, including its order and scroll
            // position. A package may have changed, so re-plan on return.
            var draft=rows.Children.Cast<UIElement>().ToArray();
            double offset=scroll.VerticalOffset;
            string priorRoute=main.RuntimeSettings.Recognition;
            Navigate(()=>{
                Start(UiText.T("Quick setup"));
                foreach(var row in draft)rows.Children.Add(row);
                if(priorRoute!=main.RuntimeSettings.Recognition)
                    routePicker.SelectedItem=routePicker.Items.OfType<ComboBoxItem>().FirstOrDefault(i=>(string)i.Tag==main.RuntimeSettings.Recognition)??routePicker.SelectedItem;
                Render();
                scroll.ScrollToVerticalOffset(offset);
            },open);
        }
        SetupSelection Draft(Language source)=>new(source.Code,targets.Select(l=>l.Code).ToArray(),
            index.IsChecked==true,speech.IsChecked==true,image.IsChecked==true,voices.IsChecked==true);
        void UpdateSaveLanguages(Language source)
        {
            bool unchanged=saved!=null&&saved.Primary==source.Code&&saved.Targets.SequenceEqual(targets.Select(l=>l.Code));
            saveLanguages.Content=unchanged?UiText.T("Languages saved"):UiText.T("Save languages");
            WrapLabel(saveLanguages);
            saveLanguages.IsEnabled=!unchanged&&targets.Count>0;
        }
        // Saving the languages requires no downloads, runtime changes or verified models.
        saveLanguages.Click+=(_,_)=>{
            if(SetupProfile==null||activeDownload!=null||primary.SelectedItem is not Language src||targets.Count==0)return;
            var draft=Draft(src);
            var choice=saved==null?draft:saved with{Primary=draft.Primary,Targets=draft.Targets};
            try{SetupProfile.Save(choice);saved=choice;UpdateSaveLanguages(src);}
            catch(IOException){summaryFailure();}catch(UnauthorizedAccessException){summaryFailure();}
        };
        void Render()
        {
            if(activeDownload!=null)return;
            details.Children.Clear();selectedList.Children.Clear();statuses.Clear();missing.Clear();verified=false;download.IsEnabled=localInstall.IsEnabled=apply.IsEnabled=false;localInstall.Visibility=Visibility.Collapsed;
            if(primary.SelectedItem is not Language src)return;
            if(SetupProfile!=null)UpdateSaveLanguages(src);
            target.ItemsSource=languages.Where(l=>l.Code!=src.Code);
            if(targets.Count>0&&!Equals(target.SelectedItem,targets[0]))target.SelectedItem=targets[0];
            add.ItemsSource=languages.Where(l=>l.Code!=src.Code&&!targets.Any(t=>t.Code==l.Code));
            add.Content=add.PickerTitle;WrapLabel(add);
            if(quickSetup==null)add.Visibility=targets.Count<15?Visibility.Visible:Visibility.Collapsed;
            foreach(var language in targets)
            {
                var remove=new Button{Content=LanguageSelect.Display(language,UiText.Current)+" ×"};
                WrapLabel(remove);AutomationProperties.SetAutomationId(remove,"SetupRemove."+language.Code);remove.IsEnabled=targets.Count>1;
                remove.Click+=(_,_)=>{targets.Remove(language);Render();};selectedList.Children.Add(remove);
            }
            if(targets.Count==0){summary.Text=UiText.T("Choose at least one target language.");verify.IsEnabled=false;plan=null;return;}
            plan=LanguageSetupPlan.Build(src.Code,targets.Select(l=>l.Code),index.IsChecked==true,speech.IsChecked==true,image.IsChecked==true,voices.IsChecked==true,recognitionDraft,main.HasSpeechRuntime,TinyRecognizer.RuntimeAvailable,NemoRecognizer.RuntimeAvailable,main.HasOcrRuntime,SpeechService.RuntimeAvailable,setupForCurrentPair,localRequired,twoWay.IsChecked==true,VoxBundledPackage.Available,SetupModelPreference(),main.TranslationAvailability,automaticSpeechSource);
            foreach(var model in plan.Requirements)
            {
                var status=new TextBlock{Text=model.Name+" · "+(model.TransferBytes/1048576d).ToString("0.#")+" MiB · "+UiText.T("Not verified"),Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(8,3,8,3)};
                AutomationProperties.SetAutomationId(status,"SetupPackage."+model.Id);details.Children.Add(status);statuses[model.Id]=status;
            }
            if(plan.Unsupported.Count>0)details.Children.Add(new TextBlock{Text=UiText.T("Unsupported requested features")+": "+string.Join(" · ",plan.Unsupported),Foreground=Brushes.Orange,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(8)});
            summary.Text=string.Format(UiText.T("Selected packages: {0} · verify to calculate missing downloads."),plan.Requirements.Count);
            verify.IsEnabled=plan.Requirements.Count>0;
        }
        void RefreshActions()
        {
            long bytes=missing.Where(x=>x.Download!=null).Sum(x=>x.TransferBytes);
            summary.Text=string.Format(UiText.T("Missing or invalid: {0} · up to {1} MiB pinned downloads."),missing.Count,(bytes/1048576d).ToString("0.#"));
            if(missing.Any(x=>x.LocalInstall!=null))summary.Text+=" "+UiText.T("Local bundle available · verified on installation");
            if(missing.Any(x=>x.Download==null&&x.LocalInstall==null))summary.Text+=" "+UiText.T("VoxNexus requires the verified local package import.");
            bool indexReady=plan?.Requirements.Any(x=>x.Id=="index")!=true||IndexCapability.Status().ready;
            if(localRequired&&!indexReady)summary.Text+=" "+UiText.T("Index requires a verified compatible model and benchmark.");
            download.IsEnabled=verified&&missing.Any(x=>x.Download!=null);localInstall.IsEnabled=verified&&missing.Any(x=>x.LocalInstall!=null);localInstall.Visibility=localInstall.IsEnabled?Visibility.Visible:Visibility.Collapsed;
            apply.IsEnabled=verified&&missing.Count==0&&plan?.Unsupported.Count==0&&indexReady;
        }
        async Task Work(bool transfer,bool automatic=false,bool local=false)
        {
            if(activeDownload!=null||plan is null)return;
            if((transfer||local)&&!verified)return;
            var pending=local?missing.Where(x=>x.LocalInstall!=null).ToArray():transfer?missing.Where(x=>x.Download!=null).ToArray():Array.Empty<SetupRequirement>();
            if(local&&(pending.Length==0||KatDialog.Show(this,UiText.T("Install the bundled VoxNexus model from local files? No network transfer. Existing verified files remain until the new model is checked."),UiText.T("Install bundled model"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes))return;
            if(transfer){
                if(automatic){
                    if(!LanguageSetupPlan.CanDownloadAutomatically(missing,ModelSetupConsent.Load(),ModelSetupConsent.IsUnrestricted()))return;
                }else{
                    string manifest=string.Join("\n",pending.Select(x=>x.Name+" · "+(x.TransferBytes/1048576d).ToString("0.#")+" MiB"));
                    if(pending.Length==0||KatDialog.Show(this,UiText.T("Download the listed missing verified model packages from their pinned publishers? No translation text is sent. Cancel stops further downloads; verified files already installed are retained.")+"\n\n"+manifest,UiText.T("Download model"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
                    if(remember.IsChecked==true)try{ModelSetupConsent.Save(ModelSetupConsent.Load().Concat(pending.Select(x=>x.ConsentKey).OfType<string>()));}
                    catch(IOException){summary.Text=UiText.T("Could not save setting.");return;}catch(UnauthorizedAccessException){summary.Text=UiText.T("Could not save setting.");return;}
                }
            }
            using var token=new CancellationTokenSource();activeDownload=token;back.IsEnabled=primary.IsEnabled=target.IsEnabled=add.IsEnabled=index.IsEnabled=speech.IsEnabled=image.IsEnabled=voices.IsEnabled=twoWay.IsEnabled=autoVoice.IsEnabled=routePicker.IsEnabled=selectedList.IsEnabled=verify.IsEnabled=download.IsEnabled=localInstall.IsEnabled=apply.IsEnabled=remember.IsEnabled=revoke.IsEnabled=importVox.IsEnabled=false;cancel.IsEnabled=true;
            saveLanguages.IsEnabled=false;
            verified=false;var pause=transfer?transferView.Begin(pending.Sum(x=>x.TransferBytes)):null;long transferred=0;var monitor=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(3)};
            if(automatic){monitor.Tick+=(_,_)=>{if(!ModelSetupConsent.IsUnrestricted())token.Cancel();};monitor.Start();}
            try
            {
                int revision=0;
                foreach(var model in pending)
                {
                    token.Token.ThrowIfCancellationRequested();
                    if(automatic&&!ModelSetupConsent.IsUnrestricted())throw new OperationCanceledException();
                    statuses[model.Id].Text=model.Name+" · "+UiText.T(local?"Installing bundled model locally…":"Starting download…");
                    long offset=transferred;int stage=revision;
                    var progress=new Progress<long>(n=>{if(activeDownload==token&&stage==revision){statuses[model.Id].Text=model.Name+" · "+UiText.T(local?"Installing bundled model locally…":"Downloaded ")+(100d*n/model.TransferBytes).ToString("0")+"%";if(pause!=null)transferView.Update(pause,offset+n);}});
                    if(pause!=null){if(model.PausableDownload==null)throw new InvalidOperationException("Missing exact pausable transfer.");await model.PausableDownload(progress,token.Token,pause);transferred+=model.TransferBytes;}
                    else await model.LocalInstall!(progress,token.Token);
                    revision++;
                    if(pause!=null)transferView.Update(pause,transferred);
                }
                missing.Clear();
                summary.Text=UiText.T("Checking model size and SHA-256…");
                foreach(var model in plan.Requirements)
                {
                    token.Token.ThrowIfCancellationRequested();
                    statuses[model.Id].Text=model.Name+" · "+summary.Text;
                    try{await model.Verify(token.Token);statuses[model.Id].Text=model.Name+" · "+UiText.T("Installed · SHA-256 verified");}
                    catch(Exception ex) when(ex is IOException or InvalidDataException){missing.Add(model);statuses[model.Id].Text=model.Name+" · "+UiText.T("Missing or invalid model file. Import or download verified bytes.");}
                    catch(UnauthorizedAccessException){missing.Add(model);statuses[model.Id].Text=model.Name+" · "+UiText.T("Missing or invalid model file. Import or download verified bytes.");}
                }
                token.Token.ThrowIfCancellationRequested();
                verified=true;
            }
            catch(OperationCanceledException){summary.Text=UiText.T("Cancelled. Verified installed files retained; verify again.");}
            catch(Exception){summary.Text=UiText.T(local?"Local bundle verification or installation failed. Existing model retained.":"Download failed. Existing model retained. Check publisher access, storage and retry.");}
            finally{monitor.Stop();transferView.Finish(pause);activeDownload=null;back.IsEnabled=primary.IsEnabled=target.IsEnabled=add.IsEnabled=twoWay.IsEnabled=autoVoice.IsEnabled=routePicker.IsEnabled=selectedList.IsEnabled=verify.IsEnabled=remember.IsEnabled=revoke.IsEnabled=importVox.IsEnabled=true;index.IsEnabled=indexState.available;speech.IsEnabled=main.HasSpeechRuntime;image.IsEnabled=main.HasOcrRuntime;voices.IsEnabled=SpeechService.RuntimeAvailable;cancel.IsEnabled=false;if(verified)RefreshActions();
                if(SetupProfile!=null&&primary.SelectedItem is Language src)UpdateSaveLanguages(src);
            }
        }
        // The visible target is the first applied pair. Adding a second language
        // must never silently change that pair or reuse a previous verification.
        add.SelectionChanged+=(_,_)=>{
            if(add.SelectedItem is not Language l)return;
            add.SelectedItem=null;
            if(targets.Count<15&&add.ItemsSource.Contains(l))targets.Add(l);
            Render();
        };
        target.SelectionChanged+=(_,_)=>{
            if(target.SelectedItem is not Language l||targets.FirstOrDefault()==l)return;
            int existing=targets.IndexOf(l);
            if(existing>0)targets[existing]=targets[0];
            targets[0]=l;
            Render();
        };
        var previousPrimary=first;
        primary.SelectionChanged+=(_,_)=>{
            if(primary.SelectedItem is not Language src||src==previousPrimary)return;
            int existing=targets.IndexOf(src);
            if(existing>=0)targets[existing]=previousPrimary;
            previousPrimary=src;
            Render();
        };
        index.Checked+=(_,_)=>indexTouched=true;index.Unchecked+=(_,_)=>indexTouched=true;
        foreach(var check in new[]{twoWay,index,speech,image,voices}){check.Checked+=(_,_)=>Render();check.Unchecked+=(_,_)=>Render();}
        routePicker.SelectionChanged+=(_,_)=>{if(routePicker.SelectedItem is ComboBoxItem item&&item.Tag is string choice){recognitionDraft=choice;Render();}};
        verify.Click+=async(_,_)=>await Work(false);download.Click+=async(_,_)=>await Work(true);localInstall.Click+=async(_,_)=>await Work(false,local:true);cancel.Click+=(_,_)=>activeDownload?.Cancel();
        apply.Click+=async(_,_)=>{
            if(activeDownload!=null||!verified||!apply.IsEnabled||primary.SelectedItem is not Language p||targets.Count==0)return;
            if(quickSetup!=null){Close();return;}
            var prior=main.RuntimeSettings;
            try{
                if(recognitionDraft!=prior.Recognition&&!await main.ChangeRecognition(recognitionDraft)){summary.Text=UiText.T("Could not save setting.");return;}
                if(!main.ChangeRuntime(main.RuntimeSettings with{TwoWay=twoWay.IsChecked==true,VoiceAutoSpeak=autoVoice.IsChecked==true})||
                    !main.ApplySetupPair(p.Code,targets[0].Code,index.IsChecked==true,true,indexTouched)){
                    main.ChangeRuntime(prior);summary.Text=UiText.T("Could not save setting.");return;
                }
                SetupProfile?.Save(Draft(p));Close();
            }catch(IOException){main.ChangeRuntime(prior);summary.Text=UiText.T("Could not save setting.");}catch(UnauthorizedAccessException){main.ChangeRuntime(prior);summary.Text=UiText.T("Could not save setting.");}
        };
        Render();
        if(setupForCurrentPair){
            int openingPage=pageGeneration;
            Loaded+=async(_,_)=>{
                if(openingPage!=pageGeneration)return;
                await Work(false);
                if(openingPage==pageGeneration&&verified&&LanguageSetupPlan.CanDownloadAutomatically(missing,ModelSetupConsent.Load(),ModelSetupConsent.IsUnrestricted()))await Work(true,true);
                // Verified files alone do not qualify Index. Keep the benchmark
                // action visible until the same gate as the Apply button passes.
                if(openingPage==pageGeneration&&verified&&apply.IsEnabled&&activeDownload==null)Close();
            };
        }
    }
    private Button RemovePackageButton(string id,string name,Func<bool> present,Action remove,Action refresh,TextBlock status,params Control[] incompatible)
    {
        var button=new Button{Content=UiText.T("Remove model package…"),IsEnabled=present()};
        AutomationProperties.SetAutomationId(button,id);
        button.Click+=async(_,_)=>{
            if(activeDownload!=null||!present())return;
            if(!ModelRemovalPrompt.Confirm(this,name))return;
            using var token=new CancellationTokenSource();activeDownload=token;removingPackage=true;button.IsEnabled=back.IsEnabled=false;
            foreach(var sibling in incompatible)sibling.IsEnabled=false;
            string message;
            try{
                if(!await main.ReleaseModelsAsync(true))throw new IOException("Model in use.");
                token.Token.ThrowIfCancellationRequested();await Task.Run(remove,token.Token);
                message=UiText.T("Model package removed.");
            }catch(OperationCanceledException){message=UiText.T("Cancelled.");}
            catch(Exception){message=UiText.T("Could not remove the model package. Check local files and try again.");}
            finally{removingPackage=false;activeDownload=null;back.IsEnabled=true;foreach(var sibling in incompatible)sibling.IsEnabled=true;button.IsEnabled=present();main.RefreshModelPackages();refresh();}
            status.Text=message;
        };
        return button;
    }
    private void PackageRow(DownloadModel model,string id,string mode,bool allowInstall=true)
    {
        var row=new StackPanel{Margin=new Thickness(8,3,8,7)};
        row.Children.Add(new TextBlock{Text=model.Name+" · "+(model.Bytes/1048576d).ToString("0.#")+" MiB",Foreground=Brushes.White,TextWrapping=TextWrapping.Wrap});
        var status=new TextBlock{Text=UiText.T(File.Exists(model.Path)?"Local file; integrity checked before use":"Not installed"),Foreground=muted,TextWrapping=TextWrapping.Wrap};
        AutomationProperties.SetAutomationId(status,id+"Status");row.Children.Add(status);var actions=new WrapPanel();
        var download=new Button{Content=UiText.T("Download…")};AutomationProperties.SetAutomationId(download,id+"Download");
        var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};AutomationProperties.SetAutomationId(cancel,id+"Cancel");
        var import=new Button{Content=UiText.T("Import…")};AutomationProperties.SetAutomationId(import,id);
        var verify=new Button{Content=UiText.T("Verify"),IsEnabled=File.Exists(model.Path)};AutomationProperties.SetAutomationId(verify,id+"Verify");
        var transfer=new ModelTransferView(id);var remove=RemovePackageButton(id+"Remove",model.Name,()=>File.Exists(model.Path),()=>ModelPackageRemoval.Remove(model),()=>verify.IsEnabled=File.Exists(model.Path),status,download,import,verify);
        verify.Click+=async(_,_)=>{if(activeDownload!=null)return;using var token=new CancellationTokenSource();activeDownload=token;verify.IsEnabled=remove.IsEnabled=back.IsEnabled=download.IsEnabled=import.IsEnabled=false;cancel.IsEnabled=true;try{await ModelDownload.VerifyAsync(model,token.Token);status.Text=UiText.T("Installed · SHA-256 verified");}catch(Exception){status.Text=UiText.T("Missing or invalid model file. Import or download verified bytes.");}finally{activeDownload=null;back.IsEnabled=download.IsEnabled=import.IsEnabled=true;cancel.IsEnabled=false;verify.IsEnabled=remove.IsEnabled=File.Exists(model.Path);}};
        import.Click+=(_,_)=>{if(activeDownload is null){Close();main.OpenModelImport(mode);}};
        cancel.Click+=(_,_)=>activeDownload?.Cancel();
        download.Click+=async(_,_)=>{
            if(activeDownload is not null)return;
            if(KatDialog.Show(this,string.Format(UiText.T("Download {0} ({1} MiB) from its pinned publisher? This uses your network. Existing verified files remain until the new file is checked."),model.Name,(model.Bytes/1048576d).ToString("0.#")),UiText.T("Download model"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
            using var token=new CancellationTokenSource();activeDownload=token;
            back.IsEnabled=false;download.IsEnabled=false;import.IsEnabled=false;cancel.IsEnabled=true;verify.IsEnabled=remove.IsEnabled=false;var pause=transfer.Begin(model.Bytes);
            try{status.Text=UiText.T("Starting download…");await ModelDownload.InstallAsync(model,new Progress<long>(n=>transfer.Update(pause,n)),token.Token,pause);status.Text=UiText.T("Installed · SHA-256 verified");}
            catch(OperationCanceledException){status.Text=UiText.T("Download cancelled. Existing model retained.");}
            catch(Exception){status.Text=UiText.T("Download failed. Existing model retained. Check publisher access, storage and retry.");}
            finally{transfer.Finish(pause);activeDownload=null;back.IsEnabled=true;download.IsEnabled=true;import.IsEnabled=true;cancel.IsEnabled=false;verify.IsEnabled=remove.IsEnabled=File.Exists(model.Path);main.RefreshModelPackages();}
        };
        if(allowInstall)actions.Children.Add(download);
        actions.Children.Add(cancel);
        if(allowInstall)actions.Children.Add(import);
        actions.Children.Add(verify);actions.Children.Add(remove);row.Children.Add(actions);row.Children.Add(transfer.Element);rows.Children.Add(row);
    }
    private void Interface()
    {
        Start(UiText.T("Interface"));
        Note(UiText.T("Application language"));
        var labels=new[]{("system",UiText.T("System language")),("en","English"),("ru","Русский"),("es","Español"),("tr","Türkçe")};
        var choices=new WrapPanel{Margin=new Thickness(9)};rows.Children.Add(choices);
        var localeStatus=new TextBlock{Foreground=muted,Margin=new Thickness(9),TextWrapping=TextWrapping.Wrap};
        AutomationProperties.SetAutomationId(localeStatus,"SettingsInterfaceLanguageStatus");rows.Children.Add(localeStatus);
        var localeButtons=new List<(string code,string caption,Button button)>();
        void RefreshLocaleButtons(){foreach(var item in localeButtons)item.button.Content=(UiText.Preference==item.code?"✓ ":"")+item.caption;}
        foreach(var (code,caption) in labels)
        {
            var button=new Button{Content=caption};
            AutomationProperties.SetAutomationId(button,"SettingsInterfaceLanguage."+code);
            button.Click+=(_,_)=>{
                if(UiText.Save(code)){RefreshLocaleButtons();localeStatus.Text=UiText.T("Restart Kat to apply the interface language.");}
                else localeStatus.Text=UiText.T("Could not save setting.");
            };
            choices.Children.Add(button);localeButtons.Add((code,caption,button));
        }
        RefreshLocaleButtons();
        var tray=new CheckBox{Content=UiText.T("Show Kat in the notification area"),IsChecked=main.TrayAvailable,Margin=new Thickness(12)};
        AutomationProperties.SetAutomationId(tray,"SettingsTray");bool restoringTray=false;
        void SetTray(object sender,RoutedEventArgs e)
        {
            if(restoringTray)return;
            if(!main.ChangeTray(tray.IsChecked==true)){restoringTray=true;tray.IsChecked=main.TrayAvailable;restoringTray=false;Note(UiText.T("Could not change the tray icon. Previous setting retained."));}
        }
        tray.Checked+=SetTray;tray.Unchecked+=SetTray;rows.Children.Add(tray);
        Note(UiText.T("The tray icon is available only while Kat is running; closing Kat quits the application."));
        var check=new CheckBox{Content=UiText.T("Show diagnostics"),IsChecked=LocalHistory.Options.Diagnostics,Margin=new Thickness(12)};
        AutomationProperties.SetAutomationId(check,"SettingsDiagnostics");
        void Persist(object sender,RoutedEventArgs e){try{LocalHistory.SaveOptions(LocalHistory.Options with{Diagnostics=check.IsChecked==true});main.ApplyDiagnostics();}catch(IOException){Note(UiText.T("Could not save setting."));}catch(UnauthorizedAccessException){Note(UiText.T("Could not save setting."));}}
        check.Checked+=Persist;check.Unchecked+=Persist;
        rows.Children.Add(check);Note(UiText.T("Show processing details and the diagnostics icon in the main toolbar."));
    }
    private void Shortcuts()
    {
        Start("Keyboard shortcuts");
        var rowsByAction=new Dictionary<DesktopShortcutAction,(Button button,TextBlock warning)>();
        static string Title(DesktopShortcutAction action)=>UiText.T(action switch{
            DesktopShortcutAction.SelectedText=>"Translate selected text",DesktopShortcutAction.ScreenRegion=>"Translate screen region",
            DesktopShortcutAction.Submit=>"Translate text",DesktopShortcutAction.ImageOpen=>"Open image…",
            DesktopShortcutAction.ImagePaste=>"Paste image",_=>"Cancel / close a popup"});
        void Refresh(){
            foreach(var pair in rowsByAction){
                var state=main.Shortcut(pair.Key);var b=pair.Value.button;
                string value=state.Choice?.ToString()??UiText.T("Disabled");b.Content=value;
                AutomationProperties.SetName(b,Title(pair.Key)+", "+value);
                AutomationProperties.SetItemStatus(b,state.Choice==null?UiText.T("Disabled"):state.Registered?UiText.T("Shortcut registered"):UiText.T("Shortcut unavailable"));
                pair.Value.warning.Text=HotkeyPreferences.Global(pair.Key)&&state.Choice!=null&&!state.Registered?UiText.T("Shortcut unavailable"):"";
                pair.Value.warning.Visibility=pair.Value.warning.Text.Length>0?Visibility.Visible:Visibility.Collapsed;
            }
        }
        void Record(DesktopShortcutAction action){
            var prompt=new Window{Owner=this,Title=Title(action),WindowStyle=WindowStyle.None,ResizeMode=ResizeMode.NoResize,Width=440,Height=245,WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false,
                Background=new SolidColorBrush(Color.FromRgb(28,28,28)),Foreground=Brushes.White,FontFamily=(FontFamily)FindResource("KatFont"),FontSize=16};
            var panel=new StackPanel{Margin=new Thickness(24)};
            panel.Children.Add(new TextBlock{Text=Title(action),FontWeight=FontWeights.SemiBold,FontSize=19,TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,14)});
            panel.Children.Add(new TextBlock{Text=UiText.T("Press a new keyboard shortcut"),TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,10)});
            var error=new TextBlock{Foreground=Brushes.Orange,TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,8)};
            AutomationProperties.SetAutomationId(error,"ShortcutRecordError");panel.Children.Add(error);
            panel.Children.Add(new TextBlock{Text=UiText.T("Esc — cancel change"),Foreground=muted,TextAlignment=TextAlignment.Center,Margin=new Thickness(0,4,0,10)});
            var actions=new DockPanel();
            var disable=new Button{Content=UiText.T("Disable")};var cancel=new Button{Content=UiText.T("Cancel")};
            AutomationProperties.SetAutomationId(disable,"ShortcutRecordDisable");AutomationProperties.SetAutomationId(cancel,"ShortcutRecordCancel");
            DockPanel.SetDock(disable,Dock.Left);actions.Children.Add(disable);DockPanel.SetDock(cancel,Dock.Right);actions.Children.Add(cancel);panel.Children.Add(actions);
            disable.Click+=(_,_)=>{if(main.ChangeShortcut(action,null))prompt.Close();else error.Text=UiText.T("Shortcut unavailable or already in use. Previous shortcut retained.");};
            cancel.Click+=(_,_)=>prompt.Close();
            prompt.PreviewKeyDown+=(_,e)=>{
                var choice=HotkeyChoice.FromEvent(e);if(choice==null)return;
                e.Handled=true;
                if(choice.Modifiers==0&&choice.Key==0x1b){prompt.Close();return;}
                if(main.ChangeShortcut(action,choice))prompt.Close();
                else error.Text=UiText.T("Shortcut unavailable or already in use. Previous shortcut retained.");
            };
            prompt.Content=new Border{Child=panel,BorderBrush=new SolidColorBrush(Color.FromRgb(60,60,60)),BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(14)};
            main.BeginShortcutCapture();try{prompt.ShowDialog();}finally{main.EndShortcutCapture();Refresh();}
        }
        void Group(string title,params DesktopShortcutAction[] actions){
            Note(UiText.T(title));
            var group=new StackPanel();
            foreach(var action in actions){
                if(group.Children.Count>0)group.Children.Add(new Border{Height=1,Background=new SolidColorBrush(Color.FromRgb(54,54,54)),Margin=new Thickness(8,0,8,0)});
                var item=new StackPanel{Margin=new Thickness(12,5,12,5)};
                var line=new DockPanel{LastChildFill=true};
                var button=new Button{MinWidth=115,Margin=new Thickness(4),Padding=new Thickness(8,5,8,5)};
                AutomationProperties.SetAutomationId(button,"ShortcutRecord."+action);
                button.Click+=(_,_)=>Record(action);DockPanel.SetDock(button,Dock.Right);line.Children.Add(button);
                line.Children.Add(new TextBlock{Text=Title(action),FontSize=16,VerticalAlignment=VerticalAlignment.Center,TextWrapping=TextWrapping.Wrap});
                item.Children.Add(line);var warning=new TextBlock{Foreground=Brushes.Orange,TextWrapping=TextWrapping.Wrap,FontSize=14};item.Children.Add(warning);
                rowsByAction.Add(action,(button,warning));group.Children.Add(item);
            }
            rows.Children.Add(new Border{Child=group,Background=new SolidColorBrush(Color.FromRgb(38,38,38)),CornerRadius=new CornerRadius(12),Margin=new Thickness(4,0,4,12)});
        }
        Group("From other applications",DesktopShortcutAction.SelectedText,DesktopShortcutAction.ScreenRegion);
        var help=new Expander{Header=UiText.T("How to use keyboard shortcuts"),Margin=new Thickness(8,4,8,10),Content=new TextBlock{
            Text=UiText.T("Keep Kat running. The selected-text shortcut translates only a supported explicit selection; otherwise it opens Quick input. Copy the text yourself, paste it into Quick input and press Translate. The screen-region shortcut asks you to select the region; no background capture."),TextWrapping=TextWrapping.Wrap,Foreground=muted,Margin=new Thickness(4,8,4,4)}};
        rows.Children.Add(help);
        Group("Inside the app",DesktopShortcutAction.Submit,DesktopShortcutAction.ImageOpen,DesktopShortcutAction.ImagePaste,DesktopShortcutAction.Cancel);
        Note(UiText.T("Standard Windows editing shortcuts remain available; Shift+Enter adds a new line."));
        Note(UiText.T("Quick commands"));
        Note(UiText.T("Use Kat's menu or notification area to open Quick input and translate a selected region. Explicit local launch actions can open text, swap languages, and speak the latest completed translation."));
        ActionRow(UiText.T("Reset keyboard shortcuts"),"ShortcutResetAll",()=>{if(!main.ResetShortcuts())Note(UiText.T("Shortcut unavailable or already in use. Previous shortcut retained."));Refresh();});
        Refresh();
    }
    private void Recording()
    {
        Start(UiText.T("Voice recording"));
        var modeLabel=new TextBlock{Foreground=muted,Margin=new Thickness(9)};AutomationProperties.SetAutomationId(modeLabel,"RecordingModeStatus");rows.Children.Add(modeLabel);
        var modes=new WrapPanel();var modeButtons=new Dictionary<bool,Button>();
        void RefreshMode(){
            modeLabel.Text=UiText.T(main.RuntimeSettings.HoldToRecord?"Hold to record":"Click to start / stop");
            foreach(var pair in modeButtons){bool chosen=pair.Key==main.RuntimeSettings.HoldToRecord;pair.Value.Background=chosen?(Brush)FindResource("Accent"):new SolidColorBrush(Color.FromRgb(32,32,32));pair.Value.Foreground=chosen?Brushes.Black:Brushes.White;}
        }
        foreach(bool hold in new[]{false,true}){
            var b=new Button{Content=UiText.T(hold?"Hold to record":"Click to start / stop"),Style=(Style)FindResource("PillButton"),MinWidth=170};
            AutomationProperties.SetAutomationId(b,hold?"RecordingMode.Hold":"RecordingMode.Toggle");modeButtons[hold]=b;
            b.Click+=(_,_)=>{if(main.ChangeRuntime(main.RuntimeSettings with{HoldToRecord=hold}))RefreshMode();else modeLabel.Text=UiText.T("Could not save setting.");};modes.Children.Add(b);
        }
        rows.Children.Add(modes);RefreshMode();
        Note("Hold the microphone button or Space; release to stop. Escape discards.");
        Note("Recording stops at the limit or after the selected silence. Changes apply to the next recording.");
        var silenceLabel=new TextBlock{Foreground=muted,Margin=new Thickness(9)};AutomationProperties.SetAutomationId(silenceLabel,"RecordingSilenceStatus");rows.Children.Add(silenceLabel);
        var silence=new Slider{Minimum=1,Maximum=30,TickFrequency=1,IsSnapToTickEnabled=true,Value=main.RuntimeSettings.RecordingSilenceSeconds,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(silence,"RecordingSilenceSeconds");rows.Children.Add(silence);
        void RefreshSilence()=>silenceLabel.Text=string.Format(UiText.T("Stop after silence: {0} s"),main.RuntimeSettings.RecordingSilenceSeconds);
        silence.ValueChanged+=(_,_)=>{if(main.ChangeRuntime(main.RuntimeSettings with{RecordingSilenceSeconds=(int)silence.Value}))RefreshSilence();};RefreshSilence();
        var label=new TextBlock{Foreground=muted,Margin=new Thickness(9)};AutomationProperties.SetAutomationId(label,"RecordingLimitStatus");rows.Children.Add(label);
        var minutes=new Slider{Minimum=1,Maximum=30,TickFrequency=1,IsSnapToTickEnabled=true,Value=Math.Clamp(main.RuntimeSettings.RecordingLimitSeconds/60,1,30),Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(minutes,"RecordingLimitMinutes");rows.Children.Add(minutes);
        void Refresh()=>label.Text=main.RuntimeSettings.RecordingLimitSeconds<60?string.Format(UiText.T("Recording limit: {0} s"),main.RuntimeSettings.RecordingLimitSeconds):string.Format(UiText.T("Recording limit: {0} min"),main.RuntimeSettings.RecordingLimitSeconds/60);
        minutes.ValueChanged+=(_,_)=>{if(main.ChangeRuntime(main.RuntimeSettings with{RecordingLimitSeconds=(int)minutes.Value*60}))Refresh();};Refresh();
        var repair=new CheckBox{Content=UiText.T("Whisper date and time repair"),IsChecked=main.RuntimeSettings.WhisperDateRepair,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(repair,"RecordingWhisperRepair");rows.Children.Add(repair);
        repair.Click+=(_,_)=>{if(!main.ChangeRuntime(main.RuntimeSettings with{WhisperDateRepair=repair.IsChecked==true}))repair.IsChecked=main.RuntimeSettings.WhisperDateRepair;};
        Note(UiText.T("Only ambiguous Russian times and dates in short clips are retried. The original is retained unless a second acoustic pass agrees on every word."));
    }
    private void Memory()
    {
        Start(UiText.T("Memory"));
        var preload=new CheckBox{Content=UiText.T("Load model at startup"),IsChecked=main.RuntimeSettings.AutomaticModelLoad,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(preload,"MemoryPreload");
        string preloadHelp=UiText.T("VoxNexus prepares in the background. Other installed models load automatically when needed.");
        preload.ToolTip=preloadHelp;AutomationProperties.SetHelpText(preload,preloadHelp);
        bool restoringPreload=false;
        void SavePreload(object sender,RoutedEventArgs e){if(restoringPreload)return;if(!main.ChangeRuntime(main.RuntimeSettings with{AutomaticModelLoad=preload.IsChecked==true})){restoringPreload=true;try{preload.IsChecked=main.RuntimeSettings.AutomaticModelLoad;}finally{restoringPreload=false;}}}
        preload.Checked+=SavePreload;preload.Unchecked+=SavePreload;rows.Children.Add(preload);
        var status=new TextBlock{Foreground=muted,Margin=new Thickness(9),TextWrapping=TextWrapping.Wrap};AutomationProperties.SetAutomationId(status,"MemoryPolicyStatus");rows.Children.Add(status);
        var minutes=new Slider{Minimum=1,Maximum=60,TickFrequency=1,IsSnapToTickEnabled=true,Value=Math.Clamp(main.RuntimeSettings.IdleUnloadMinutes,1,60),Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(minutes,"IdleUnloadMinutes");rows.Children.Add(minutes);
        void Refresh()=>status.Text=main.RuntimeSettings.IdleUnloadMinutes==0?UiText.T("Keep models loaded"):string.Format(UiText.T("Release models after {0} min of inactivity"),main.RuntimeSettings.IdleUnloadMinutes);
        minutes.ValueChanged+=(_,_)=>{if(main.ChangeRuntime(main.RuntimeSettings with{IdleUnloadMinutes=(int)minutes.Value}))Refresh();};Refresh();
        var saving=new CheckBox{Content=UiText.T("Memory saving"),IsChecked=main.RuntimeSettings.MemorySaving,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(saving,"MemorySaving");rows.Children.Add(saving);minutes.IsEnabled=!main.RuntimeSettings.MemorySaving;
        saving.Click+=async(_,_)=>{if(!await main.SetMemoryPolicy(saving.IsChecked==true))saving.IsChecked=main.RuntimeSettings.MemorySaving;minutes.IsEnabled=!main.RuntimeSettings.MemorySaving;};
        Note(UiText.T("Keep models ready for faster repeat translations, or release them after inactivity. No model files or history are deleted. Models reload when you translate again."));
        var release=new Button{Content=UiText.T("Release loaded models now")};AutomationProperties.SetAutomationId(release,"ReleaseModelsNow");
        var result=new TextBlock{Foreground=muted,Margin=new Thickness(9),TextWrapping=TextWrapping.Wrap};AutomationProperties.SetAutomationId(result,"MemoryReleaseStatus");
        release.Click+=async(_,_)=>{release.IsEnabled=false;back.IsEnabled=false;try{result.Text=await main.ReleaseModelsAsync(true)?UiText.T("Models released. Files and history retained."):UiText.T("Models are busy or could not be released.");}finally{release.IsEnabled=true;back.IsEnabled=true;}};
        rows.Children.Add(release);rows.Children.Add(result);
    }
    private void HistorySettings()
    {
        Start(UiText.T("Translation history"));
        var opt=historyStore.Options;
        CheckBox Add(string text,string id,bool val){var c=new CheckBox{Content=UiText.T(text),IsChecked=val,Margin=new Thickness(10)};AutomationProperties.SetAutomationId(c,id);rows.Children.Add(c);return c;}
        var text=Add(UiText.T("Retain completed text translations"),"HistoryTextOptIn",opt.Text);
        var voice=Add(UiText.T("Retain completed voice transcripts and translations"),"HistoryVoiceOptIn",opt.Voice);
        var image=Add(UiText.T("Retain completed image text and translations"),"HistoryImageOptIn",opt.Image);
        var retainAudio=Add(UiText.T("Also retain original voice input (normalized WAV)"),"HistoryAudioPayloadOptIn",opt.RetainAudio);
        var retainImage=Add(UiText.T("Also retain original image (PNG)"),"HistoryImagePayloadOptIn",opt.RetainImage);
        var retainTranslated=Add("Also retain translated image (PNG)","HistoryTranslatedImageOptIn",opt.RetainTranslatedImage);
        var retainSpeech=Add("Also retain spoken translations (WAV)","HistorySpeechPayloadOptIn",opt.RetainTranslatedAudio);
        Note(UiText.T("Translated images are saved only after creating the overlay; no extra translation is started for history."));
        Note(UiText.T("Spoken translations are saved only after completed local playback in Text or Voice, when history and this option were enabled at translation completion. Up to two minutes of audio; no extra synthesis is started for history."));
        Note(UiText.T("Media retention is optional and off by default. Only completed translations are saved on this device. Stored media is limited to 256 MiB in total."));
        Note(UiText.T("0 means no time or entry limit; local storage safety limits still apply."));
        ComboBox Limit(string label,string id,int value,int[] options)
        {
            Note(UiText.T(label));var box=new ComboBox{ItemsSource=options.Append(value).Distinct().OrderBy(x=>x).ToArray(),SelectedItem=value,Margin=new Thickness(8)};
            AutomationProperties.SetAutomationId(box,id);rows.Children.Add(box);return box;
        }
        var count=Limit("Text maximum entries","HistoryTextCount",opt.Count,new[]{0,10,20,50,100});
        var days=Limit("Text retention days","HistoryTextDays",opt.Days,new[]{0,1,7,30,90,365});
        var vc=Limit("Voice maximum entries","HistoryVoiceCount",opt.Limit("Voice"),new[]{0,10,20,50,100});
        var vd=Limit("Voice retention days","HistoryVoiceDays",opt.Retention("Voice"),new[]{0,1,7,30,90,365});
        var ic=Limit("Image maximum entries","HistoryImageCount",opt.Limit("Image"),new[]{0,10,20,50,100});
        var id=Limit("Image retention days","HistoryImageDays",opt.Retention("Image"),new[]{0,1,7,30,90,365});
        // As on Mac, recording choices take effect immediately and count/age
        // changes persist when leaving. Merely viewing or leaving the page
        // never opens/prunes history. Explicitly confirm a destructive reduction.
        bool updating=false;
        HistoryOptions Flags(HistoryOptions basis)=>basis with{Text=text.IsChecked==true,Voice=voice.IsChecked==true,Image=image.IsChecked==true,
            RetainAudio=retainAudio.IsChecked==true,RetainImage=retainImage.IsChecked==true,RetainTranslatedImage=retainTranslated.IsChecked==true,RetainTranslatedAudio=retainSpeech.IsChecked==true};
        void PersistFlags(object sender,RoutedEventArgs e){
            if(updating)return;
            var prior=historyStore.Options;var next=Flags(prior);if(next==prior)return;
            try{historyStore.SaveOptions(next);}
            catch(IOException){RestoreFlags(prior);Note("Could not save setting.");}
            catch(UnauthorizedAccessException){RestoreFlags(prior);Note("Could not save setting.");}
        }
        void RestoreFlags(HistoryOptions previous){
            updating=true;try{text.IsChecked=previous.Text;voice.IsChecked=previous.Voice;image.IsChecked=previous.Image;retainAudio.IsChecked=previous.RetainAudio;
                retainImage.IsChecked=previous.RetainImage;retainTranslated.IsChecked=previous.RetainTranslatedImage;retainSpeech.IsChecked=previous.RetainTranslatedAudio;}
            finally{updating=false;}
        }
        foreach(var c in new[]{text,voice,image,retainAudio,retainImage,retainTranslated,retainSpeech}){c.Checked+=PersistFlags;c.Unchecked+=PersistFlags;}
        ActionRow(UiText.T("Clear history…"),"HistoryClear",()=>{
            if(KatDialog.Show(this,UiText.T("Delete all locally saved translations and their retained media?"),UiText.T("Clear history"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
            try{historyAudio.Stop();historyStore.Clear();}
            catch(Exception e) when(e is IOException or UnauthorizedAccessException){Note(UiText.T("Could not clear history."));}
        });
        beforeLeave=()=>{
            var prior=historyStore.Options;
            int tc=(int)count.SelectedItem,td=(int)days.SelectedItem,vcc=(int)vc.SelectedItem,vdd=(int)vd.SelectedItem,icc=(int)ic.SelectedItem,idd=(int)id.SelectedItem;
            if(tc==prior.Count&&td==prior.Days&&vcc==prior.Limit("Voice")&&vdd==prior.Retention("Voice")&&icc==prior.Limit("Image")&&idd==prior.Retention("Image"))return true;
            bool Reduces(int current,int previous)=>current!=0&&(previous==0||current<previous);
            bool reducing=Reduces(tc,prior.Count)||Reduces(td,prior.Days)||Reduces(vcc,prior.Limit("Voice"))||Reduces(vdd,prior.Retention("Voice"))||Reduces(icc,prior.Limit("Image"))||Reduces(idd,prior.Retention("Image"));
            if(reducing&&KatDialog.Show(this,UiText.T("Apply history retention settings? Entries older than the selected limits, and their saved media, are removed. Turning recording off does not delete existing entries."),UiText.T("Translation history"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes){
                count.SelectedItem=prior.Count;days.SelectedItem=prior.Days;vc.SelectedItem=prior.Limit("Voice");vd.SelectedItem=prior.Retention("Voice");ic.SelectedItem=prior.Limit("Image");id.SelectedItem=prior.Retention("Image");
                return true;
            }
            try{
                historyStore.SaveOptions(prior with{Count=tc,Days=td,VoiceCount=vcc,VoiceDays=vdd,ImageCount=icc,ImageDays=idd});
                // Only an explicitly approved reduction applies pruning now.
                if(reducing)historyStore.Entries();
                return true;
            }catch(Exception){Note("Could not save or read local history settings.");return false;}
        };
    }
    private async void History(string initial="",int offset=0)
    {
        Start(UiText.T("Translation history"));
        IReadOnlyList<HistoryEntry> entries;
        int request=pageGeneration;
        var loading=new ProgressBar{IsIndeterminate=true,Height=3};
        rows.Children.Add(loading);
        try{entries=await Task.Run(historyStore.Entries);}
        catch(Exception){
            if(request==pageGeneration){
                rows.Children.Remove(loading);
                Note(UiText.T("Local history could not be read. Existing data was not changed."));
            }
            return;
        }
        if(request!=pageGeneration)return;
        rows.Children.Remove(loading);
        if(entries.Count==0){
            var empty=new StackPanel{HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(10,150,10,20)};
            var icon=KatIcon.Create("Clock",48);icon.Foreground=muted;icon.HorizontalAlignment=HorizontalAlignment.Center;empty.Children.Add(icon);
            var title=new TextBlock{Text=UiText.T("History is empty"),FontSize=22,FontWeight=FontWeights.SemiBold,HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(4,14,4,8)};
            AutomationProperties.SetAutomationId(title,"HistoryEmpty");empty.Children.Add(title);
            empty.Children.Add(new TextBlock{Text=UiText.T("Enable local text, audio and image retention in Settings."),Foreground=muted,TextWrapping=TextWrapping.Wrap,TextAlignment=TextAlignment.Center});
            rows.Children.Add(empty);return;
        }
        historyTools.Visibility=Visibility.Visible;
        Button Tool(string id,string label,string icon){
            var b=new Button{Content=KatIcon.Create(icon,16),Style=(Style)FindResource("IconAction"),Width=32,Height=32,MinHeight=32,Padding=new Thickness(4),ToolTip=label};
            AutomationProperties.SetAutomationId(b,id);AutomationProperties.SetName(b,label);
            DockPanel.SetDock(b,Dock.Right);historyTools.Children.Add(b);return b;
        }
        var next=Tool("HistoryNext",UiText.T("Next page"),"Next");
        var count=new TextBlock{VerticalAlignment=VerticalAlignment.Center,Foreground=muted,FontSize=13,Margin=new Thickness(4,0,4,0)};
        DockPanel.SetDock(count,Dock.Right);historyTools.Children.Add(count);
        var previous=Tool("HistoryPrevious",UiText.T("Previous page"),"Back");
        var clear=Tool("HistoryClearSearch",UiText.T("Clear search"),"Close");
        var field=new Grid();
        string label=UiText.T("Search history");
        var search=new TextBox{Text=initial,Padding=new Thickness(8,3,8,3),VerticalContentAlignment=VerticalAlignment.Center,ToolTip=label};
        search.TabIndex=0;clear.TabIndex=1;previous.TabIndex=2;next.TabIndex=3;
        AutomationProperties.SetName(search,label);AutomationProperties.SetAutomationId(search,"HistorySearch");
        var hint=new TextBlock{Text=label,Margin=new Thickness(10,0,4,0),VerticalAlignment=VerticalAlignment.Center,Foreground=muted,IsHitTestVisible=false,TextTrimming=TextTrimming.CharacterEllipsis};
        field.Children.Add(search);field.Children.Add(hint);historyTools.Children.Add(field);

        const int size=10;
        IReadOnlyList<HistoryEntry> filtered=entries;
        void Render(){
            pageGeneration++;
            historyAudio.Stop();historyAudioControls.Clear();
            rows.Children.Clear();rows.IsEnabled=true;scroll.ScrollToTop();
            offset=Math.Clamp(offset,0,Math.Max(0,filtered.Count-1)/size*size);
            previous.IsEnabled=offset>0;next.IsEnabled=offset+size<filtered.Count;
            count.Text=filtered.Count==0?"0":$"{offset+1}–{Math.Min(offset+size,filtered.Count)} / {filtered.Count}";
            if(filtered.Count==0){
                var empty=new TextBlock{Text=UiText.T("No matching translations"),Foreground=muted,Margin=new Thickness(8)};
                AutomationProperties.SetAutomationId(empty,"HistoryNoMatches");rows.Children.Add(empty);
            }
            AddHistoryCards(filtered.Skip(offset).Take(size),()=>History(search.Text,offset));
        }
        async Task Filter(){
            historySearch?.Cancel();
            string query=search.Text.Trim();
            clear.IsEnabled=search.Text.Length!=0;
            hint.Visibility=clear.IsEnabled?Visibility.Collapsed:Visibility.Visible;
            if(query.Length==0){filtered=entries;Render();return;}
            using var pending=new CancellationTokenSource();
            historySearch=pending;
            // Invalidate pending shares and thumbnail completions immediately,
            // before the delay for subsequent keystrokes.
            pageGeneration++;
            historyAudio.Stop();historyAudioControls.Clear();
            rows.Children.Clear();count.Text="";
            rows.IsEnabled=previous.IsEnabled=next.IsEnabled=false;
            try{
                await Task.Delay(130,pending.Token);
                var matches=await Task.Run(()=>entries.Where(entry=>{
                    pending.Token.ThrowIfCancellationRequested();
                    return entry.Original.Contains(query,StringComparison.OrdinalIgnoreCase)
                        ||entry.Translation.Contains(query,StringComparison.OrdinalIgnoreCase);
                }).ToArray(),pending.Token);
                if(pending.IsCancellationRequested)return;
                filtered=matches;Render();
            }
            catch(OperationCanceledException) when(pending.IsCancellationRequested){}
            finally{if(ReferenceEquals(historySearch,pending))historySearch=null;}
        }
        next.Click+=(_,_)=>{offset+=size;Render();};
        previous.Click+=(_,_)=>{offset-=size;Render();};
        clear.Click+=(_,_)=>{search.Clear();search.Focus();};
        search.TextChanged+=async(_,_)=>{offset=0;await Filter();};
        await Filter();
    }

    private void AddHistoryCards(IEnumerable<HistoryEntry> entries,Action reload)
    {
        foreach(var entry in entries)
        {
            string Name(string code){
                var lang=VoxPackage.Languages.Concat(IndexLanguages.All).FirstOrDefault(l=>l.Code==code);
                return lang==null?code:LanguageSelect.Display(lang,UiText.Current);
            }
            string titleText=(entry.Mode=="Image"?UiText.T("Image")+" · ":"")+Name(entry.Source)+" → "+Name(entry.Target);
            // Mac desktop cards have visible text from the outset; only long
            // values get a disclosure button. A real semantic group is
            // exposed to accessibility, no hidden placeholder Expander.
            var card=new GroupBox{BorderThickness=new Thickness(0),Padding=new Thickness(0),Margin=new Thickness(4,0,4,14),Foreground=Brushes.White};
            var border=new FrameworkElementFactory(typeof(Border));border.SetValue(Border.BackgroundProperty,new SolidColorBrush(Color.FromRgb(38,38,38)));
            border.SetValue(Border.CornerRadiusProperty,new CornerRadius(12));border.SetValue(Border.PaddingProperty,new Thickness(14));
            var presenter=new FrameworkElementFactory(typeof(ContentPresenter));presenter.SetValue(ContentPresenter.ContentSourceProperty,"Content");border.AppendChild(presenter);
            card.Template=new ControlTemplate(typeof(GroupBox)){VisualTree=border};
            AutomationProperties.SetAutomationId(card,"HistoryEntry."+entry.Id);AutomationProperties.SetName(card,titleText);
            var content=new StackPanel();
            var header=new DockPanel{Margin=new Thickness(0,0,0,9)};
            var culture=System.Globalization.CultureInfo.GetCultureInfo(UiText.Current);
            string dateText=entry.Date.LocalDateTime.ToString(culture.DateTimeFormat.MonthDayPattern+" · "+culture.DateTimeFormat.ShortTimePattern,culture);
            var date=new TextBlock{Text=dateText,FontSize=13,Foreground=muted,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(12,0,0,0)};
            DockPanel.SetDock(date,Dock.Right);header.Children.Add(date);
            header.Children.Add(new TextBlock{Text=titleText,FontWeight=FontWeights.SemiBold,FontSize=17,TextWrapping=TextWrapping.Wrap});content.Children.Add(header);
            var imageActions=new WrapPanel{Margin=new Thickness(0,0,0,8)};
            if(entry.Payload?.Kind=="png"||entry.TranslatedPayload!=null)content.Children.Add(imageActions);
            TextBox Field(string text,string id,Brush foreground){
                var box=new TextBox{Text=HistoryPreview.Text(text),IsReadOnly=true,TextWrapping=TextWrapping.Wrap,FontSize=16,Foreground=foreground,Background=Brushes.Transparent,
                    BorderThickness=new Thickness(0),Padding=new Thickness(0,3,0,3),Margin=new Thickness(0,0,0,7),MaxHeight=400,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
                AutomationProperties.SetAutomationId(box,id+"."+entry.Id);return box;
            }
            var original=Field(entry.Original,"HistoryOriginal",muted);var translation=Field(entry.Translation,"HistoryTranslation",Brushes.White);
            string originalPreview=original.Text,translationPreview=translation.Text;
            if(originalPreview!=entry.Original||translationPreview!=entry.Translation){
                bool expanded=false;var disclosure=new Button{Style=(Style)FindResource("IconAction"),HorizontalAlignment=HorizontalAlignment.Left};
                AutomationProperties.SetAutomationId(disclosure,"HistoryExpand."+entry.Id);
                void Refresh(){
                    string label=UiText.T(expanded?"Collapse":"Show full text");
                    var line=new StackPanel{Orientation=Orientation.Horizontal};line.Children.Add(KatIcon.Create(expanded?"ChevronUp":"Chevron",16));line.Children.Add(new TextBlock{Text=label,Margin=new Thickness(5,0,0,0)});
                    disclosure.Content=line;AutomationProperties.SetName(disclosure,label);
                    original.Text=expanded?entry.Original:originalPreview;translation.Text=expanded?entry.Translation:translationPreview;
                }
                disclosure.Click+=(_,_)=>{expanded=!expanded;Refresh();};Refresh();content.Children.Add(disclosure);
            }
            content.Children.Add(original);content.Children.Add(translation);
            var actionDock=new DockPanel{Margin=new Thickness(0,8,0,0)};
            var actions=new WrapPanel{VerticalAlignment=VerticalAlignment.Center};
            var delete=new Button{Content=KatIcon.Create("Trash",21),Style=(Style)FindResource("IconAction"),Foreground=new SolidColorBrush(Color.FromRgb(231,100,100)),
                VerticalAlignment=VerticalAlignment.Bottom,HorizontalAlignment=HorizontalAlignment.Right};
            AutomationProperties.SetAutomationId(delete,"HistoryDelete."+entry.Id);AutomationProperties.SetName(delete,UiText.T("Delete…"));delete.ToolTip=UiText.T("Delete…");
            DockPanel.SetDock(delete,Dock.Right);actionDock.Children.Add(delete);actionDock.Children.Add(actions);
            Button Button(string name,string id,Action action,string? glyph=null,bool compact=false,Panel? host=null){
                string label=UiText.T(name);var b=new Button{Content=label,Style=(Style)FindResource("IconAction"),MinHeight=36,Padding=new Thickness(6),Margin=new Thickness(2)};
                if(glyph!=null){
                    if(compact)b.Content=KatIcon.Create(glyph,20);
                    else{var line=new StackPanel{Orientation=Orientation.Horizontal};line.Children.Add(KatIcon.Create(glyph,20));line.Children.Add(new TextBlock{Text=label,Margin=new Thickness(5,0,0,0),TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center});b.Content=line;}
                }
                b.ToolTip=label;AutomationProperties.SetName(b,label);AutomationProperties.SetAutomationId(b,id+"."+entry.Id);b.Click+=(_,_)=>action();(host??actions).Children.Add(b);return b;
            }
            void Copy(string value){try{Clipboard.SetText(value);}catch(System.Runtime.InteropServices.COMException){Note(UiText.T("Clipboard busy. Try again."));}}
            void RetainedAudio(bool speech){
                var play=new Button{Style=(Style)FindResource("IconAction"),MinHeight=36};AutomationProperties.SetAutomationId(play,(speech?"HistoryPlaySpeech.":"HistoryPlayAudio.")+entry.Id);
                var state=new TextBlock{Foreground=muted,Margin=new Thickness(0,5,0,2),TextWrapping=TextWrapping.Wrap,Visibility=Visibility.Collapsed};
                void State(string value){state.Text=value;state.Visibility=value.Length==0?Visibility.Collapsed:Visibility.Visible;}
                string suffix=(speech?"Speech.":"Audio.")+entry.Id;
                AutomationProperties.SetAutomationId(state,(speech?"HistorySpeechState.":"HistoryAudioState.")+entry.Id);content.Children.Add(state);
                var pause=new Button{Style=(Style)FindResource("IconAction"),MinHeight=36,Width=36,Visibility=Visibility.Collapsed};AutomationProperties.SetAutomationId(pause,"HistoryPause"+suffix);
                var rates=new ComboBox{Margin=new Thickness(4),MinWidth=72,Visibility=Visibility.Collapsed};AutomationProperties.SetAutomationId(rates,"HistoryRate"+suffix);
                AutomationProperties.SetName(rates,UiText.T("Playback speed"));
                AutomationProperties.SetHelpText(rates,UiText.T("Playback speed"));
                int[] options=[0];uint currentMask=0;bool updatingRates=false;
                void Refresh(){
                    bool active=historyAudio.PlayingId==entry.Id&&historyAudio.PlayingSpeech==speech;
                    var control=active?historyAudio.Controls:default;
                    string playLabel=UiText.T(speech?active?"Stop retained translation audio":"Play translated audio":active?"Stop retained recording":"Play original recording");
                    var line=new StackPanel{Orientation=Orientation.Horizontal};
                    line.Children.Add(KatIcon.Create(active?"Stop":"Play",20));
                    line.Children.Add(new TextBlock{Text=playLabel,Margin=new Thickness(5,0,0,0),VerticalAlignment=VerticalAlignment.Center});
                    play.Content=line;play.ToolTip=playLabel;AutomationProperties.SetName(play,playLabel);
                    play.IsEnabled=historyAudio.PlayingId==null||(active&&!historyAudio.Stopping);
                    string playing=UiText.T(speech?"Playing retained translation audio…":"Playing retained recording…");
                    string stopping=UiText.T(speech?"Stopping retained translation audio…":"Stopping retained recording…");
                    string preparing=UiText.T("Preparing retained audio…"),paused=UiText.T("Retained audio paused.");
                    if(active)State(historyAudio.Stopping?stopping:historyAudio.Controlled&&!control.Ready?preparing:control.Paused?paused:playing);
                    else if(state.Text==playing||state.Text==stopping||state.Text==preparing||state.Text==paused)State("");
                    if(!historyAudio.Controlled)return;
                    string pauseLabel=UiText.T(control.Paused?"Resume playback":"Pause playback");
                    KatIcon.Set(pause,control.Paused?"Play":"Pause",20);AutomationProperties.SetName(pause,pauseLabel);pause.ToolTip=pauseLabel;
                    pause.Visibility=rates.Visibility=active?Visibility.Visible:Visibility.Collapsed;
                    pause.IsEnabled=active&&!historyAudio.Stopping&&control.CanPause&&!control.Pending;
                    uint mask=(control.Capabilities&15u)|(1u<<control.Rate);
                    updatingRates=true;
                    try{
                        if(currentMask!=mask){currentMask=mask;options=Enumerable.Range(0,4).Where(i=>(mask&(1u<<i))!=0).ToArray();
                            rates.ItemsSource=options.Select(i=>HistoryPlaybackControl.RateLabels[i]).ToArray();}
                        rates.SelectedIndex=Array.IndexOf(options,control.Rate);
                        rates.IsEnabled=active&&!historyAudio.Stopping&&control.CanRate&&!control.Pending&&(control.Capabilities&15u&~(1u<<control.Rate))!=0;
                    }finally{updatingRates=false;}
                }
                historyAudioControls.Add(Refresh);Refresh();
                play.Click+=async(_,_)=>{
                    State("");
                    try{await historyAudio.ToggleAsync(entry.Id,main.VoiceOutput.Unload,speech);}
                    catch(RetainedPlaybackUnavailableException){State(UiText.T("Audio output unavailable. Check your Windows playback device."));}
                    catch(Exception){State(UiText.T(speech?"Could not play retained translation audio. The local file may be missing or invalid.":"Could not play retained recording. The local file may be missing or invalid."));}
                };
                actions.Children.Add(play);
                if(historyAudio.Controlled){
                    pause.Click+=(_,_)=>{if(pause.IsEnabled)historyAudio.PauseResume();};
                    rates.SelectionChanged+=(_,_)=>{if(!updatingRates&&rates.IsEnabled&&rates.SelectedIndex>=0)historyAudio.ChangeRate(options[rates.SelectedIndex]);};
                    actions.Children.Add(pause);actions.Children.Add(rates);
                }
            }
            void ShareAudioButton(bool speech){
                if(!NativeShare.AudioAvailable)return;
                var share=new Button{Content=KatIcon.Create("Share",20),ToolTip=UiText.T(speech?"Share translated audio…":"Share retained recording…"),Style=(Style)FindResource("IconAction")};
                AutomationProperties.SetName(share,UiText.T(speech?"Share translated audio…":"Share retained recording…"));
                AutomationProperties.SetAutomationId(share,(speech?"HistoryShareSpeech.":"HistoryShareAudio.")+entry.Id);
                share.Click+=async(_,_)=>{
                    if(audioSharePreparing)return;
                    audioSharePreparing=true;share.IsEnabled=false;int page=pageGeneration;
                    bool Current()=>page==pageGeneration&&IsVisible;
                    try{
                        byte[] bytes=await Task.Run(()=>speech?historyStore.ReadSpeechPayload(entry.Id):historyStore.ReadPayload(entry.Id));
                        if(!Current())return;
                        if(!await NativeShare.ShowAudio(this,bytes,speech,Current)&&Current())
                            Note(UiText.T("Windows audio sharing is unavailable. Use Save instead.")+(NativeShare.AudioErrorCode.Length!=0?" ("+NativeShare.AudioErrorCode+")":""));
                    }catch(Exception){if(Current())Note(UiText.T("Could not read retained audio."));}
                    finally{audioSharePreparing=false;share.IsEnabled=true;}
                };
                actions.Children.Add(share);
            }
            Button("Copy translation","HistoryCopyTranslation",()=>Copy(entry.Translation),"Copy");
            Button("Copy original","HistoryCopyOriginal",()=>Copy(entry.Original),"Copy");
            if(NativeShare.Available)Button(UiText.T("Share translation"),"HistoryShare",()=>{if(!NativeShare.Show(this,entry.Translation))Note(UiText.T("Windows sharing is unavailable. Use Copy instead."));},"Share",true);
            Button(UiText.T("Save translation text…"),"HistoryExportText",()=>{
                var picker=new Microsoft.Win32.SaveFileDialog{FileName="kat-translation.txt",DefaultExt=".txt",Filter="Text (*.txt)|*.txt",OverwritePrompt=true};
                if(picker.ShowDialog(this)!=true)return;
                try{HistoryFileStore.Atomic(picker.FileName,System.Text.Encoding.UTF8.GetBytes(entry.Original+"\r\n\r\n"+entry.Translation));}catch(Exception){Note(UiText.T("Could not export history entry."));}
            },"Download",true);
            if(entry.Payload is { } media)
            {
                if(historyStore.Options.Diagnostics)content.Children.Add(new TextBlock{Text=(media.Kind=="wav"?UiText.T("Retained original voice input"):UiText.T("Retained original image"))+" · "+(media.Bytes/1024d).ToString("0.#")+" KiB",Foreground=muted,Margin=new Thickness(3)});
                if(media.Kind=="wav"){RetainedAudio(false);ShareAudioButton(false);}
                Button(UiText.T("Save retained media…"),"HistoryExportMedia",()=>{
                    var picker=new Microsoft.Win32.SaveFileDialog{FileName="kat-original."+media.Kind,DefaultExt="."+media.Kind,Filter=media.Kind=="wav"?"WAV (*.wav)|*.wav":"PNG (*.png)|*.png",OverwritePrompt=true};
                    if(picker.ShowDialog(this)!=true)return;
                    try{HistoryFileStore.Atomic(picker.FileName,historyStore.ReadPayload(entry.Id));}catch(Exception){Note(UiText.T("Could not export history entry."));}
                },"Download",true);
                if(media.Kind=="png"){
                    var imageButton=Button("Original image","HistoryViewImage",()=>OpenHistoryImage(entry.Id,false),"Image",false,imageActions);
                    AddHistoryThumbnail(imageButton,()=>historyStore.ReadPayload(entry.Id));
                }
            }
            if(entry.SpeechPayload is { } speech)
            {
                if(historyStore.Options.Diagnostics)content.Children.Add(new TextBlock{Text=UiText.T("Retained translated speech")+" · "+(speech.Bytes/1024d).ToString("0.#")+" KiB",Foreground=muted,Margin=new Thickness(3)});
                RetainedAudio(true);ShareAudioButton(true);
                Button("Save translated audio…","HistoryExportSpeech",()=>{
                    var picker=new Microsoft.Win32.SaveFileDialog{FileName="kat-spoken-translation.wav",DefaultExt=".wav",Filter="WAV (*.wav)|*.wav",OverwritePrompt=true};
                    if(picker.ShowDialog(this)!=true)return;
                    try{HistoryFileStore.Atomic(picker.FileName,historyStore.ReadSpeechPayload(entry.Id));}catch(Exception){Note(UiText.T("Could not export history entry."));}
                },"Download",true);
            }
            if(entry.TranslatedPayload is { } translated)
            {
                if(historyStore.Options.Diagnostics)content.Children.Add(new TextBlock{Text=UiText.T("Retained translated image")+" · "+(translated.Bytes/1024d).ToString("0.#")+" KiB",Foreground=muted,Margin=new Thickness(3)});
                Button("Save translated image…","HistoryExportTranslatedImage",()=>{
                    var picker=new Microsoft.Win32.SaveFileDialog{FileName="kat-translation.png",DefaultExt=".png",Filter="PNG (*.png)|*.png",OverwritePrompt=true};
                    if(picker.ShowDialog(this)!=true)return;
                    try{HistoryFileStore.Atomic(picker.FileName,historyStore.ReadPayload(entry.Id,true));}catch(Exception){Note(UiText.T("Could not export history entry."));}
                },"Download",true);
                var imageButton=Button("Translated image","HistoryViewTranslatedImage",()=>OpenHistoryImage(entry.Id,true),"Image",false,imageActions);
                AddHistoryThumbnail(imageButton,()=>historyStore.ReadPayload(entry.Id,true));
                if(NativeShare.BitmapAvailable)Button("Share retained translated image…","HistoryShareTranslatedImage",()=>OpenHistoryImage(entry.Id,true,true),"Share",true);
            }
            delete.Click+=(_,_)=>{if(KatDialog.Show(this,UiText.T("Delete this saved translation and its retained media?"),UiText.T("Delete entry"),MessageBoxButton.YesNo)==MessageBoxResult.Yes){
                try{if(historyAudio.PlayingId==entry.Id)historyAudio.Stop();historyStore.Delete(entry.Id);reload();}
                catch(Exception e) when(e is IOException or UnauthorizedAccessException or InvalidDataException or System.Text.Json.JsonException){Note(UiText.T("Could not delete entry."));}
            }};
            content.Children.Add(actionDock);card.Content=content;rows.Children.Add(card);
        }
    }
    private async void OpenHistoryImage(Guid id,bool translated,bool share=false)
    {
        if(historyImagePending)return;
        int page=pageGeneration;
        historyImagePending=true;
        try{
            var image=await Task.Run(()=>HistoryMedia.DecodeImage(historyStore.ReadPayload(id,translated)));
            if(page!=pageGeneration||!IsVisible)return;
            if(share){
                if(!NativeShare.ShowBitmap(this,image))Note(UiText.T("Windows image sharing is unavailable. Use Save instead."));
            }else{
                new HistoryImageReader(this,UiText.T(translated?"Retained translated image":"Retained original image"),image).ShowDialog();
            }
        }catch(Exception){if(page==pageGeneration&&IsVisible)Note(UiText.T("Could not open retained image."));}
        finally{historyImagePending=false;}
    }
    private void AddHistoryThumbnail(Button button,Func<byte[]> read)
    {
        int page=pageGeneration;bool requested=false;
        async void VisibleRow(object? sender,EventArgs e)
        {
            if(requested||page!=pageGeneration||!IsVisible||!button.IsLoaded||button.ActualWidth<=0||button.ActualHeight<=0)return;
            DependencyObject? node=button;
            while(node!=null&&node is not ScrollContentPresenter)node=VisualTreeHelper.GetParent(node);
            if(node is not ScrollContentPresenter view)return;
            try{
                var visible=button.TransformToAncestor(view).TransformBounds(new Rect(0,0,button.ActualWidth,button.ActualHeight));
                if(!visible.IntersectsWith(new Rect(0,0,view.ActualWidth,view.ActualHeight)))return;
            }catch(InvalidOperationException){return;}
            requested=true;button.LayoutUpdated-=VisibleRow;
            await historyThumbnailBudget.WaitAsync();
            try{
                if(page!=pageGeneration||!IsVisible)return;
                var thumb=await Task.Run(()=>HistoryMedia.DecodeImage(read(),true));
                if(page!=pageGeneration||!IsVisible||!button.IsLoaded)return;
                var label=button.Content;var stack=new StackPanel{MaxWidth=240};
                stack.Children.Add(new Border{Background=Brushes.White,HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(0,0,0,4),
                    Child=new System.Windows.Controls.Image{Source=thumb,MaxWidth=240,MaxHeight=140,Stretch=Stretch.Uniform}});
                if(label is UIElement element){button.Content=null;stack.Children.Add(element);}
                button.Content=stack;
            }catch(Exception){/* Keep explicit viewer button; it reports verified file errors. */}
            finally{historyThumbnailBudget.Release();}
        }
        button.LayoutUpdated+=VisibleRow;button.Unloaded+=(_,_)=>button.LayoutUpdated-=VisibleRow;
    }
    private void Diagnostics()
    {
        Start(UiText.T("Diagnostics"));using var process=Process.GetCurrentProcess();
        ActionRow(UiText.T("Quick setup")+" ›","DiagnosticsSpeechCalibration",()=>Navigate(Diagnostics,Setup));
        Note("Windows · "+System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture+" · CPU");
        var residency=new TextBlock{Foreground=muted,Margin=new Thickness(9),Text=main.ModelsLoaded?UiText.T("At least one runtime model is loaded."):UiText.T("No runtime model is currently resident.")};
        AutomationProperties.SetAutomationId(residency,"ModelResidency");rows.Children.Add(residency);
        Note(UiText.T("Kat process resident working set: ")+(process.WorkingSet64/1048576)+UiText.T(" MiB · peak ")+(process.PeakWorkingSet64/1048576)+" MiB");
        Note(UiText.T("Kat process private committed bytes: ")+(process.PrivateMemorySize64/1048576)+" MiB");
        var memory=IndexCapability.Memory();
        Note(UiText.T("Available physical RAM: ")+(memory.Available/1048576)+UiText.T(" MiB · available commit: ")+(memory.AvailableCommit/1048576)+UiText.T(" MiB · total usable RAM ")+(memory.Total/1048576)+" MiB");
        foreach(var child in main.RecognitionWorkerMemory())Note(child.Name+" · "+UiText.T("Owned speech process resident/peak/private: ")+(child.Working/1048576)+"/"+(child.Peak/1048576)+"/"+(child.Private/1048576)+" MiB");
        foreach(var child in main.VoiceOutput.WorkerMemory())Note(UiText.T("Owned speech process resident/peak/private: ")+(child.Working/1048576)+"/"+(child.Peak/1048576)+"/"+(child.Private/1048576)+" MiB");
        Note(UiText.T("Managed allocation: ")+(GC.GetTotalMemory(false)/1048576)+" MiB");
        try{Note(UiText.T("Model volume free: ")+(new DriveInfo(Path.GetPathRoot(VoxPackage.StorageRoot)!).AvailableFreeSpace/1073741824)+" GiB");}catch(IOException){}
        Note(UiText.T("VoxNexus 0.1.3, Q4_0. Speech and OCR availability are based on native libraries and verified packages."));
        if(main.HasIndexRuntime)Note("Index9B · "+IndexTranslator.BackendName+" · "+UiText.IndexReason(IndexCapability.Status().reason)+" Fresh load headroom "+(IndexCapability.RequiredHeadroom/1073741824d).ToString("0.#")+" GiB.");
        Note(main.CurrentStatus);
        Note(UiText.T("Latest completed pipeline measurements · this session only"));
        var exported=new List<string>{"Kat Windows · "+System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture+" · CPU",
            "Working set / peak / private MiB: "+process.WorkingSet64/1048576+" / "+process.PeakWorkingSet64/1048576+" / "+process.PrivateMemorySize64/1048576,
            "Available physical / commit MiB: "+memory.Available/1048576+" / "+memory.AvailableCommit/1048576};
        string Seconds(double value)=>value.ToString("0.000",System.Globalization.CultureInfo.InvariantCulture)+" s";
        foreach(var snapshot in main.PipelineMeasurements)
        {
            var title=UiText.T(snapshot.Mode)+" · "+snapshot.Backend+(snapshot.Fallback?UiText.T(" · Auto fallback"):"");
            var summary=title+" · "+UiText.T("Total")+": "+Seconds(snapshot.TotalSeconds)+" · "+UiText.T("First visible output")+": "+Seconds(snapshot.FirstOutputSeconds)+" · "+UiText.T("Characters (source/result)")+": "+snapshot.SourceCharacters+"/"+snapshot.ResultCharacters+" · "+UiText.T("Source paragraphs")+": "+snapshot.Paragraphs;
            var text=new TextBlock{Text=summary,Foreground=Brushes.White,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};
            AutomationProperties.SetAutomationId(text,"Pipeline."+snapshot.Mode);rows.Children.Add(text);exported.Add(summary);
            foreach(var stage in snapshot.Stages)
            {
                string line=UiText.T(stage.Name)+": "+Seconds(stage.Seconds);Note(line);exported.Add(line);
            }
        }
        if(main.PipelineMeasurements.Count==0)Note(UiText.T("No completed translation measurements yet."));
        Note(UiText.T("Times are measured on this process/device; recording time is included when applicable. No source or translated text is included in diagnostic copy."));
        ActionRow(UiText.T("Copy diagnostics"),"DiagnosticsCopy",()=>{try{Clipboard.SetText(string.Join("\r\n",exported));Note(UiText.T("Diagnostics copied."));}catch(System.Runtime.InteropServices.COMException){Note(UiText.T("Clipboard busy. Try again."));}});
        ActionRow(UiText.T("Refresh"),"DiagnosticsRefresh",Diagnostics);
    }
    private void Experimental()
    {
        Start("Experimental");
        var partials=new CheckBox{Content=UiText.T("Show partial Index translation"),IsChecked=main.RuntimeSettings.IndexPartials,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(partials,"ExperimentalIndexPartials");
        partials.Click+=(_,_)=>{if(!main.ChangeRuntime(main.RuntimeSettings with{IndexPartials=partials.IsChecked==true}))partials.IsChecked=main.RuntimeSettings.IndexPartials;};
        rows.Children.Add(partials);
        Note(UiText.T("Only Index9B. When disabled, the completed result is shown after local translation."));
        Note(UiText.T("Automatic terminology glossary and translation during recording are not yet available on Windows."));
    }
    private void About()
    {
        Start(UiText.T("About"));
        var service=main.Updates;
        var version=service.Identity?.Version??typeof(MainWindow).Assembly.GetName().Version??new Version(0,0,0,0);
        string buildId=typeof(MainWindow).Assembly.ManifestModule.ModuleVersionId.ToString("N")[..16];
        string info="Kat translator\n"+UiText.T("Version")+": "+version.ToString(3)+"\n"+UiText.T("Build")+": "+version.Revision+"\n"+UiText.T("Build ID")+": "+buildId;
        var group=new StackPanel{Margin=new Thickness(10)};
        group.Children.Add(new TextBlock{Text="Kat translator",FontWeight=FontWeights.SemiBold,FontSize=17,Margin=new Thickness(2,0,2,6)});
        group.Children.Add(new TextBlock{Text=UiText.T("Offline translator for voice, text and images. AI models run on your device after downloading the required packages."),Foreground=muted,FontSize=14,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(2,0,2,8)});
        if(service.Identity==null)group.Children.Add(new TextBlock{Text=UiText.T("Development build"),Foreground=muted,FontSize=13,Margin=new Thickness(2,0,2,4)});
        void Divide()=>group.Children.Add(new Border{Height=1,Background=new SolidColorBrush(Color.FromRgb(54,54,54)),Margin=new Thickness(0,3,0,3)});
        void ValueRow(string label,string value,bool code=false,bool copyBuild=false){
            Divide();var row=new DockPanel{LastChildFill=true,Margin=new Thickness(2,3,2,3),MinHeight=32};
            if(copyBuild){
                var copy=new Button{Content=KatIcon.Create("Copy",19),Style=(Style)FindResource("IconAction"),Width=32,ToolTip=UiText.T("Copy version and build")};
                AutomationProperties.SetAutomationId(copy,"AboutVersionCopy");AutomationProperties.SetName(copy,UiText.T("Copy version and build"));
                copy.Click+=(_,_)=>{try{Clipboard.SetText(info);}catch(System.Runtime.InteropServices.COMException){Note(UiText.T("Clipboard busy. Try again."));}};
                DockPanel.SetDock(copy,Dock.Right);row.Children.Add(copy);
            }
            var val=new TextBlock{Text=value,FontSize=16,FontWeight=FontWeights.SemiBold,VerticalAlignment=VerticalAlignment.Center,TextAlignment=TextAlignment.Right,Margin=new Thickness(8,0,2,0)};
            if(code)val.FontFamily=new FontFamily("Consolas");DockPanel.SetDock(val,Dock.Right);row.Children.Add(val);
            row.Children.Add(new TextBlock{Text=UiText.T(label),FontSize=16,VerticalAlignment=VerticalAlignment.Center});group.Children.Add(row);
        }
        ValueRow("Version",version.ToString(3));ValueRow("Build",version.Revision.ToString(),copyBuild:true);ValueRow("Build ID",buildId,code:true);
        void Link(string label,string id,Action action){
            Divide();var line=new DockPanel{LastChildFill=true};var chevron=KatIcon.Create("Next",15);chevron.Foreground=muted;chevron.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(chevron,Dock.Right);line.Children.Add(chevron);
            line.Children.Add(new TextBlock{Text=UiText.T(label),Foreground=Brushes.White,VerticalAlignment=VerticalAlignment.Center});
            var button=new Button{Style=(Style)FindResource("IconAction"),Content=line,HorizontalContentAlignment=HorizontalAlignment.Stretch,MinHeight=34,Margin=new Thickness(0)};
            AutomationProperties.SetAutomationId(button,id);AutomationProperties.SetName(button,UiText.T(label));button.Click+=(_,_)=>action();group.Children.Add(button);
        }
        Link("Language detection — licenses","AboutLanguageLicenses",()=>Navigate(About,LanguageLicenses));
        Link("Privacy and accuracy","AboutPrivacy",()=>Navigate(About,Privacy));
        rows.Children.Add(new Border{Background=new SolidColorBrush(Color.FromRgb(38,38,38)),CornerRadius=new CornerRadius(12),Child=group,Margin=new Thickness(4,0,4,14)});
        Note(UiText.T("App updates"));
        if(VoxPackage.DirectPreview)Note(UiText.T("Windows Direct Preview has no Windows code-signing certificate. Kat verifies the update separately. Windows security checks still apply. Updating keeps your models, settings and history."));
        Note(UiText.T("Check for updates daily while Kat is running; declined versions are offered at most weekly. Installation requires confirmation."));
        var status=new TextBlock{Foreground=muted,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(9)};
        AutomationProperties.SetAutomationId(status,"UpdateStatus");
        var auto=new CheckBox{Content=UiText.T("Automatically check for updates"),IsChecked=service.Preferences.Automatic,IsEnabled=service.Available,Margin=new Thickness(8)};
        AutomationProperties.SetAutomationId(auto,"UpdateAutomatic");
        var check=new Button{Content=UiText.T("Check for updates"),IsEnabled=service.Available};
        AutomationProperties.SetAutomationId(check,"UpdateCheck");
        var install=new Button{Content=UiText.T("Download and open installer"),IsEnabled=false};
        AutomationProperties.SetAutomationId(install,"UpdateInstall");
        var cancel=new Button{Content=UiText.T("Cancel"),IsEnabled=false};
        AutomationProperties.SetAutomationId(cancel,"UpdateCancel");
        void Refresh()
        {
            check.IsEnabled=service.Available&&!service.Busy;auto.IsEnabled=check.IsEnabled;
            install.IsEnabled=check.IsEnabled&&service.Candidate!=null;install.Visibility=service.Candidate!=null?Visibility.Visible:Visibility.Collapsed;cancel.Visibility=service.Busy||activeDownload!=null?Visibility.Visible:Visibility.Collapsed;
            status.Text=!service.Available?(VoxPackage.DirectPreview?UiText.T("Direct Preview updates require the installed release and its pinned verification key."):UiText.T("Updates require an installed, signed Windows Direct release.")):
                service.Candidate is {} offer?UiText.T("Update available: ")+offer.Version+"\n\n"+offer.Note(UiText.Current):UiText.T("Check for a newer verified version.");
        }
        bool restoringAutomatic=false;
        void SaveAutomatic(object sender,RoutedEventArgs e)
        {
            // UI Automation Toggle and keyboard changes must persist just
            // like a mouse click. A failed save restores the prior state
            // without re-entering the handler.
            if(restoringAutomatic)return;
            try{service.SetAutomatic(auto.IsChecked==true);}
            catch(Exception error) when(error is IOException or UnauthorizedAccessException){
                restoringAutomatic=true;try{auto.IsChecked=service.Preferences.Automatic;}finally{restoringAutomatic=false;}
                status.Text=UiText.T("Could not save update preferences.");
            }
        }
        auto.Checked+=SaveAutomatic;auto.Unchecked+=SaveAutomatic;
        async Task Perform(bool apply)
        {
            if(activeDownload!=null||service.Busy)return;
            var selected=service.Candidate;
            if(apply)
            {
                var question=VoxPackage.DirectPreview
                    ?UiText.T("Download the update and quit Kat when the installer opens? Save any unfinished work first. Windows will ask you to confirm installation.")
                    :UiText.T("Download the verified update and open the Windows installer? Kat will not install without your confirmation.");
                if(selected==null||KatDialog.Show(this,question,UiText.T("App updates"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
            }
            using var token=new CancellationTokenSource();activeDownload=token;back.IsEnabled=false;auto.IsEnabled=check.IsEnabled=install.IsEnabled=false;cancel.IsEnabled=true;
            string? notice=null;
            try
            {
                if(apply)
                {
                    status.Text=UiText.T("Verifying update package…");
                    await service.StageAndOpenAsync(selected!,token.Token);
                    QuitForUpdate=VoxPackage.DirectPreview && !token.IsCancellationRequested && IsVisible;
                    notice=UiText.T("Windows installer opened. Confirm the update there.");
                }
                else{status.Text=UiText.T("Checking for updates…");var result=await service.CheckAsync(true,token.Token);if(result==null)notice=UiText.T("No compatible newer update found.");}
            }
            catch(OperationCanceledException){notice=UiText.T("Update check or download cancelled.");}
            catch(InvalidDataException){notice=UiText.T("Update identity or signature verification failed.");}
            catch(Exception){notice=UiText.T("Update check or download failed. Kat remains available offline.");}
            finally{activeDownload=null;back.IsEnabled=true;cancel.IsEnabled=false;Refresh();if(notice!=null)status.Text=notice;}
            if(QuitForUpdate)Close();
        }
        check.Click+=async(_,_)=>await Perform(false);
        install.Click+=async(_,_)=>await Perform(true);
        cancel.Click+=(_,_)=>activeDownload?.Cancel();
        rows.Children.Add(auto);rows.Children.Add(check);rows.Children.Add(install);rows.Children.Add(cancel);rows.Children.Add(status);Refresh();

    }
    private void ReadNotice(string relative)
    {
        try{
            var file=new FileInfo(Path.Combine(AppContext.BaseDirectory,relative));
            if(!file.Exists||file.Length>2*1024*1024||file.Attributes.HasFlag(FileAttributes.ReparsePoint)){Note(UiText.T("License file unavailable."));return;}
            rows.Children.Add(new TextBox{Text=File.ReadAllText(file.FullName),IsReadOnly=true,TextWrapping=TextWrapping.Wrap,FontSize=14,Padding=new Thickness(9),BorderThickness=new Thickness(0)});
        }catch(IOException){Note(UiText.T("License file unavailable."));}catch(UnauthorizedAccessException){Note(UiText.T("License file unavailable."));}
    }
    private void LanguageLicenses()
    {
        Start("Language detection — licenses");
        ReadNotice("LanguageIdentification-NOTICE.txt");
    }
    private void Privacy()
    {
        Start("Privacy and accuracy");
        Note(UiText.T("Offline translation runs on this device. Online Voice sends only the locally recognized transcript after separate consent. Online Image sends only locally recognized text; image pixels and audio stay on this device."));
        Note(UiText.T("Internet is used for model and voice downloads, explicitly authorized online translation, and update checks. Model servers receive usual connection details and requested file names, not translation content."));
        Note(UiText.T("History is stored locally according to your selected retention settings. Diagnostic reports contain measurements and versions, not translation text, images or audio."));
        Note(UiText.T("AI translation can contain errors, omissions, additions and altered numbers or names. Verify important information against the original."));
        ActionRow(UiText.T("Full privacy policy")+" ›","AboutPrivacyPolicy",()=>{
            try{Process.Start(new ProcessStartInfo("https://etcusr.github.io/kat-translator/privacy/"){UseShellExecute=true})?.Dispose();}catch(System.ComponentModel.Win32Exception){Note(UiText.T("Could not open link."));}
        });
        ActionRow(UiText.T("Software licenses")+" ›","AboutSoftwareLicenses",()=>Navigate(Privacy,SoftwareLicenses));
    }
    private void SoftwareLicenses()
    {
        Start("Software licenses");
        foreach(var (label,path) in new[]{
#if KAT_DIRECT_PREVIEW
            ("Kat translator · GPLv3","Kat-LICENSE.txt"),(".NET","licenses/dotnet-LICENSE.txt"),(".NET Desktop","licenses/desktop-LICENSE.txt"),
#endif
            ("fastText · language identification","LanguageIdentification-NOTICE.txt"),("VoxNexus · llama.cpp","VoxNexus-ENGINE.txt"),
            ("Whisper · whisper.cpp","Whisper-ENGINE.txt"),("Index translation","Index-NOTICE.txt"),("ONNX Runtime","ORT-LICENSE.txt"),
            ("PP-OCR","PP-OCR-LICENSE.txt"),("Sherpa speech","speech-worker/Kat-Speech-NOTICE.txt"),("TinyASR","tiny-asr-worker/NOTICE.txt"),
            ("Flag artwork · Twemoji","Flags/NOTICE.txt")
        })ActionRow(label+" ›","SoftwareLicense."+label,()=>Navigate(SoftwareLicenses,()=>{Start(label);ReadNotice(path);}));
    }

}
