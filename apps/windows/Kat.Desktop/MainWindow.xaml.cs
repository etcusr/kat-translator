#if KAT_DIRECT_PREVIEW
using SelectedWindowsUpdates = Kat.Desktop.DirectUpdates;
#else
using SelectedWindowsUpdates = Kat.Desktop.WindowsUpdates;
#endif
using Kat.Core;
using Microsoft.Win32;
using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Input;
using System.Windows.Controls;

namespace Kat.Desktop;

public partial class MainWindow : Window
{
    internal SelectedWindowsUpdates Updates{get;}=new();
    private readonly System.Windows.Threading.DispatcherTimer updateTimer=new(){Interval=TimeSpan.FromMinutes(15)};
    private async Task CheckAutomaticUpdate()
    {
        if(!Updates.Available||!Updates.Preferences.Automatic||!CanTrayAct||voiceOutput.Playing||recording!=null||Updates.Busy)return;
        try
        {
            var release=Updates.Candidate;
            if(release==null||Updates.Preferences.MayCheck(false,DateTimeOffset.UtcNow.ToUnixTimeSeconds()))
                release=await Updates.CheckAsync(false,CancellationToken.None);
            if(release==null||!CanTrayAct||voiceOutput.Playing||recording!=null||!IsActive||!Updates.Preferences.Automatic||!Updates.TryRememberOffer(release))return;
            if(KatDialog.Show(this,UiText.T("An update is available. Open About to review it?")+"\n"+release.Version+
                "\n\n"+release.Note(UiText.Current),UiText.T("App updates"),MessageBoxButton.YesNo)==MessageBoxResult.Yes)
                OpenPanel("About");
        }
        catch(Exception){} // An unavailable or invalid update never interrupts translation.
    }
    private readonly VoxTranslator engine = new();
    private readonly WhisperRecognizer recognizer = new();
    private readonly TinyRecognizer tinyRecognizer=new();
    private readonly NemoRecognizer nemoRecognizer=new();
    private readonly PlanConnection plan=new();
    private readonly IndexTranslator index=new();
    private readonly Func<IndexTranslator,CancellationToken,Task<string>> indexLoader;
    private readonly Func<VoxTranslator,CancellationToken,Task> voxLoader;
    // Optional compact-model warmup is separate from actionable UI work.
    // Only the dispatcher publishes its state, and Vox's own operation gate
    // serializes native loading/translation/unloading.
    private CancellationTokenSource? warmVoxCancellation;
    private Task? warmVoxTask;
    internal bool IsVoxWarming=>warmVoxCancellation!=null;
    private readonly Func<string,IProgress<string>?,CancellationToken,Task<AdaptiveRecognition.Profile?>> measureRecognition;
    private readonly VoiceOutput voiceOutput;
    private RuntimePreferences runtimePrefs=RuntimePreferences.Load();
    private readonly System.Windows.Threading.DispatcherTimer idleTimer=new(){Interval=TimeSpan.FromSeconds(15)};
    private DateTime lastModelUse=DateTime.UtcNow;
    // Auto selection consumes an exact completed profile or qualified
    // prior only. No workspace event or idle timer can start a benchmark.
    internal bool CanCalibrateRecognition(string language)=>!closing&&active==null&&quickWindow==null&&preview==null&&recording==null&&AdaptiveRecognition.CanRun(language,true);
    internal async Task<AdaptiveRecognition.Profile?> CalibrateRecognitionFromQuickSetup(string language,IProgress<string>? progress,CancellationToken cancel,Func<bool> stillCurrent)
    {
        if(!stillCurrent()||!CanCalibrateRecognition(language))return null;
        var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);active=token;Busy(true);
        try{
            await voiceOutput.Unload();await UnloadVoxAsync();await index.UnloadAsync();
            await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();
            token.Token.ThrowIfCancellationRequested();
            var profile=await Task.Run(()=>measureRecognition(language,progress,token.Token),token.Token);
            // Await resumes on this window's UI dispatcher. Closing/cancelling
            // Quick Setup invalidates the page before a late native completion
            // can publish. Measurement itself has no persistent side effects.
            token.Token.ThrowIfCancellationRequested();
            if(profile==null||closing||active!=token||!stillCurrent())return null;
            return AdaptiveRecognition.CommitMeasured(language,true,profile,token.Token)?profile:null;
        }finally{Finish(token);if(voiceMode)RefreshSpeechEngineLabel();}
    }

    private bool updatingRuntimePrefs;
    internal RuntimePreferences RuntimeSettings=>runtimePrefs;
    internal bool ModelsLoaded=>IsVoxWarming||engine.IsLoaded||recognizer.IsLoaded||tinyRecognizer.IsLoaded||nemoRecognizer.IsLoaded||index.IsLoaded||voiceOutput.WorkerMemory().Any();
    internal IEnumerable<(string Name,long Working,long Peak,long Private)> RecognitionWorkerMemory()
    {
        if(tinyRecognizer.WorkerMemory() is { } tiny)yield return("TinyASR",tiny.Working,tiny.Peak,tiny.Private);
        if(nemoRecognizer.WorkerMemory() is { } nemo)yield return("NeMo",nemo.Working,nemo.Peak,nemo.Private);
    }
    internal VoiceOutput VoiceOutput=>voiceOutput;
    private readonly Dictionary<string,PipelineSnapshot> recentPipelines=new();
    internal IReadOnlyList<PipelineSnapshot> PipelineMeasurements=>recentPipelines.Values.ToArray();
    internal void RememberPipeline(PipelineSnapshot snapshot)=>recentPipelines[snapshot.Mode]=snapshot;
    private string? finalLanguage;
    private Guid? finalSpeechHistoryId;
    private TranslationModelPreference translationPreference;
    private bool accuratePreference=>translationPreference==TranslationModelPreference.Index9B;
    private (long bytes,DateTime modified)? invalidVox;
    private bool updatingAccuracy;
    private bool indexLanguageScope;
    private bool sourceAllowsAuto;
    private TranslationAccess textAccess=TranslationAccess.Offline;
    private bool onlineApproved;
    private TranslationAccess voiceAccess=TranslationAccess.Offline;
    private bool voiceApproved;
    private TranslationAccess imageAccess=TranslationAccess.Offline;
    private bool imageApproved;
    private bool voiceMode;
    private bool imageMode;
    private ImageTranslationResult? imageResult;
    private ImagePreview? preview;
    private ImagePreviewSurface? inlineImage;
    private OcrReadingOrder imageReadingOrder=OcrReadingOrder.Standard;
    private bool updatingImageOrder;
    private bool pairChosen;
    private (Language Source,Language Target)? beforeImage;
    private void ChoosePair(){pairChosen=true;beforeImage=null;}
    private Language? lastExplicitSource;
    private record ResultSource(string Detected,string SelectedSource,string SelectedTarget);
    private ResultSource? finalSource;
    private record ModeState(string Source,string Result,string? Final,ResultSource? SourceInfo,string? FinalLanguage,Guid? SpeechHistoryId);
    private readonly Dictionary<int,ModeState> modeStates=new();
    private int ModeKey=>voiceMode?0:imageMode?2:1;
    private string? speakingField;
    private float[]? originalAudio;
    private bool originalExpanded=true;
    private (CapturedSpeech clip,Language first,Language second)? voiceDirectionRetry;
    private (OcrImage image,Language first,Language second,bool screenRegion)? imageDirectionRetry;
    private const string UncertainDirectionStatus="Cannot confidently detect a supported source. Choose the source language manually.";
    private void ClearDirectionRetry()
    {
        bool hadRetry=voiceDirectionRetry!=null||imageDirectionRetry!=null;
        bool hadImage=imageDirectionRetry!=null;
        voiceDirectionRetry=null;imageDirectionRetry=null;
        if(DirectionChoices!=null)DirectionChoices.Visibility=Visibility.Collapsed;
        RefreshActionSpacing();
        if(PendingImageDisplay!=null)PendingImageDisplay.Source=null;
        if(hadRetry&&StatusText?.Text==UiText.T(UncertainDirectionStatus))StatusText.Text=imageMode?ImageAccessStatus:"";
        if(hadImage&&ImageContainer!=null)RefreshWorkspace();
    }
    internal void OfferImageDirection(OcrImage image,Language first,Language second,bool screenRegion=false)
    {
        image.Validate();
        var bitmap=System.Windows.Media.Imaging.BitmapSource.Create(image.Width,image.Height,96,96,System.Windows.Media.PixelFormats.Bgra32,null,image.Bgra,image.Width*4);
        bitmap.Freeze();
        imageDirectionRetry=(image,first,second,screenRegion);PendingImageDisplay.Source=bitmap;
        OfferDirection(first,second);StatusText.Text=UiText.T(UncertainDirectionStatus);
        RefreshWorkspace();
    }
    private void OfferDirection(Language first,Language second){
        DirectionFirst.Content=LanguageSelect.Display(first,UiText.Current);DirectionSecond.Content=LanguageSelect.Display(second,UiText.Current);
        System.Windows.Automation.AutomationProperties.SetName(DirectionFirst,UiText.T("Choose source language")+": "+DirectionFirst.Content);
        System.Windows.Automation.AutomationProperties.SetName(DirectionSecond,UiText.T("Choose source language")+": "+DirectionSecond.Content);
        DirectionChoices.Visibility=Visibility.Visible;RefreshActionSpacing();
    }
    private async void RetryDirection(object sender,RoutedEventArgs e){
        if(active!=null||closing)return;
        bool reversed=sender==DirectionSecond;
        var sound=voiceDirectionRetry;var picture=imageDirectionRetry;ClearDirectionRetry();
        if(voiceMode&&sound is {} voice)await RunVoice(reversed?voice.second:voice.first,reversed?voice.first:voice.second,_=>Task.FromResult<CapturedSpeech?>(voice.clip),forceDirection:true);
        else if(imageMode&&picture is {} image)await RunImage(reversed?image.second:image.first,reversed?image.first:image.second,_=>Task.FromResult(image.image),forceDirection:true,screenRegion:image.screenRegion);
    }

    private readonly bool hasOcrRuntime=File.Exists(Path.Combine(AppContext.BaseDirectory,"KatOCRRuntime.dll"));
    private GlobalQuickHotkey? regionHotkey;
// Native region capture has passed the actual 100/125% DPI guest gates.
    private const bool RegionCandidateEnabled=true;
    private RecordingSession? recording;
    private readonly HoldRecordingGesture holdRecording;
    private readonly bool hasSpeechRuntime = File.Exists(Path.Combine(AppContext.BaseDirectory, "KatWhisperRuntime.dll"));
    private CancellationTokenSource? active;
    private string? finalText;
    private bool closing;
    private int generation;
    private GlobalQuickHotkey? quickHotkey;
    private HotkeyPreferences hotkeys=HotkeyPreferences.Load();
    private int nextHotkeyId=0x4B10;
    private TrayIntegration? tray;
    private bool modal;
    private QuickWindow? quickWindow;
    private bool capturingQuickSelection;
    private TextBox? lastKatTextBox;

    public MainWindow():this(IndexCapability.LoadForTranslationAsync){}
    internal MainWindow(Func<IndexTranslator,CancellationToken,Task<string>> indexLoader,VoiceOutput? playbackOutput=null,Func<string,IProgress<string>?,CancellationToken,Task<AdaptiveRecognition.Profile?>>? measureRecognition=null,Func<VoxTranslator,CancellationToken,Task>? voxLoader=null)
    {
        this.indexLoader=indexLoader;this.voxLoader=voxLoader??((translator,token)=>translator.LoadAsync(VoxPackage.InstalledPath,token));this.voiceOutput=playbackOutput??new();this.measureRecognition=measureRecognition??((language,progress,token)=>AdaptiveRecognition.Measure(language,true,progress,token));InitializeComponent();
        if(VoxPackage.IsolatedPackageFixture)Title="Kat translator (isolated package test)";
        holdRecording=new(this,RecordButton,()=>runtimePrefs.HoldToRecord,()=>recording!=null,
            ()=>RecordClicked(RecordButton,new RoutedEventArgs()),()=>RecordClicked(RecordButton,new RoutedEventArgs()),()=>CancelClicked(RecordButton,new RoutedEventArgs()));
        PreviewKeyDown+=(_,e)=>{if(e.Key==Key.Escape&&holdRecording.IsHolding){e.Handled=true;holdRecording.Abort();}};
        voiceOutput.Changed+=()=>{lastModelUse=DateTime.UtcNow;RefreshVoiceOutput();if(closing&&!voiceOutput.Playing)Dispatcher.BeginInvoke((Action)Close);};
        ApplyRuntimePreferences();
        foreach(var (order,label) in new[]{(OcrReadingOrder.Standard,"Ordinary reading order"),(OcrReadingOrder.Table,"Table by rows"),(OcrReadingOrder.Columns,"Two columns")})
        {
            var choice=new ComboBoxItem{Tag=order,Content=UiText.T(label)};
            System.Windows.Automation.AutomationProperties.SetAutomationId(choice,"ImageReadingOrder."+order);ImageReadingOrderBox.Items.Add(choice);
        }
        ImageReadingOrderBox.SelectedIndex=0;ImageReadingOrderBox.SelectionChanged+=ImageReadingOrderChanged;
        SetupSpeedControl(SourceSizeButton);SetupSpeedControl(ResultSizeButton);
        idleTimer.Tick+=async(_,_)=>{
            if(RuntimePreferences.ShouldUnload(runtimePrefs.IdleUnloadMinutes,DateTime.UtcNow-lastModelUse,ModelsLoaded,
                active!=null||quickWindow!=null||modal||preview!=null||voiceOutput.Playing||capturingQuickSelection||closing))await ReleaseModelsAsync(false);
        };
        idleTimer.Start();
        MoreAccurate.Checked+=AccuracyChanged;MoreAccurate.Unchecked+=AccuracyChanged;
        VoiceModeButton.IsEnabled = hasSpeechRuntime;
        ImageModeButton.IsEnabled=hasOcrRuntime;
        if(!hasOcrRuntime) ImageModeButton.ToolTip=UiText.T("OCR runtime not included in this development build.");
        if (!hasSpeechRuntime) VoiceModeButton.ToolTip = "Speech runtime not included in this development build.";
        // Fit the initial window to the primary work area in device-independent units.
        // Leave ordinary native resize/drag behavior intact.
        var work = SystemParameters.WorkArea;
        Width = Math.Max(MinWidth, Math.Min(Width, work.Width - 24));
        Height = Math.Max(MinHeight, Math.Min(Height, work.Height - 24));
        SourceLanguage.ItemsSource = TextLanguageDetector.Available ? new[]{TextLanguageDetector.Automatic}.Concat(VoxPackage.Languages) : VoxPackage.Languages;
        TargetLanguage.ItemsSource = VoxPackage.Languages;
        SourceLanguage.SelectedItem = VoxPackage.Languages.First(l => l.Code == "en");
        TargetLanguage.SelectedItem = VoxPackage.Languages.First(l => l.Code == "ru");
        if (File.Exists(VoxPackage.InstalledPath))
            StatusText.Text = UiText.T("Offline model available. Verified on first use.");
        SourceText.GotKeyboardFocus+=(_,_)=>lastKatTextBox=SourceText;
        ResultText.GotKeyboardFocus+=(_,_)=>lastKatTextBox=ResultText;
        SourceText.Focus();lastKatTextBox=SourceText;
        ApplyDiagnostics();
        SourceLanguage.SelectionChanged+=(_,_)=>{if(SourceLanguage.SelectedItem is Language from&&from.Code!="auto")lastExplicitSource=from;UpdateLanguageLabels();UpdateDirection();RefreshVoiceOutput();if(!updatingAccuracy)UpdateAccuracy();};
        TargetLanguage.SelectionChanged+=(_,_)=>{UpdateLanguageLabels();UpdateDirection();RefreshVoiceOutput();if(!updatingAccuracy)UpdateAccuracy();};
        SourceLanguage.UserSelected+=(_,_)=>{ChoosePair();ClearDirectionRetry();OfferSetupForSelection();};
        TargetLanguage.UserSelected+=(_,_)=>{ChoosePair();ClearDirectionRetry();OfferSetupForSelection();};
        SourceText.TextChanged+=(_,_)=>{
            if(active==null&&!voiceMode&&!imageMode){
                if(speakingField=="source")voiceOutput.Stop();
                if(finalText!=null)InvalidateTextResult();
            }
            EditorChanged();
        };
        ResultText.TextChanged+=(_,_)=>EditorChanged();
        translationPreference=TranslationModelRouting.Restore(ReadPreference(TranslationPreferencePath),ReadPreference(AccuracyPreferencePath));
        lastExplicitSource=SourceLanguage.SelectedItem as Language;UpdateLanguageLabels();UpdateDirection();UpdateAccess();UpdateCounts();RefreshWorkspace();
        SetMode(hasSpeechRuntime);
        TextTwoWay.IsChecked=runtimePrefs.TwoWay;
        TextTwoWay.Checked+=(_,_)=>SaveDirectionPreference();TextTwoWay.Unchecked+=(_,_)=>SaveDirectionPreference();
        System.ComponentModel.DependencyPropertyDescriptor.FromProperty(TextBlock.TextProperty,typeof(TextBlock)).AddValueChanged(StatusText,(_,_)=>UpdateStatusPresentation());
        UpdateStatusPresentation();
        SizeChanged+=(_,_)=>LayoutHeader();
        StateChanged+=(_,_)=>{
            MaximizeWindowButton.Content=KatIcon.Create(WindowState==WindowState.Maximized?"Restore":"Maximize",15);
            if(WindowState==WindowState.Minimized)CancelVoxWarmup();
        };
        void AutoPrepare(){if(Application.Current is not App{FixtureOwnsStartup:true})StartAutomaticPreparation();}
        Loaded+=(_,_)=>{LayoutHeader();AutoPrepare();};
        Activated+=(_,_)=>AutoPrepare();
        PreviewKeyDown+=HandleShortcutKey;
        if(Updates.Available)
        {
            updateTimer.Tick+=async(_,_)=>await CheckAutomaticUpdate();
            Loaded+=async(_,_)=>await CheckAutomaticUpdate();
            Activated+=async(_,_)=>await CheckAutomaticUpdate();
            updateTimer.Start();
        }
    }
    private void MinimizeWindow(object sender,RoutedEventArgs e)=>SystemCommands.MinimizeWindow(this);
    private void MaximizeWindow(object sender,RoutedEventArgs e){if(WindowState==WindowState.Maximized)SystemCommands.RestoreWindow(this);else SystemCommands.MaximizeWindow(this);}
    private void CloseWindow(object sender,RoutedEventArgs e)=>SystemCommands.CloseWindow(this);
    private void LayoutHeader(){
        bool small=ActualWidth<1020;
        Grid.SetRow(ModeStack,0);Grid.SetColumn(ModeStack,small?0:1);Grid.SetColumnSpan(ModeStack,small?3:1);
        Grid.SetRow(DesktopOptions,small?1:0);Grid.SetColumn(DesktopOptions,0);Grid.SetColumnSpan(DesktopOptions,small?3:1);
        DesktopOptions.Orientation=small?Orientation.Horizontal:Orientation.Vertical;
        DesktopOptions.HorizontalAlignment=small?HorizontalAlignment.Center:HorizontalAlignment.Left;
        DesktopOptions.Margin=small?new Thickness(0,4,0,0):new Thickness(0,2,0,0);
        foreach(var item in DesktopOptions.Children.OfType<CheckBox>())item.Margin=small?new Thickness(4,2,10,2):new Thickness(0,2,0,2);
    }
    internal PlanConnection Plan=>plan;
    internal string CurrentAccessTitle=>UiText.T((voiceMode?voiceAccess:imageMode?imageAccess:textAccess) switch{TranslationAccess.Offline=>"Offline",TranslationAccess.Automatic=>"Auto",_=>"Online"});
    internal bool HasIndexRuntime=>IndexTranslator.RuntimeAvailable;
    private static string AccuracyPreferencePath=>Path.Combine(VoxPackage.StorageRoot,"index-accurate.pref");
    private static string TranslationPreferencePath=>Path.Combine(VoxPackage.StorageRoot,"translation-model.pref");
    private static string? ReadPreference(string path){
        try{return File.Exists(path)&&new FileInfo(path).Length<=32?File.ReadAllText(path):null;}
        catch(IOException){return null;}catch(UnauthorizedAccessException){return null;}
    }
    internal TranslationModelPreference TranslationPreference=>translationPreference;
    internal TranslationModelAvailability TranslationAvailability=>Availability(IndexCapability.Status());
    private TranslationModelAvailability Availability(IndexCapability.Readiness state)
    {
        var stamp=VoxStamp();
        return new(File.Exists(Path.Combine(AppContext.BaseDirectory,"KatVoxRuntime.dll")),state.available,
            stamp is {} f&&f.bytes==VoxPackage.Bytes&&stamp!=invalidVox,state.ready);
    }
    internal TranslationModelDecision? ResolveTranslation(string source,string target,TranslationModelPreference? preference=null)=>
        TranslationModelRouting.Resolve(preference??translationPreference,source,target,TranslationAvailability);
    private TranslationModelDecision? CurrentTranslation=>ResolveTranslation(CurrentSourceCode,CurrentTargetCode);
    private bool UseAccurate=>CurrentTranslation?.Backend==TranslationBackend.Index9B;
    private static bool RemotePair(string source,string target)=>(source=="auto"||VoxPackage.Supports(source))&&VoxPackage.Supports(target);
    private bool CurrentRemotePair=>RemotePair(CurrentSourceCode,CurrentTargetCode);
    internal bool ChangeTranslationPreference(TranslationModelPreference requested)
    {
        if(active!=null||closing||requested==TranslationModelPreference.Index9B&&!HasIndexRuntime)return false;
        string? part=null;
        try{
            Directory.CreateDirectory(VoxPackage.StorageRoot);
            part=TranslationPreferencePath+"."+Guid.NewGuid().ToString("N")+".part";
            File.WriteAllText(part,requested.ToString());File.Move(part,TranslationPreferencePath,true);
            translationPreference=requested;if(requested==TranslationModelPreference.Index9B)CancelVoxWarmup();UpdateAccuracy();return true;
        }catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}
        finally{if(part!=null)try{File.Delete(part);}catch(IOException){}catch(UnauthorizedAccessException){}}
    }
    private void AccuracyChanged(object sender,RoutedEventArgs e)
    {
        if(updatingAccuracy)return;
        if(!TranslationModelRouting.QualitySwitchEnabled(CurrentSourceCode,CurrentTargetCode,TranslationAvailability,
            (voiceMode?voiceAccess:imageMode?imageAccess:textAccess)==TranslationAccess.Online,active!=null)||
            !ChangeTranslationPreference(MoreAccurate.IsChecked==true?TranslationModelPreference.Index9B:TranslationModelPreference.VoxNexus))
            UpdateAccuracy();
    }
    private void ApplyLanguageScope()
    {
        bool broad=HasIndexRuntime;
        bool allowAuto=TextLanguageDetector.Available&&(!voiceMode||hasSpeechRuntime);
        if(broad==indexLanguageScope&&allowAuto==sourceAllowsAuto&&SourceLanguage.ItemsSource!=null)return;
        var current=(SourceLanguage.SelectedItem as Language,TargetLanguage.SelectedItem as Language);
        indexLanguageScope=broad;sourceAllowsAuto=allowAuto;
        IReadOnlyList<Language> languages=broad?IndexLanguages.All:VoxPackage.Languages;
        SourceLanguage.ItemsSource=allowAuto?new[]{TextLanguageDetector.Automatic}.Concat(languages):languages;
        TargetLanguage.ItemsSource=languages;
        Language Pick(Language? requested,string fallback)=>languages.FirstOrDefault(l=>l.Code==requested?.Code)??languages.Single(l=>l.Code==fallback);
        SourceLanguage.SelectedItem=allowAuto&&current.Item1?.Code=="auto"?TextLanguageDetector.Automatic:
            Pick(current.Item1?.Code=="auto"?lastExplicitSource:current.Item1,"en");
        TargetLanguage.SelectedItem=Pick(current.Item2,"ru");
        UpdateDirection();
    }
    private void UpdateAccuracy()
    {
        if(updatingAccuracy)return;
        updatingAccuracy=true;
        try{
            ApplyLanguageScope();
            var state=IndexCapability.Status();
            var available=Availability(state);
            bool accurate=TranslationModelRouting.Resolve(translationPreference,CurrentSourceCode,CurrentTargetCode,available)?.Backend==TranslationBackend.Index9B;
            bool online=(voiceMode?voiceAccess:imageMode?imageAccess:textAccess)==TranslationAccess.Online;
            MoreAccurate.IsEnabled=TranslationModelRouting.QualitySwitchEnabled(CurrentSourceCode,CurrentTargetCode,available,online,active!=null);
            MoreAccurate.IsChecked=accuratePreference;
            MoreAccurate.ToolTip=online?UiText.T("Index accuracy selection applies to local translation."):UiText.IndexReason(state.reason);
            if(imageMode)EngineLabel.Text=OcrEngineLabel(accurate);
            else if(voiceMode)RefreshSpeechEngineLabel(accurate);
            else EngineLabel.Text=online?"ChatGPT":accurate?"Index-Translate 9B · "+(index.ActiveBackend??IndexTranslator.BackendName):"VoxNexus · 0.6B · CPU";
        }finally{updatingAccuracy=false;}
    }
    internal bool CanVoxBenchmark=>!closing&&active==null&&quickWindow==null&&preview==null&&recording==null&&File.Exists(VoxPackage.InstalledPath);
    internal async Task<VoxBenchmarkResult> ProbeVox(string selectedTarget,CancellationToken cancel)
    {
        if(!CanVoxBenchmark)throw new InvalidOperationException("Vox benchmark unavailable.");
        var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);
        token.CancelAfter(TimeSpan.FromMinutes(2));active=token;Busy(true);
        try
        {
            await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();
            await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();await index.UnloadAsync();
            token.Token.ThrowIfCancellationRequested();
            return await VoxBenchmark.MeasureAsync(engine,selectedTarget,token.Token);
        }
        finally
        {
            try{await UnloadVoxAsync();}
            finally{Finish(token);}
        }
    }
    internal async Task<double> ProbeIndex(CancellationToken token,string? backend=null)
    {
        await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();await index.UnloadAsync();
        try{return await IndexCapability.ProbeAsync(index,token,backend);}
        finally{await index.UnloadAsync();UpdateAccuracy();}
    }
    private async void ImportIndex()
    {
        if(active!=null||quickWindow!=null)return;
        var picker=new OpenFileDialog{Filter="Kat Index9B GGUF (*.gguf)|*.gguf",CheckFileExists=true,Multiselect=false};
        if(picker.ShowDialog(this)!=true)return;
        var token=new CancellationTokenSource();active=token;Busy(true);
        StatusText.Text=UiText.T("Verifying Index9B model…");
        try{await index.UnloadAsync();await IndexPackage.ImportAsync(picker.FileName,token.Token);StatusText.Text=UiText.T("Index9B verified. Run local benchmark in Settings.");}
        catch(OperationCanceledException){StatusText.Text=UiText.T("Index import cancelled.");}
        catch(Exception){StatusText.Text=UiText.T("Index import failed. Use the exact official pinned Q4_K_M model.");}
        finally{Finish(token);}
    }
    private void UpdateAccess()
    {
        bool supported=true;
        var access=voiceMode?voiceAccess:imageMode?imageAccess:textAccess;
        var accent=(System.Windows.Media.Brush)FindResource("Accent");
        var dark=new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(20,20,20));
        foreach(var b in new[]{AccessOffline,AccessAuto,AccessOnline})
        {
            bool selected=(b==AccessOffline&&access==TranslationAccess.Offline)||(b==AccessAuto&&access==TranslationAccess.Automatic)||(b==AccessOnline&&access==TranslationAccess.Online);
            b.Background=selected?accent:dark;b.Foreground=selected?dark:System.Windows.Media.Brushes.White;
            b.IsEnabled=active==null&&(supported||b==AccessOffline);
        }
        AccessAuto.ToolTip=voiceMode?UiText.T("Voice Auto uses local models. Choose Online to send only the transcript."):supported?UiText.T("Try ChatGPT when signed in, otherwise verified offline model"):UiText.T("Voice currently remains local.");
        AccessOnline.ToolTip=supported?UiText.T("Explicit ChatGPT translation"):UiText.T("Voice currently remains local.");
        UpdateAccuracy();RefreshPrimaryAction();
    }
    private void AccessClicked(object sender,RoutedEventArgs e)
    {
        if(active!=null||quickWindow!=null)return;
        var requested=sender==AccessOffline?TranslationAccess.Offline:sender==AccessAuto?TranslationAccess.Automatic:TranslationAccess.Online;
        if(requested==TranslationAccess.Online&&!CurrentRemotePair){StatusText.Text=UiText.T("Choose a supported online language pair.");return;}
        if((voiceMode?requested==TranslationAccess.Online:requested!=TranslationAccess.Offline)&&!(voiceMode?voiceApproved:imageMode?imageApproved:onlineApproved))
        {
            string consent=voiceMode?UiText.T("Online Voice translation recognizes speech locally, then sends only the transcript to ChatGPT. Audio stays on this device. Voice Auto remains local. Allow speech transcript transfer for this app session?"):imageMode?UiText.T("Online Image translation recognizes the imported photo or selected screen region locally, then sends only recognized text to ChatGPT. Image pixels and files stay on this device. Auto may use the verified local model instead. Allow recognized image text transfer for this app session?"):UiText.T("Online text translation sends the selected or entered text to ChatGPT. Auto tries ChatGPT when signed in, otherwise uses your verified offline model. Image and speech text require separate approval. Allow text transfer for this app session?");
            if(KatDialog.Show(this,consent,UiText.T("Online translation"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
            if(voiceMode)voiceApproved=true;else if(imageMode)imageApproved=true;else onlineApproved=true;
        }
        if(requested==TranslationAccess.Online)
        {
            try
            {
                if(!plan.Connected){new DesktopPanels(this,"ChatGPT").ShowDialog();if(!plan.Connected){StatusText.Text=UiText.T("Sign in to use online translation. Current mode retained.");return;}}
            }
            catch(PlanException ex){StatusText.Text=UiText.T(ex.Message);return;}
        }
        if(voiceMode){voiceAccess=requested;UpdateAccess();StatusText.Text="";RefreshSpeechEngineLabel();return;}
        if(imageMode){imageAccess=requested;UpdateAccess();RefreshWorkspace();StatusText.Text=ImageAccessStatus;return;}
        textAccess=requested;UpdateAccess();
        StatusText.Text=requested switch{TranslationAccess.Offline=>UiText.T("Offline text translation."),TranslationAccess.Automatic=>UiText.T("Auto · ChatGPT when authorized; verified offline fallback."),_=>UiText.T("Online text translation · ChatGPT")};
    }
    private void UpdateDirection(){
        bool manual=(SourceLanguage.SelectedItem as Language)?.Code!="auto";
        SwapButton.IsEnabled=active==null&&manual;
        bool supported=manual&&TextLanguageDetector.Available&&CurrentSourceCode!=CurrentTargetCode;
        if(voiceMode)supported&=RecognitionRoute.Supports(runtimePrefs.Recognition,CurrentSourceCode)&&RecognitionRoute.Supports(runtimePrefs.Recognition,CurrentTargetCode);
        if(imageMode)supported&=OcrPackages.ForLanguage(CurrentSourceCode)!=null&&OcrPackages.ForLanguage(CurrentTargetCode)!=null;
        TextTwoWay.IsEnabled=active==null&&supported;
        TextTwoWay.Visibility=supported?Visibility.Visible:Visibility.Collapsed;
        UpdateLanguageCaptions();
    }
    private void SaveDirectionPreference(){if(!updatingRuntimePrefs&&!ChangeRuntime(runtimePrefs with{TwoWay=TextTwoWay.IsChecked==true}))StatusText.Text=UiText.T("Could not save setting.");UpdateLanguageCaptions();RefreshVoiceOutput();}
    private void UpdateLanguageCaptions(){
        bool both=TextTwoWay.Visibility==Visibility.Visible&&TextTwoWay.IsChecked==true;
        SourceLanguage.Caption=both?"":UiText.T("From");
        TargetLanguage.Caption=both?"":UiText.T("To");
    }
    private static string LanguageCode(string code){
        if(code=="auto")return UiText.T("Auto");
        try{return System.Globalization.CultureInfo.GetCultureInfo(code).ThreeLetterISOLanguageName;}catch(System.Globalization.CultureNotFoundException){return code;}
    }
    // A detected or reversed source belongs to the completed text, even
    // when the selector still says Auto or shows the original direction.
    private string OriginalLanguage=>finalSource?.Detected??CurrentSourceCode;
    private void InvalidateTextResult()
    {
        ClearResult(this,new RoutedEventArgs());
        StatusText.Text="";
    }
    private void UpdateLanguageLabels(){
        if(active!=null)return;
        if(!updatingAccuracy&&!voiceMode&&!imageMode&&finalSource is {} saved&&
            (saved.SelectedSource!=CurrentSourceCode||saved.SelectedTarget!=CurrentTargetCode))
            InvalidateTextResult();
        SourceLabel.Text=LanguageCode(OriginalLanguage);
        ResultLabel.Text=LanguageCode(finalLanguage??CurrentTargetCode);
    }
    private (bool hasSource,bool canSubmit,bool hasResult) editorState;
    private void EditorChanged()
    {
        // Draft text changes many times a second. Only transitions between empty,
        // whitespace and usable content affect layout and voice/share controls.
        var next=(SourceText.Text.Length!=0,!string.IsNullOrWhiteSpace(SourceText.Text),ResultText.Text.Length!=0);
        UpdateCounts();
        if(next==editorState)return;
        editorState=next;
        RefreshWorkspace();
        RefreshPrimaryAction();
    }
    private void UpdateCounts(){
        SourceCount.Text=UiText.T("Characters:")+" "+SourceText.Text.Length;
        ResultCount.Text=UiText.T("Characters:")+" "+ResultText.Text.Length;
        SourcePlaceholder.Visibility=!voiceMode&&!imageMode&&string.IsNullOrEmpty(SourceText.Text)?Visibility.Visible:Visibility.Collapsed;
        ResultPlaceholder.Visibility=!voiceMode&&!imageMode&&string.IsNullOrEmpty(ResultText.Text)?Visibility.Visible:Visibility.Collapsed;
    }
    internal void RefreshVoiceOutput()
    {
        if(SpeakSourceButton==null||SpeakResultButton==null)return;
        var source=OriginalLanguage;
        var target=(TargetLanguage.SelectedItem as Language)?.Code??"";
        AutoSpeak.Visibility=imageMode?Visibility.Collapsed:Visibility.Visible;
        bool runtime=SpeechService.RuntimeAvailable;
        bool canSpeakTarget=SpeechVoicePackage.Supports(target)||
            TextTwoWay.IsEnabled&&TextTwoWay.IsChecked==true&&SpeechVoicePackage.Supports(CurrentSourceCode);
        AutoSpeak.IsEnabled=active==null&&!imageMode&&runtime&&canSpeakTarget&&SpeechVoicePackage.Installed;
        bool originalPlaying=voiceOutput.Playing&&speakingField=="source",resultPlaying=voiceOutput.Playing&&speakingField=="target";
        if(OriginalPlaybackButton!=null){
            bool recorded=voiceOutput.Playing&&speakingField=="recording";
            OriginalPlaybackButton.Visibility=voiceMode&&originalAudio!=null?Visibility.Visible:Visibility.Collapsed;
            OriginalPlaybackButton.IsEnabled=recorded||active==null&&!voiceOutput.Playing&&originalAudio!=null;
            KatIcon.Set(OriginalPlaybackButton,recorded?"Stop":"Play",22);
            System.Windows.Automation.AutomationProperties.SetName(OriginalPlaybackButton,UiText.T(recorded?"Stop original recording":"Play original recording"));
        }
        SpeakSourceButton.IsEnabled=originalPlaying||!voiceOutput.Playing&&active==null&&!string.IsNullOrWhiteSpace(SourceText.Text)&&runtime&&SpeechVoicePackage.Supports(source);
        SpeakResultButton.IsEnabled=resultPlaying||!voiceOutput.Playing&&active==null&&finalText!=null&&runtime&&SpeechVoicePackage.Supports(finalLanguage??"");
        KatIcon.Set(SpeakSourceButton,originalPlaying?"SpeakerOff":"Speaker",23);KatIcon.Set(SpeakResultButton,resultPlaying?"SpeakerOff":"Speaker",23);
        SpeakSourceButton.ToolTip=UiText.T(originalPlaying?"Stop pronunciation":"Speak original locally");
        SpeakResultButton.ToolTip=UiText.T(resultPlaying?"Stop pronunciation":"Speak complete translation locally");
        System.Windows.Automation.AutomationProperties.SetName(SpeakSourceButton,SpeakSourceButton.ToolTip.ToString());
        System.Windows.Automation.AutomationProperties.SetName(SpeakResultButton,UiText.T(resultPlaying?"Stop pronunciation":"Speak translation locally"));
        SpeakSourceButton.Visibility=voiceMode?Visibility.Collapsed:Visibility.Visible;
        SourceSizeButton.Visibility=voiceMode?Visibility.Collapsed:Visibility.Visible;
        var control=voiceOutput.Controls;
        foreach(var (button,playing) in new[]{(SourcePauseButton,originalPlaying),(ResultPauseButton,resultPlaying)}){
            button.Visibility=playing&&voiceOutput.Controlled?Visibility.Visible:Visibility.Collapsed;
            button.IsEnabled=control.CanPause&&!control.Pending;
            KatIcon.Set(button,control.Paused?"Play":"Pause",20);
            System.Windows.Automation.AutomationProperties.SetName(button,UiText.T(control.Paused?"Resume playback":"Pause playback"));
        }
        string speedLabel="×"+runtimePrefs.SpeechSpeed.ToString("0.##",System.Globalization.CultureInfo.CurrentCulture);
        SourceSizeButton.Content=ResultSizeButton.Content=speedLabel;
        foreach(var b in new[]{SourceSizeButton,ResultSizeButton})System.Windows.Automation.AutomationProperties.SetItemStatus(b,speedLabel);
        inlineImage?.UpdateSpeechState(voiceOutput.Playing&&speakingField=="image",active==null&&imageResult!=null&&SpeechService.RuntimeAvailable&&SpeechVoicePackage.Supports(imageResult.Target));
    }
    private void ApplyRuntimePreferences()
    {
        updatingRuntimePrefs=true;recognizer.RepairDateTime=runtimePrefs.WhisperDateRepair;voiceOutput.Speed=runtimePrefs.SpeechSpeed;voiceOutput.Automatic=!imageMode&&runtimePrefs.SpeakAutomatically(voiceMode);AutoSpeak.IsChecked=runtimePrefs.SpeakAutomatically(voiceMode);TextTwoWay.IsChecked=runtimePrefs.TwoWay;updatingRuntimePrefs=false;
        RecordButton.ToolTip=UiText.T(runtimePrefs.HoldToRecord?"Hold the microphone button or Space; release to stop. Escape discards.":"Record voice locally");
        System.Windows.Automation.AutomationProperties.SetHelpText(RecordButton,RecordButton.ToolTip?.ToString()??"");
        UpdateDirection();RefreshVoiceOutput();
    }
    internal bool ChangeRuntime(RuntimePreferences value)
    {
        try{value.Save();runtimePrefs=RuntimePreferences.Load();if(!runtimePrefs.AutomaticModelLoad||runtimePrefs.MemorySaving)CancelVoxWarmup();ApplyRuntimePreferences();if(voiceMode)RefreshSpeechEngineLabel();lastModelUse=DateTime.UtcNow;return true;}
        catch(IOException){ApplyRuntimePreferences();return false;}catch(UnauthorizedAccessException){ApplyRuntimePreferences();return false;}
    }
    internal async Task<bool> SetMemoryPolicy(bool saving){
        if(!ChangeRuntime(runtimePrefs with{MemorySaving=saving}))return false;
        if(saving&&ModelsLoaded)await ReleaseModelsAsync(true);
        return true;
    }
    internal async Task<bool> ChangeRecognition(string choice)
    {

        if(!ChangeRuntime(runtimePrefs with{Recognition=choice}))return false;
        try{await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();if(voiceMode)RefreshSpeechEngineLabel();return true;}
        catch(Exception){return false;}
    }
    private const string AutoLanguageNeedsCompatible="Automatic speech language requires Whisper or automatic recognition. Choose a language or change recognition in Settings.";
    private const string AutoLanguageNeedsPackage="Automatic speech language requires the verified Whisper model and enough local memory.";
    private string AutomaticSpeechLanguageLabel=>RecognitionRoute.SupportsAutomaticLanguage(runtimePrefs.Recognition)
        ?RecognitionRoute.ReadyAutomaticLanguage(runtimePrefs.Recognition,recognizer)?UiText.T("Whisper · automatic speech language"):UiText.T(AutoLanguageNeedsPackage)
        :UiText.T(AutoLanguageNeedsCompatible);
    internal string AutoSpeechStatus=>CurrentSourceCode=="auto"?AutomaticSpeechLanguageLabel:RecognitionRoute.Select(CurrentSourceCode,recognizer,tinyRecognizer,nemoRecognizer) is { } route?UiText.SpeechDecision(route,true):UiText.T("No ready Auto speech model. Install a supported package or free local RAM and commit.");
    private void AutoSpeechChanged(object sender,RoutedEventArgs e)
    {
        if(updatingRuntimePrefs)return;
        if(!ChangeRuntime(voiceMode?runtimePrefs with{VoiceAutoSpeak=AutoSpeak.IsChecked==true}:runtimePrefs with{TextAutoSpeak=AutoSpeak.IsChecked==true}))StatusText.Text=UiText.T("Could not save setting.");
    }
    internal void RefreshModelPackages(){UpdateAccuracy();RefreshVoiceOutput();}
    internal async Task<bool> ReleaseModelsAsync(bool explicitAction)
    {
        if(active!=null||quickWindow?.IsVisible==true||preview!=null||capturingQuickSelection||closing||(!explicitAction&&(modal||voiceOutput.Playing||quickWindow!=null)))return false;
        var token=new CancellationTokenSource();active=token;
        Busy(true);CancelButton.IsEnabled=false;
        try{await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();await index.UnloadAsync();return true;}
        catch(Exception){return false;}
        finally{Finish(token);}
    }
    private async Task PlayVoice(string text,string? language,Guid? archiveId=null,string field="target")
    {
        if(voiceOutput.Playing){voiceOutput.Stop();return;}
        if(language==null||active!=null||closing)return;
        if(!SpeechService.ReadyFor(language)){if(SpeechService.RuntimeAvailable&&SpeechVoicePackage.Supports(language))OpenOfflineVoiceSettings(language);return;}
        try{if(closing||active!=null)return;speakingField=field;if(!await voiceOutput.Toggle(text,language,async()=>{await index.UnloadAsync();if(runtimePrefs.MemorySaving){await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();}},archiveId))StatusText.Text+=UiText.T(" · History unavailable");}
        catch(Exception){StatusText.Text=UiText.T("Local voice unavailable. Verify the offline voice package or playback device.");}
        finally{speakingField=null;RefreshVoiceOutput();if(runtimePrefs.MemorySaving&&ModelsLoaded)await ReleaseModelsAsync(false);}
    }
    private async void SpeakSource(object sender,RoutedEventArgs e)=>await PlayVoice(SourceText.Text,OriginalLanguage,field:"source");
    private async void SpeakResult(object sender,RoutedEventArgs e){if(finalText!=null)await PlayVoice(finalText,finalLanguage,finalSpeechHistoryId);}
    private async void PlayOriginalAudio(object sender,RoutedEventArgs e)
    {
        if(active!=null||closing||originalAudio is not {} samples)return;
        if(voiceOutput.Playing){if(speakingField=="recording")voiceOutput.Stop();return;}
        try{if(active!=null||closing||!ReferenceEquals(samples,originalAudio))return;speakingField="recording";await voiceOutput.ToggleOriginal(samples);}
        catch(Exception){StatusText.Text=UiText.T("Original recording playback unavailable.");}
        finally{speakingField=null;RefreshVoiceOutput();}
    }
    private void ToggleOriginal(object sender,RoutedEventArgs e){originalExpanded=!originalExpanded;RefreshWorkspace();}
    private void RefreshWorkspace(){
        bool hasText=!string.IsNullOrEmpty(SourceText.Text)||!string.IsNullOrEmpty(ResultText.Text)||voiceMode&&originalAudio!=null;
        Grid.SetRow(SourceCard,voiceMode?2:0);Grid.SetColumn(SourceCard,0);
        Grid.SetRow(ResultCard,0);Grid.SetColumn(ResultCard,voiceMode?0:2);
        CardTopRow.Height=new GridLength(1,GridUnitType.Star);CardGapRow.Height=new GridLength(voiceMode?16:0);
        CardBottomRow.Height=voiceMode?(originalExpanded?new GridLength(1,GridUnitType.Star):GridLength.Auto):new GridLength(0);
        CardLeftColumn.Width=new GridLength(1,GridUnitType.Star);CardGapColumn.Width=new GridLength(voiceMode?0:16);CardRightColumn.Width=voiceMode?new GridLength(0):new GridLength(1,GridUnitType.Star);
        OriginalDisclosure.Visibility=voiceMode?Visibility.Visible:Visibility.Collapsed;SourceLabel.Visibility=voiceMode?Visibility.Collapsed:Visibility.Visible;
        OriginalLabel.Text=UiText.T("Original")+" · "+SourceLabel.Text;OriginalChevron.Kind=originalExpanded?"Chevron":"Next";
        SourceEditor.Visibility=!voiceMode||originalExpanded?Visibility.Visible:Visibility.Collapsed;
        SourceText.IsReadOnly=voiceMode||imageMode||active!=null;
        TextCards.Visibility=!imageMode&&(!voiceMode||hasText)?Visibility.Visible:Visibility.Collapsed;
        bool pendingImage=imageMode&&imageDirectionRetry!=null;
        InlineImageHost.Visibility=imageMode&&inlineImage!=null&&!pendingImage?Visibility.Visible:Visibility.Collapsed;
        ImageEmptyWorkspace.Visibility=imageMode&&(inlineImage==null||pendingImage)?Visibility.Visible:Visibility.Collapsed;
        PendingImageDisplay.Visibility=pendingImage?Visibility.Visible:Visibility.Collapsed;
        ImageEmptyHint.Visibility=pendingImage?Visibility.Collapsed:Visibility.Visible;
        VoiceWorkspace.Visibility=voiceMode?Visibility.Visible:Visibility.Collapsed;
        ImageContainer.Visibility=ImageWorkspace.Visibility=imageMode?Visibility.Visible:Visibility.Collapsed;
        ImageReadingOrderBox.Visibility=imageMode&&imageAccess==TranslationAccess.Offline?Visibility.Visible:Visibility.Collapsed;
        VoiceWorkspace.VerticalAlignment=hasText?VerticalAlignment.Bottom:VerticalAlignment.Center;
        ImageWorkspace.VerticalAlignment=VerticalAlignment.Top;
        TextCards.Margin=hasText&&(voiceMode||imageMode)?new Thickness(0,0,0,100):new Thickness(0);
        RefreshVoiceOutput();
        ImagePreviewButton.Visibility=Visibility.Collapsed;ImagePreviewButton.IsEnabled=false;ClearImageButton.Visibility=imageMode&&(inlineImage!=null||pendingImage)?Visibility.Visible:Visibility.Collapsed;ClearImageButton.IsEnabled=active==null;
        SourceShareButton.Visibility=NativeShare.Available&&!voiceMode?Visibility.Visible:Visibility.Collapsed;ResultShareButton.Visibility=NativeShare.Available?Visibility.Visible:Visibility.Collapsed;
        SourceShareButton.IsEnabled=NativeShare.Available&&active==null&&!string.IsNullOrWhiteSpace(SourceText.Text);
        ResultShareButton.IsEnabled=NativeShare.Available&&active==null&&finalText!=null;
    }
    private void ShowReader(string text,string title){
        if(string.IsNullOrWhiteSpace(text))return;
        var reader=new Window{Owner=this,Title=title,Width=Math.Min(720,ActualWidth-24),Height=Math.Min(540,ActualHeight-24),
            Background=System.Windows.Media.Brushes.Black,Foreground=System.Windows.Media.Brushes.White,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            WindowStyle=WindowStyle.None,ResizeMode=ResizeMode.NoResize,ShowInTaskbar=false,FontFamily=(System.Windows.Media.FontFamily)FindResource("KatFont")};
        var dock=new DockPanel{Margin=new Thickness(16)};var header=new DockPanel{Margin=new Thickness(0,0,0,12)};
        var close=new Button{Content=KatIcon.Create("Close",21),Style=(Style)FindResource("IconAction"),Width=32,Height=32};
        System.Windows.Automation.AutomationProperties.SetName(close,UiText.T("Close"));System.Windows.Automation.AutomationProperties.SetAutomationId(close,"ReaderClose");close.Click+=(_,_)=>reader.Close();DockPanel.SetDock(close,Dock.Right);header.Children.Add(close);
        header.Children.Add(new TextBlock{Text=UiText.T(title),FontSize=17,FontWeight=FontWeights.SemiBold,VerticalAlignment=VerticalAlignment.Center});
        DockPanel.SetDock(header,Dock.Top);dock.Children.Add(header);
        var editor=new TextBox{Text=text,IsReadOnly=true,TextWrapping=TextWrapping.Wrap,FontSize=22,BorderThickness=new Thickness(0),VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Padding=new Thickness(10)};
        System.Windows.Automation.AutomationProperties.SetAutomationId(editor,"ReaderText");dock.Children.Add(editor);
        reader.Content=new Border{Child=dock,CornerRadius=new CornerRadius(14),BorderBrush=new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(58,58,58)),BorderThickness=new Thickness(1),Background=new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(28,28,28))};
        reader.PreviewKeyDown+=(_,e)=>{if(e.Key==Key.Escape){e.Handled=true;reader.Close();}};reader.ShowDialog();
    }
    private void ExpandSource(object sender,RoutedEventArgs e){if(active==null)ShowReader(SourceText.Text,"Original");}
    private void ExpandResult(object sender,RoutedEventArgs e){if(active==null&&finalText!=null)ShowReader(finalText,"Translation");}
    private void PauseSpeech(object sender,RoutedEventArgs e)=>voiceOutput.PauseResume();
    private void SelectSpeechSpeed(double speed){
        if(!voiceOutput.CanSelectSpeed(speed)){StatusText.Text=UiText.T("Selected playback rate unavailable.");return;}
        if(!ChangeRuntime(runtimePrefs with{SpeechSpeed=speed}))StatusText.Text=UiText.T("Could not save setting.");
    }
    private void SetupSpeedControl(Button button)
    {
        var menu=new ContextMenu{PlacementTarget=button,Background=new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(32,32,32)),Foreground=System.Windows.Media.Brushes.White};
        button.ContextMenu=menu;
        bool held=false;
        var timer=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromMilliseconds(450)};
        timer.Tick+=(_,_)=>{timer.Stop();if(!button.IsMouseCaptured)return;held=true;button.ReleaseMouseCapture();menu.IsOpen=true;};
        menu.Opened+=(_,_)=>{
            menu.Items.Clear();
            foreach(double rate in new[]{2d,1.5,1.25,1d}){
                string label="×"+rate.ToString("0.##",System.Globalization.CultureInfo.CurrentCulture);
                var item=new MenuItem{Header=label,IsCheckable=true,IsChecked=runtimePrefs.SpeechSpeed==rate,IsEnabled=voiceOutput.CanSelectSpeed(rate)};
                System.Windows.Automation.AutomationProperties.SetAutomationId(item,"PlaybackRate."+rate.ToString("0.##",System.Globalization.CultureInfo.InvariantCulture));
                item.Click+=(_,_)=>SelectSpeechSpeed(rate);menu.Items.Add(item);
            }
        };
        button.PreviewMouseLeftButtonDown+=(_,_)=>{held=false;timer.Start();};
        button.PreviewMouseLeftButtonUp+=(_,e)=>{timer.Stop();if(held){e.Handled=true;held=false;}};
        button.LostMouseCapture+=(_,_)=>timer.Stop();
        button.Unloaded+=(_,_)=>{timer.Stop();menu.IsOpen=false;};
    }
    private void NextSpeechSpeed(){
        double[] rates=[1,1.25,1.5,2];int start=Array.IndexOf(rates,runtimePrefs.SpeechSpeed);
        for(int i=1;i<=rates.Length;i++){double rate=rates[(start+i+rates.Length)%rates.Length];if(voiceOutput.CanSelectSpeed(rate)){SelectSpeechSpeed(rate);return;}}
    }
    private void ScaleSource(object sender,RoutedEventArgs e)=>NextSpeechSpeed();
    private void ScaleResult(object sender,RoutedEventArgs e)=>NextSpeechSpeed();
    private void CopySource(object sender,RoutedEventArgs e){if(active==null&&!string.IsNullOrWhiteSpace(SourceText.Text))try{Clipboard.SetText(SourceText.Text);}catch(System.Runtime.InteropServices.COMException){StatusText.Text=UiText.T("Clipboard busy.");}}
    private void ShareSource(object sender,RoutedEventArgs e){if(active==null&&!NativeShare.Show(this,SourceText.Text))StatusText.Text=UiText.T("Windows sharing is unavailable. Use Copy instead.");}
    private void ShareResult(object sender,RoutedEventArgs e){if(active==null&&finalText!=null&&!NativeShare.Show(this,finalText))StatusText.Text=UiText.T("Windows sharing is unavailable. Use Copy instead.");}
    private void ClearResult(object sender,RoutedEventArgs e){if(active==null){if(speakingField!=null)voiceOutput.Stop();if(imageMode){imageResult=null;inlineImage?.CancelWork();inlineImage=null;InlineImageHost.Content=null;}finalText=null;finalSource=null;finalLanguage=null;finalSpeechHistoryId=null;ResultText.Clear();CopyButton.IsEnabled=false;UpdateLanguageLabels();}}
    internal bool HasSpeechRuntime=>hasSpeechRuntime;
    internal bool IsVoiceMode=>voiceMode;
    internal bool IsImageMode=>imageMode;
    internal bool IsTwoWay=>TextTwoWay.IsChecked==true&&TextTwoWay.Visibility==Visibility.Visible;
    private bool RequiresLocalTextOrImage(TranslationAccess access,bool approved,string source,string target){
        if(access==TranslationAccess.Online)return false;
        if(access==TranslationAccess.Offline||!RemotePair(source,target)||!approved)return true;
        try{return !plan.Connected;}catch(PlanException){return true;}
    }
    internal bool LocalTranslationRequired=>voiceMode?VoiceTranslationAccess.RequiresLocal(voiceAccess):
        RequiresLocalTextOrImage(imageMode?imageAccess:textAccess,imageMode?imageApproved:onlineApproved,CurrentSourceCode,CurrentTargetCode);
    internal string CurrentSourceCode=>(SourceLanguage.SelectedItem as Language)?.Code??"en";
    internal string CurrentTargetCode=>(TargetLanguage.SelectedItem as Language)?.Code??"ru";
    internal bool AccuratePreference=>accuratePreference;
    internal bool ApplySetupPair(string source,string target,bool accurate,bool preserveMode=false,bool modelChoiceChanged=false)
    {
        if(active!=null||closing||source==target)return false;
        var list=HasIndexRuntime?IndexLanguages.All:VoxPackage.Languages;
        if(list.All(x=>x.Code!=source)||list.All(x=>x.Code!=target))return false;
        var requested=modelChoiceChanged?(accurate?TranslationModelPreference.Index9B:TranslationModelPreference.VoxNexus):translationPreference;
        if(LocalTranslationRequired&&ResolveTranslation(source,target,requested) is not {Ready:true})return false;
        if(requested!=translationPreference&&!ChangeTranslationPreference(requested))return false;
        ChoosePair();
        if(!preserveMode){textAccess=TranslationAccess.Offline;SetMode(false);}
        SourceLanguage.SelectedItem=list.Single(x=>x.Code==source);
        TargetLanguage.SelectedItem=list.Single(x=>x.Code==target);
        UpdateAccess();StatusText.Text=UiText.T("Offline setup language pair applied.");return true;
    }
    internal bool HasOcrRuntime=>hasOcrRuntime;
    internal string CurrentStatus=>StatusText.Text;
    internal void ApplyDiagnostics(){
        DiagnosticsButton.Visibility=LocalHistory.Options.Diagnostics?Visibility.Visible:Visibility.Collapsed;
        EngineLabel.Visibility=LocalHistory.Options.Diagnostics?Visibility.Visible:Visibility.Collapsed;UpdateStatusPresentation();
    }
    internal void OpenModelImport(string mode){
        if(active!=null)return;
        if(mode=="index"){ImportIndex();return;}
        SetMode(mode=="voice",mode=="image");
        if(mode=="voice")_ = ImportSpeechModelCore("Whisper");
        else if(mode=="image")ImportOcrModel(this,new RoutedEventArgs());
        else ImportModel(this,new RoutedEventArgs());
    }
    internal void OpenOfflineVoiceSettings(string language)=>OpenPanel("Offline voices",language);
    private void OpenPanel(string page,string? voiceLanguage=null,QuickSetupRequest? quickSetup=null)
    {
        if(active!=null||quickWindow!=null||modal||preview!=null||closing)return;
        DesktopPanels panel;
        modal=true;
        try
        {
            if(page=="Quick setup"&&quickSetup==null&&!imageMode&&CurrentSourceCode=="auto")
                quickSetup=new("auto",CurrentTargetCode,voiceMode,UseAccurate,LocalTranslationRequired);
            panel=new DesktopPanels(this,page,voiceLanguage:voiceLanguage,quickSetup:quickSetup);
            panel.ShowDialog();
        }
        finally{modal=false;}
        // Let ShowDialog return before requesting normal shutdown. The Direct
        // installer waits for the application mutex released by App.OnExit.
        if(panel.QuitForUpdate){Close();return;}
        UpdateAccuracy();RefreshVoiceOutput();
    }
    // Windows-native equivalent of the macOS app and Quick translation menus.
    // Menu selection never queries another app; Alt+1 remains the explicit
    // external selected-range gesture.
    private void RefreshAppMenu(object sender,RoutedEventArgs e)
    {
        bool available=CanTrayAct;
        MenuAbout.IsEnabled=MenuSettings.IsEnabled=MenuUpdates.IsEnabled=MenuModelsFolder.IsEnabled=available;
        MenuOpenText.IsEnabled=available&&!voiceOutput.Playing;
        MenuHide.IsEnabled=available&&TrayAvailable&&!voiceOutput.Playing&&recording==null;
        MenuQuickInput.IsEnabled=available;
        MenuTranslateSelection.IsEnabled=available&&lastKatTextBox?.IsVisible==true&&lastKatTextBox.SelectionLength is >0 and <=100_000;
        MenuTranslateRegion.IsEnabled=available&&RegionShortcutAvailable;
        MenuTranslateRegion.InputGestureText=regionHotkey?.Registered==true?hotkeys.Region?.ToString():"";
        MenuTranslateSelection.InputGestureText=quickHotkey?.Registered==true?hotkeys.Quick?.ToString():"";
    }
    private void MenuOpenAbout(object sender,RoutedEventArgs e)=>OpenPanel("About");
    private void MenuOpenModelsFolder(object sender,RoutedEventArgs e)
    {
        if(!CanTrayAct)return;
        try{
            string folder=Path.Combine(VoxPackage.StorageRoot,"models");Directory.CreateDirectory(folder);
            // Open only the fixed app-owned models directory, not arbitrary input.
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(folder){UseShellExecute=true})?.Dispose();
        }catch(Exception ex) when(ex is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or InvalidOperationException)
        {StatusText.Text=UiText.T("Could not open models folder.");}
    }
    private void MenuOpenTextFile(object sender,RoutedEventArgs e)
    {
        if(!CanTrayAct||voiceOutput.Playing)return;
        var picker=new OpenFileDialog{Filter="UTF-8 text (*.txt)|*.txt",CheckFileExists=true,Multiselect=false};
        if(picker.ShowDialog(this)!=true)return;
        try{ReceiveInbound(InboundText.ReadFile(picker.FileName));}
        catch(Exception){StatusText.Text=UiText.T("Open a nonempty local UTF-8 text file up to 100,000 characters.");}
    }
    internal bool ReceiveAction(InboundRequest request)
    {
        if(request.Kind==InboundKind.Activate)return ReceiveInbound(null);
        if(request.Kind==InboundKind.OpenText)return request.Text!=null&&ReceiveInbound(request.Text);
        if(request.Kind is InboundKind.QuickInput or InboundKind.QuickText){
            if(closing)return false;
            if(quickWindow!=null){quickWindow.Activate();return request.Kind==InboundKind.QuickInput;}
            if(!CanTrayAct||voiceOutput.Playing||recording!=null||
                request.Kind==InboundKind.QuickText&&request.Text==null)return false;
            // Explicit local launch action. Unlike a selected-range shortcut,
            // this pre-fills for review and never starts translation/copying.
            OpenQuick(request.Kind==InboundKind.QuickText?request.Text:null,true);
            return true;
        }
        if(!CanTrayAct||voiceOutput.Playing||recording!=null)return false;
        ShowKatWindow();
        if(request.Kind==InboundKind.ReverseLanguages)
        {
            if(SourceLanguage.SelectedItem is not Language src||src.Code=="auto"||TargetLanguage.SelectedItem is not Language target)return false;
            SwapLanguages(this,new RoutedEventArgs());return true;
        }
        // The local action can request the currently visible completed
        // text/voice result only, never inspect history or start sound itself.
        if(request.Kind!=InboundKind.SpeakCurrentResult||imageMode||
            string.IsNullOrWhiteSpace(finalText)||!SpeechService.ReadyFor(finalLanguage??""))return false;
        string text=finalText;string language=finalLanguage!;modal=true;
        Dispatcher.BeginInvoke((Action)(async()=>{
            bool approved=false;
            try{
                if(!closing)approved=KatDialog.Show(this,UiText.T("Speak the current completed translation?"),UiText.T("Offline voices"),MessageBoxButton.YesNo)==MessageBoxResult.Yes;
            }finally{modal=false;}
            if(approved&&CanTrayAct&&!voiceOutput.Playing&&finalText==text&&finalLanguage==language)
                await PlayVoice(text,language,finalSpeechHistoryId);
        }));
        return true;
    }
    internal bool ReceiveInbound(string? text)
    {
        if(closing)return false;
        if(text==null){ShowKatWindow();return true;}
        if(!CanTrayAct||voiceOutput.Playing||recording!=null)
        {
            ShowKatWindow();StatusText.Text=UiText.T("Kat is busy. Try again after the current translation.");return false;
        }
        // Confirm replacing the Text workspace, even if currently in Voice/Image.
        modal=true;ShowKatWindow();
        Dispatcher.BeginInvoke((Action)(()=>{
            try{
                if(closing)return;
                string oldSource=ModeKey==1?SourceText.Text:modeStates.GetValueOrDefault(1)?.Source??"";
                string oldResult=ModeKey==1?ResultText.Text:modeStates.GetValueOrDefault(1)?.Result??"";
                if(oldSource!=text&&(!string.IsNullOrEmpty(oldSource)||!string.IsNullOrEmpty(oldResult))&&
                    KatDialog.Show(this,UiText.T("Replace the current text draft and result with the opened text?"),UiText.T("Open text file…"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)
                    return;
                SetMode(false);
                if(SourceText.Text!=text){ClearResult(this,new RoutedEventArgs());SourceText.Text=text;}
                SourceText.Focus();RefreshVoiceOutput();RefreshWorkspace();
                StatusText.Text=UiText.T("Text opened. Review it and press Translate.");
            }finally{modal=false;}
        }));
        return true;
    }
    private void MenuHideKat(object sender,RoutedEventArgs e)
    {
        if(CanTrayAct&&TrayAvailable&&!voiceOutput.Playing&&recording==null)Hide();
    }
    private void MenuQuitKat(object sender,RoutedEventArgs e)=>Close();
    private void MenuTranslateKatSelection(object sender,RoutedEventArgs e)
    {
        if(!CanTrayAct||lastKatTextBox?.IsVisible!=true)return;
        string selected=lastKatTextBox.SelectedText;
        if(selected.Length is <1 or >100_000||string.IsNullOrWhiteSpace(selected)||selected.Contains('\0'))return;
        // Quick popup uses its explicit saved language/direction choices,
        // like the external shortcut. Only this confirmed Kat selection.
        OpenQuick(selected);
    }
    private void OpenSettings(object sender,RoutedEventArgs e)=>OpenPanel("Settings");
    private void OpenHistory(object sender,RoutedEventArgs e)=>OpenPanel("History");
    private void OpenDiagnostics(object sender,RoutedEventArgs e)=>OpenPanel("Diagnostics");
    internal bool CanTrayAct=>!closing&&!modal&&preview==null&&active==null&&quickWindow==null&&!capturingQuickSelection;
    internal void ShowKatWindow(){if(closing)return;if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;Show();Activate();}
    internal void TrayQuick(){if(CanTrayAct)OpenQuick(null);}
    internal void TrayRegion(){if(CanTrayAct)CaptureRegion();}
    internal void TraySettings(){if(CanTrayAct){ShowKatWindow();OpenPanel("Settings");}}
    internal bool TrayAvailable=>tray?.Added==true;
    internal bool ChangeTray(bool enabled)
    {
        if(VoxPackage.IsolatedPackageFixture)return !enabled;
        if(enabled&&tray?.Added==true)return true;
        TrayIntegration? candidate=enabled?new TrayIntegration(this):null;
        if(enabled&&candidate?.Added!=true){candidate?.Dispose();return false;}
        try{TrayIntegration.Save(enabled);}
        catch(IOException){candidate?.Dispose();return false;}catch(UnauthorizedAccessException){candidate?.Dispose();return false;}
        tray?.Dispose();tray=candidate;return true;
    }


    private void Busy(bool busy)
    {
        if(busy)voiceOutput.Stop();RefreshVoiceOutput();
        TranslateButton.IsEnabled = !busy;
        TranslateButton.Visibility=!busy&&!voiceMode&&!imageMode?Visibility.Visible:Visibility.Collapsed;CancelButton.Visibility=busy?Visibility.Visible:Visibility.Collapsed;
        VoiceModeButton.IsEnabled = !busy && hasSpeechRuntime;
        TextModeButton.IsEnabled = !busy;
        ImageModeButton.IsEnabled = !busy && hasOcrRuntime;
        OcrModelButton.IsEnabled = ImportImageButton.IsEnabled = PasteImageButton.IsEnabled = !busy;
        RegionButton.IsEnabled = !busy && RegionCandidateEnabled;
        ImageReadingOrderBox.IsEnabled=!busy;
        SpeechModelButton.IsEnabled = ImportAudioButton.IsEnabled = !busy;
        RecordButton.IsEnabled = !busy || recording is not null;
        ModelButton.IsEnabled = SettingsButton.IsEnabled = HistoryButton.IsEnabled = DiagnosticsButton.IsEnabled = !busy;
        QuickInputButton.IsEnabled = !busy;
        UpdateDirection();UpdateAccess();
        SourceLanguage.IsEnabled = !busy;
        TargetLanguage.IsEnabled = !busy;
        SourceText.IsReadOnly = busy||voiceMode||imageMode;
        CancelButton.IsEnabled = busy;
        ResultText.IsHitTestVisible = !busy;
        ResultText.Focusable = !busy;
        CopyButton.IsEnabled = !busy && finalText != null;SourceShareButton.IsEnabled=!busy&&NativeShare.Available&&!string.IsNullOrWhiteSpace(SourceText.Text);ResultShareButton.IsEnabled=!busy&&NativeShare.Available&&finalText!=null;
    }

    private void SwapLanguages(object sender, RoutedEventArgs e)
    {
        var from = SourceLanguage.SelectedItem;
        if((from as Language)?.Code=="auto")return;
        ChoosePair();ClearDirectionRetry();TextTwoWay.IsChecked=false;SourceLanguage.SelectedItem = TargetLanguage.SelectedItem;
        TargetLanguage.SelectedItem = from;
    }

    private async void ImportModel(object sender, RoutedEventArgs e)
    {
        if (active != null || quickWindow != null || capturingQuickSelection) return;
        var picker = new OpenFileDialog { Filter = "VoxNexus model (*.gguf)|*.gguf", CheckFileExists = true, Multiselect = false };
        if (picker.ShowDialog(this) != true) return;
        var token = new CancellationTokenSource();
        active = token;
        Busy(true);
        StatusText.Text = UiText.T("Checking model size and SHA-256…");
        try {
            await UnloadVoxAsync();
            token.Token.ThrowIfCancellationRequested();
            await VoxPackage.ImportAsync(picker.FileName, VoxPackage.InstalledPath, token.Token);
            StatusText.Text = UiText.T("Offline model verified. Ready to translate.");
        } catch (OperationCanceledException) { StatusText.Text = UiText.T("Model import cancelled."); }
        catch (Exception) { StatusText.Text = UiText.T("Model import failed: use the exact Kat VoxNexus Q4_0 package."); }
        finally { Finish(token); }
    }

    private static (long bytes,DateTime modified)? VoxStamp()
    {
        try{var file=new FileInfo(VoxPackage.InstalledPath);return file.Exists&&!file.Attributes.HasFlag(FileAttributes.ReparsePoint)?(file.Length,file.LastWriteTimeUtc):null;}
        catch(IOException){return null;}catch(UnauthorizedAccessException){return null;}
    }
    private async Task LoadVerifiedVoxCore(CancellationToken token)
    {
        var stamp=VoxStamp();
        try{await voxLoader(engine,token);invalidVox=null;}
        catch(InvalidDataException){invalidVox=stamp;throw;}
    }
    private async Task LoadVerifiedVox(CancellationToken token)
    {
        // First use joins an existing speculative load instead of starting
        // another verification/native allocation. User cancellation is not
        // coupled to the idle warmup; its own wait cancels promptly.
        var existing=warmVoxTask;
        if(existing!=null)await existing.WaitAsync(token);
        token.ThrowIfCancellationRequested();
        if(!engine.IsLoaded)await LoadVerifiedVoxCore(token);
    }
    private void CancelVoxWarmup()=>warmVoxCancellation?.Cancel();
    private async Task UnloadVoxAsync()
    {
        var existing=warmVoxTask;CancelVoxWarmup();
        if(existing!=null)await existing;
        await engine.UnloadAsync();
    }
    private void OfferSetupForSelection(){
        // Only a deliberate pick, not startup, UI binding, swap or restoring
        // saved preferences. Do not interrupt an active operation/modal.
        if(active!=null||closing||modal||quickWindow!=null||preview!=null||capturingQuickSelection||!IsActive)return;
        if(CurrentSourceCode=="auto"){
            if(voiceMode){
                if(!RecognitionRoute.SupportsAutomaticLanguage(runtimePrefs.Recognition))StatusText.Text=UiText.T(AutoLanguageNeedsCompatible);
                else if(!RecognitionRoute.ReadyAutomaticLanguage(runtimePrefs.Recognition,recognizer))StatusText.Text=UiText.T(AutoLanguageNeedsPackage);
                else StatusText.Text="";
            }
            return;
        }
        if(CurrentSourceCode==CurrentTargetCode)return;
        bool missing=voiceMode?(LocalTranslationRequired&&CurrentTranslation is not {Ready:true}||
            RecognitionRoute.Supports(runtimePrefs.Recognition,CurrentSourceCode)&&!RecognitionRoute.Ready(runtimePrefs.Recognition,CurrentSourceCode,recognizer,tinyRecognizer,nemoRecognizer)):
            imageMode?(OcrPackages.ForLanguage(CurrentSourceCode) is {} ocr&&(!File.Exists(ocr.Path)||!File.Exists(OcrPackages.Detector.Path))||
                LocalTranslationRequired&&CurrentTranslation is not {Ready:true}):
            LocalTranslationRequired&&CurrentTranslation is not {Ready:true};
        if(missing)OpenPanel("Quick setup");
    }
    private async void TranslateClicked(object sender,RoutedEventArgs e)=>await RunTranslation();
    internal void StartAutomaticPreparation()
    {
        // Do not eager-load the large Index model or start a benchmark.
        // Every installed route is still acquired on the first explicit use.
        // Compact Vox can warm behind a fully responsive main window.
        if(!runtimePrefs.AutomaticModelLoad||runtimePrefs.MemorySaving||!LocalTranslationRequired||!IsVisible||
            WindowState==WindowState.Minimized||active!=null||closing||quickWindow!=null||preview!=null||modal||
            capturingQuickSelection||recording!=null||voiceOutput.Playing||CurrentTranslation is not {Ready:true,Backend:TranslationBackend.VoxNexus}||
            engine.IsLoaded||index.IsLoaded||IsVoxWarming)return;
        var token=new CancellationTokenSource();warmVoxCancellation=token;lastModelUse=DateTime.UtcNow;
        warmVoxTask=WarmVox(token);
    }
    private async Task WarmVox(CancellationTokenSource token)
    {
        try{await LoadVerifiedVoxCore(token.Token);}
        catch(OperationCanceledException){}
        catch(Exception){} // Explicit use reports a real load/verification error.
        finally{
            if(ReferenceEquals(warmVoxCancellation,token))warmVoxCancellation=null;
            token.Dispose();lastModelUse=DateTime.UtcNow;
            if(closing)_=Dispatcher.BeginInvoke((Action)Close);
        }
    }

    private async Task RunTranslation()
    {
        if(active!=null||quickWindow!=null||capturingQuickSelection||voiceMode||imageMode)return;
        if(SourceLanguage.SelectedItem is not Language selectedSource||TargetLanguage.SelectedItem is not Language selectedTarget||string.IsNullOrWhiteSpace(SourceText.Text))
        {StatusText.Text=UiText.T("Choose both languages and enter text.");return;}
        string original=SourceText.Text;var previous=finalText;bool committed=false;string? previousLanguage=finalLanguage;Guid? previousSpeechId=finalSpeechHistoryId;
        bool automatic=selectedSource.Code=="auto";
        bool twoWay=TextTwoWay.IsChecked==true&&TextTwoWay.IsEnabled;
        bool useIndex=false,passthrough=false,needsSetup=false;
        TranslationTextProbe probe=default;
        var source=selectedSource;var target=selectedTarget;
        var access=textAccess==TranslationAccess.Automatic&&!CurrentRemotePair?TranslationAccess.Offline:textAccess;var trace=new PipelineTrace();int ticket=++generation;var timer=System.Diagnostics.Stopwatch.StartNew();
        var token=new CancellationTokenSource();active=token;Busy(true);
        ResultText.Clear();ResultLabel.Text=UiText.T("Draft translation");PlanTextResult? online=null;bool fellBack=false;int previewVersion=0;
        void Draft(string? draft,int version)=>Dispatcher.BeginInvoke((Action)(()=>{
            if(generation==ticket&&active==token&&!token.IsCancellationRequested&&version==previewVersion){if(!string.IsNullOrWhiteSpace(draft))trace.FirstOutput();if(!useIndex||runtimePrefs.IndexPartials)ResultText.Text=draft??"";}
        }));
        async Task ResolveLocal(bool allowAutomatic,CancellationToken cancel)
        {
            source=selectedSource;target=selectedTarget;
            if(twoWay||(allowAutomatic&&automatic))
            {
                StatusText.Text=UiText.T("Detecting language locally…");
                var detected=probe.LocalSource;
                if(twoWay){
                    using var detection=trace.Measure("Language detection");
                    detected=await TextLanguageDetector.DetectAsync(original,cancel,HasIndexRuntime);
                }
                if(detected==null||(twoWay&&detected.Code!=source.Code&&detected.Code!=target.Code))
                    throw new InvalidDataException("Cannot confidently detect a supported source. Choose the source language manually.");
                if(automatic)source=detected;
                else if(detected.Code==target.Code)(source,target)=(target,source);
                SourceLabel.Text=source.Code;ResultLabel.Text=UiText.T("Draft · ")+target.Code;
            }
        }
        async Task<string> Offline(CancellationToken cancel)
        {
            if(probe.Passthrough){
                cancel.ThrowIfCancellationRequested();
                source=probe.LocalSource??selectedSource;
                passthrough=true;return original;
            }
            await ResolveLocal(true,cancel);
            var actual=ResolveTranslation(source.Code,target.Code);
            if(actual is not {Ready:true}){
                needsSetup=true;useIndex=actual?.Backend==TranslationBackend.Index9B;
                throw new PlanException(PlanProblem.NoLocalModel);
            }
            useIndex=actual.Value.Backend==TranslationBackend.Index9B;
            if(useIndex)
            {
                using(trace.Measure("Model preparation")){await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();
                StatusText.Text=UiText.T("Preparing verified Index9B…");await indexLoader(index,cancel);}
                StatusText.Text=UiText.T("Translating with Index9B locally…");
                int indexVersion=++previewVersion;using var indexInference=trace.Measure("Local translation");return await index.TranslateAsync(original,source.Code,target.Code,d=>Draft(d,indexVersion),cancel);
            }
            if(!File.Exists(VoxPackage.InstalledPath))throw new PlanException(PlanProblem.NoLocalModel);
            using(trace.Measure("Model preparation")){await index.UnloadAsync();
            StatusText.Text=UiText.T("Preparing local model…");await LoadVerifiedVox(cancel);}
            StatusText.Text=fellBack?UiText.T("Online unavailable · translating offline…"):UiText.T("Translating on this device…");
            int version=++previewVersion;using var inference=trace.Measure("Local translation");return await engine.TranslateAsync(original,source.Code,target.Code,d=>Draft(d,version),cancel);
        }
        async Task<string> Online(CancellationToken cancel)
        {
            if(!plan.Connected)throw new PlanException(PlanProblem.SignedOut);
            await ResolveLocal(false,cancel);
            if(!RemotePair(source.Code,target.Code))throw new PlanException(PlanProblem.Unavailable);
            // The local Index preview preference must not hide online drafts.
            useIndex=false;
            StatusText.Text=UiText.T("Translating with ChatGPT…");
            int version=++previewVersion;using var network=trace.Measure("Online request");online=await plan.TranslateTextAsync(original,source,target,d=>Draft(d,version),cancel);
            source=VoxPackage.Languages.Single(l=>l.Code==online.Language);
            return online.Translation;
        }
        try
        {
            token.Token.ThrowIfCancellationRequested();
            bool detecting=automatic&&access!=TranslationAccess.Online;
            if(detecting)StatusText.Text=UiText.T("Detecting language locally…");
            using(detecting?trace.Measure("Language detection"):null)
                probe=await TranslationModelRouting.ProbeTextAsync(original,selectedSource,selectedTarget,access,HasIndexRuntime,token.Token,twoWay);
            var route=await PlanRouting.TextAsync(probe.Access,onlineApproved,Online,Offline,()=>{previewVersion++;trace.ResetFirst();fellBack=true;online=null;ResultText.Clear();StatusText.Text=UiText.T("ChatGPT unavailable · verified offline fallback…");},token.Token);
            token.Token.ThrowIfCancellationRequested();finalText=route.result;finalLanguage=target.Code;ResultText.Text=route.result;
            SourceLabel.Text=LanguageCode(source.Code);ResultLabel.Text=LanguageCode(target.Code);
            if(route.online&&online!=null)
                StatusText.Text=UiText.T("Translation: ")+$"{timer.Elapsed.TotalSeconds:F2} s · "+UiText.T("Online")+" · "+online.Model+(online.Low?" · fast":"")+$" · first {online.FirstTextSeconds:F2} s";
            else StatusText.Text=UiText.T("Translation: ")+$"{timer.Elapsed.TotalSeconds:F2} s · "+UiText.T("Offline")+(useIndex?" · Index9B "+index.ActiveBackend:"")+(fellBack?UiText.T(" · Auto fallback"):"")+(automatic||twoWay?" · "+source.Code+" → "+target.Code:"");
            RememberPipeline(trace.Complete("Text",route.online&&online!=null?"ChatGPT · "+online.Model:passthrough?source.Code+" → "+target.Code:useIndex?"Index9B · "+index.ActiveBackend:"VoxNexus",fellBack,original,route.result));
            ++previewVersion;CancelButton.IsEnabled=false;
            var history=await LocalHistory.Store.RecordTextAsync(source.Code,target.Code,original,route.result);
            finalSpeechHistoryId=history.id;
            if(!history.saved)StatusText.Text+=UiText.T(" · History unavailable");
            finalSource=new(source.Code,selectedSource.Code,selectedTarget.Code);
            committed=true;
        }
        catch(OperationCanceledException){finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;ResultText.Text=previous??"";ResultLabel.Text=UiText.T("Translation");StatusText.Text=UiText.T("Translation cancelled.");}
        catch(IndexInitializationException e){finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;ResultText.Text=previous??"";ResultLabel.Text=UiText.T("Translation");StatusText.Text=UiText.IndexReason(e.Message);}
        catch(PlanException e){finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;ResultText.Text=previous??"";ResultLabel.Text=UiText.T("Translation");StatusText.Text=UiText.T(e.Message);}
        catch(InvalidDataException e) when(e.Message.StartsWith("Cannot confidently",StringComparison.Ordinal)||e.Message.StartsWith("Index requires",StringComparison.Ordinal)){finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;ResultText.Text=previous??"";ResultLabel.Text=UiText.T("Translation");StatusText.Text=UiText.T(e.Message);}
        catch(Exception){finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;ResultText.Text=previous??"";ResultLabel.Text=UiText.T("Translation");StatusText.Text=UiText.T("Translation failed. Nothing partial was saved. Check models, languages and runtime.");if(invalidVox!=null&&invalidVox==VoxStamp())_=Dispatcher.BeginInvoke((Action)(()=>OpenPanel("Quick setup")));}
        finally{Finish(token);if(!closing)UpdateLanguageLabels();}
        if(!closing&&needsSetup)OpenPanel("Quick setup",quickSetup:automatic||fellBack?new(source.Code,target.Code,false,useIndex,true):null);
        if(!closing&&voiceOutput.Automatic&&committed&&finalText!=null&&SpeechService.ReadyFor(finalLanguage??""))await PlayVoice(finalText,finalLanguage,finalSpeechHistoryId);
        if(runtimePrefs.MemorySaving&&ModelsLoaded)await ReleaseModelsAsync(false);
    }

    private void VoiceMode(object sender, RoutedEventArgs e) => SetMode(true);
    private void TextMode(object sender, RoutedEventArgs e) => SetMode(false);
    private void ImageMode(object sender, RoutedEventArgs e) => SetMode(false,true);
    private void SetMode(bool voice,bool image=false)
    {
        if (active is not null || quickWindow is not null || (voice && !hasSpeechRuntime) || (image && !hasOcrRuntime)) return;
        int old=ModeKey,next=voice?0:image?2:1;
        ResultSource? restore=null;
        if(old!=next){
            voiceOutput.Stop();
            ClearDirectionRetry();modeStates[old]=new(SourceText.Text,ResultText.Text,finalText,finalSource,finalLanguage,finalSpeechHistoryId);
            if(next==2&&!pairChosen&&TextLanguageDetector.Available&&SourceLanguage.SelectedItem is Language from&&TargetLanguage.SelectedItem is Language to)
                beforeImage=(from,to);
            voiceMode=voice;imageMode=image;

            var state=modeStates.GetValueOrDefault(next);
            // Restoring another workspace is not an edit of the previous one.
            finalText=null;finalSource=null;
            SourceText.Text=state?.Source??"";ResultText.Text=state?.Result??"";
            finalText=state?.Final;restore=state?.SourceInfo;finalLanguage=state?.FinalLanguage;finalSpeechHistoryId=state?.SpeechHistoryId;
        }else{voiceMode=voice;imageMode=image;}
        CopyButton.IsEnabled=finalText!=null;UpdateDirection();UpdateAccess();
        ApplyLanguageScope();
        if(next==2&&old!=2&&beforeImage!=null){
            SourceLanguage.SelectedItem=TextLanguageDetector.Automatic;
            TargetLanguage.SelectedItem=ImageTargetForCapture;
        }
        if(next!=2&&old==2&&beforeImage is {} prior){
            beforeImage=null;SourceLanguage.SelectedItem=prior.Source;TargetLanguage.SelectedItem=prior.Target;
        }
        // Selection changes during mode restoration are not new requests.
        // Set the pair before attaching the saved result to the selectors.
        if(restore!=null){
            if(next==1&&SourceLanguage.ItemsSource.FirstOrDefault(l=>l.Code==restore.SelectedSource) is {} from&&
                TargetLanguage.ItemsSource.FirstOrDefault(l=>l.Code==restore.SelectedTarget) is {} to){
                SourceLanguage.SelectedItem=from;
                TargetLanguage.SelectedItem=to;
            }
            finalSource=restore;
        }
        UpdateLanguageLabels();RefreshWorkspace();
        var accent = (System.Windows.Media.Brush)FindResource("Accent");
        var dark = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(20,23,13));
        foreach(var b in new[]{VoiceModeButton,TextModeButton,ImageModeButton}) {
            b.Background=new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(20,20,20));
            b.Foreground=System.Windows.Media.Brushes.White;
        }
        var chosen=voice?VoiceModeButton:image?ImageModeButton:TextModeButton;
        chosen.Background=accent;chosen.Foreground=dark;
        ModelButton.Visibility=QuickInputButton.Visibility=SpeechModelButton.Visibility=OcrModelButton.Visibility=Visibility.Collapsed;
        ImportAudioButton.Visibility=RecordButton.Visibility=voice?Visibility.Visible:Visibility.Collapsed;
        ImportImageButton.Visibility=PasteImageButton.Visibility=image?Visibility.Visible:Visibility.Collapsed;
        RegionButton.Visibility=image&&RegionCandidateEnabled?Visibility.Visible:Visibility.Collapsed;
        TranslateButton.Visibility = voice||image ? Visibility.Collapsed : Visibility.Visible;
        UpdateAccuracy();
        StatusText.Text=voice?"":image?ImageAccessStatus:textAccess==TranslationAccess.Offline?UiText.T("Offline text translation."):textAccess==TranslationAccess.Automatic?UiText.T("Auto · ChatGPT when authorized; verified offline fallback."):UiText.T("Online text translation · ChatGPT");
        ApplyRuntimePreferences();UpdateCounts();RefreshPrimaryAction();UpdateStatusPresentation();
    }
    private string ImageAccessStatus=>imageAccess switch{
        TranslationAccess.Automatic=>UiText.T("Auto Image · local OCR, ChatGPT text when authorized; verified offline fallback."),
        TranslationAccess.Online=>UiText.T("Online Image · local OCR; recognized text only goes to ChatGPT."),
        _=>UiText.T("Choose an image. Processing stays local.")};
    private string OcrEngineLabel(bool accurate)=>"PP-OCRv5 · "+(CurrentSourceCode=="auto"?UiText.T("Auto"):OcrPackages.ForLanguage(CurrentSourceCode)?.Id["ppocr-v5-".Length..]??UiText.T("Unsupported OCR source"))+" · "+(imageAccess==TranslationAccess.Online?"ChatGPT":(imageAccess==TranslationAccess.Automatic?"ChatGPT / ":"")+(accurate?"Index-Translate 9B":"VoxNexus")+" · CPU");
    private async void ImportOcrModel(object sender,RoutedEventArgs e)
    {
        if(!imageMode||active is not null||quickWindow is not null||capturingQuickSelection)return;
        var picker=new OpenFileDialog{Filter="Kat OCR models (*.onnx)|*.onnx",CheckFileExists=true,Multiselect=false};
        if(picker.ShowDialog(this)!=true)return;
        var token=new CancellationTokenSource();active=token;Busy(true);
        StatusText.Text=UiText.T("Checking OCR model size and SHA-256…");
        try {
            var model=OcrPackages.FromSize(new FileInfo(picker.FileName).Length);
            await model.ImportAsync(picker.FileName,token.Token);
            StatusText.Text=UiText.T("OCR model verified · ")+model.Id;
        }catch(OperationCanceledException){StatusText.Text=UiText.T("OCR model import cancelled.");}
        catch(Exception){StatusText.Text=UiText.T("OCR model import failed: use an exact verified Kat detector or recognizer.");}
        finally{Finish(token);}
    }

    // A screen capture launched outside Image should not inherit the untouched
    // startup EN → RU pair. An explicit selection always takes precedence.
    internal Language? ImageSourceForCapture=>!pairChosen&&TextLanguageDetector.Available
        ?TextLanguageDetector.Automatic:SourceLanguage.SelectedItem as Language;
    internal Language? ImageTargetForCapture{
        get{
            if(!pairChosen&&TextLanguageDetector.Available){
                var primary=new SetupSelectionStore(VoxPackage.StorageRoot).Load()?.Primary??
                    SetupSelection.InitialPrimary(System.Globalization.CultureInfo.CurrentUICulture.Name,System.Globalization.CultureInfo.CurrentCulture.Name);
                if(TargetLanguage.ItemsSource.FirstOrDefault(l=>l.Code==primary) is {} target)return target;
            }
            return TargetLanguage.SelectedItem as Language;
        }
    }
    private bool ImageReady(out Language source,out Language target,bool region=false)
    {
        source=null!;target=null!;
        if(!hasOcrRuntime||active is not null||quickWindow is not null||preview!=null||capturingQuickSelection)return false;
        if((region?ImageSourceForCapture:SourceLanguage.SelectedItem as Language) is not Language from||
            (region?ImageTargetForCapture:TargetLanguage.SelectedItem as Language) is not Language to)return false;
        var rec=OcrPackages.ForLanguage(from.Code);
        bool auto=from.Code=="auto";
        if(auto?!TextLanguageDetector.Available:rec==null){
            StatusText.Text=UiText.T("Choose a supported OCR source language.");return false;
        }
        if(!File.Exists(OcrPackages.Detector.Path)||(auto?ImageLanguage.Installed(lastExplicitSource?.Code,to.Code).Count==0:!File.Exists(rec!.Path))){
            StatusText.Text=UiText.T("Required OCR models are missing. Open Quick setup.")+(auto?"":" · "+rec!.Id);
            if(imageMode&&IsActive)OpenPanel("Quick setup");return false;}
        if(!auto&&RequiresLocalTextOrImage(imageAccess,imageApproved,from.Code,to.Code))
        {
            try{var decision=ResolveTranslation(from.Code,to.Code);if(decision==null)throw new PlanException(PlanProblem.NoLocalModel);EnsureLocalImage(from,to,decision.Value.Backend==TranslationBackend.Index9B);}
            catch(IndexInitializationException e){StatusText.Text=UiText.IndexReason(e.Message);if(imageMode&&IsActive)OpenPanel("Quick setup");return false;}
            catch(PlanException e){StatusText.Text=UiText.T(e.Message);if(imageMode&&IsActive)OpenPanel("Quick setup");return false;}
        }
        if(imageAccess==TranslationAccess.Online){
            if(!imageApproved||!RemotePair(from.Code,to.Code)){StatusText.Text=UiText.T("Choose a supported online image language pair.");return false;}
            try{if(!plan.Connected){StatusText.Text=UiText.T("Sign in through ChatGPT.");return false;}}catch(PlanException e){StatusText.Text=UiText.T(e.Message);return false;}
        }
        source=from;target=to;return true;
    }

    private static void EnsureLocalImage(Language from,Language to,bool accurate)
    {
        if(accurate)
        {
            if(!IndexLanguages.Supports(from.Code)||!IndexLanguages.Supports(to.Code))throw new IndexInitializationException("Index requires a supported source and target language.");
            var state=IndexCapability.Status();
            if(!state.ready)throw new IndexInitializationException("Index requires a verified compatible model and benchmark. "+state.reason+" More accurate translation remains selected.");
        }
        else if(!VoxPackage.Supports(from.Code)||!VoxPackage.Supports(to.Code)||!File.Exists(VoxPackage.InstalledPath))throw new PlanException(PlanProblem.NoLocalModel);
    }

    private async void ImageReadingOrderChanged(object sender,SelectionChangedEventArgs e){
        if(updatingImageOrder||ImageReadingOrderBox.SelectedItem is not ComboBoxItem item||item.Tag is not OcrReadingOrder requested||requested==imageReadingOrder)return;
        void Restore(){
            updatingImageOrder=true;
            try{ImageReadingOrderBox.SelectedItem=ImageReadingOrderBox.Items.OfType<ComboBoxItem>().First(x=>(OcrReadingOrder)x.Tag==imageReadingOrder);}
            finally{updatingImageOrder=false;}
        }
        if(active!=null||closing||imageAccess!=TranslationAccess.Offline||inlineImage?.IsBusy==true){Restore();return;}
        // A fallback or an already correctly ordered table needs no new
        // translation. Keep edits, the rendered image and the existing entry.
        if(imageMode&&imageDirectionRetry==null&&inlineImage!=null&&imageResult is {} current&&
           SourceLanguage.SelectedItem is Language from&&TargetLanguage.SelectedItem is Language to&&
           current.UnchangedLayout(from.Code=="auto"&&finalSource?.SelectedSource=="auto"?current.Source:from.Code,to.Code,TextTwoWay.IsChecked==true&&TextTwoWay.IsEnabled,requested,out bool fallback)){
            imageReadingOrder=requested;
            inlineImage.ReadingOrderFallback=fallback;
            return;
        }
        if(inlineImage?.HasEdits==true&&KatDialog.Show(this,UiText.T("Change reading order and replace the edited translation?"),UiText.T("Reading order"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes){Restore();return;}
        var previousOrder=imageReadingOrder;
        imageReadingOrder=requested;
        // A newly acquired ambiguous image owns the pending choice; changing
        // order must not reprocess the previous completed image behind it.
        if(!imageMode||imageDirectionRetry!=null||imageResult is not {} snapshot)return;
        if(ImageReady(out var source,out var target))
            await RunImage(source,target,_=>Task.FromResult(snapshot.Image),reorder:snapshot);
        if(ReferenceEquals(imageResult,snapshot)&&!closing){
            imageReadingOrder=previousOrder;
            Restore();
        }
    }

    private async void ImportImage(object sender,RoutedEventArgs e)
    {
        if(!imageMode||!ImageReady(out var source,out var target))return;
        var picker=new OpenFileDialog{Filter="Local image (*.png;*.jpg;*.jpeg;*.bmp;*.webp)|*.png;*.jpg;*.jpeg;*.bmp;*.webp",Multiselect=false,CheckFileExists=true};
        if(picker.ShowDialog(this)!=true)return;
        string path=picker.FileName;
        await RunImage(source,target,t=>Task.Run(()=>ImageInput.ReadLocal(path,t),t));
    }
    private void RegionClicked(object sender,RoutedEventArgs e)=>CaptureRegion();
    private async void CaptureRegion()
    {
        if(!RegionCandidateEnabled||!hasOcrRuntime||closing||modal||!IsEnabled||active is not null||quickWindow is not null||capturingQuickSelection)return;
        if(!ImageReady(out var source,out var target,region:true)) {
            string message=StatusText.Text;SetMode(false,true);StatusText.Text=message;
            if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;
            Activate();return;
        }
        OcrImage? capture=null;
        capturingQuickSelection=true;
        try{capture=RegionCapture.SelectAndCapture();}
        catch(Exception){StatusText.Text=UiText.T("Selected region unavailable; nothing captured.");}
        finally{capturingQuickSelection=false;}
        if(capture is null||closing)return;
        SetMode(false,true);
        if(SourceLanguage.ItemsSource is IEnumerable<Language> sl&&sl.FirstOrDefault(l=>l.Code==source.Code) is { } src)SourceLanguage.SelectedItem=src;
        if(TargetLanguage.ItemsSource is IEnumerable<Language> tl&&tl.FirstOrDefault(l=>l.Code==target.Code) is { } dst)TargetLanguage.SelectedItem=dst;
        if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;
        Activate();
        await RunImage(source,target,_=>Task.FromResult(capture),screenRegion:true);
    }
    private async Task RunImage(Language source,Language target,Func<CancellationToken,Task<OcrImage>> acquire,bool forceDirection=false,ImageTranslationResult? reorder=null,bool screenRegion=false)
    {
        screenRegion|=reorder?.ScreenRegion==true;
        string original=SourceText.Text;string? previous=finalText;string? previousLanguage=finalLanguage;Guid? previousSpeechId=finalSpeechHistoryId;
        ImagePreviewSurface? completedSurface=null;var access=imageAccess==TranslationAccess.Automatic&&!RemotePair(source.Code,target.Code)?TranslationAccess.Offline:imageAccess;var trace=new PipelineTrace();bool accurate=UseAccurate;bool twoWay=TextTwoWay.IsChecked==true&&TextTwoWay.IsEnabled;ClearDirectionRetry();
        int ticket=++generation;var token=new CancellationTokenSource();active=token;Busy(true);
        ResultText.Text="";ResultLabel.Text=UiText.T("Draft translation");StatusText.Text=UiText.T("Reading image…");
        try{
            token.Token.ThrowIfCancellationRequested();
            OcrImage image;using(trace.Measure("Read image"))image=await acquire(token.Token);
            token.Token.ThrowIfCancellationRequested();
            bool automatic=source.Code=="auto";
            string previousCode=automatic&&finalSource?.SelectedSource=="auto"&&reorder!=null?reorder.Source:source.Code;
            var document=access==TranslationAccess.Offline?reorder?.ForReordering(image,previousCode,target.Code,twoWay):null;
            bool reused=document!=null;
            if(reused){
                if(automatic)source=SourceLanguage.ItemsSource.Single(l=>l.Code==reorder!.Source);
                else if(reorder!.Source!=source.Code)(source,target)=(target,source);
            }else if(automatic){
                StatusText.Text=UiText.T("Detecting language locally…");
                (OcrDocument? Document,Language? Source) recognized;
                using(trace.Measure("Local OCR"))recognized=await ImageLanguage.RecognizeAsync(image,lastExplicitSource?.Code,target.Code,token.Token,HasIndexRuntime);
                token.Token.ThrowIfCancellationRequested();
                document=recognized.Document;
                if(recognized.Source is not {} language){
                    RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;
                    StatusText.Text=UiText.T(document==null?"No text recognized. Nothing was translated.":UncertainDirectionStatus);return;
                }
                source=language;
            }else{
                StatusText.Text=UiText.T("Recognizing text locally…");
                using(trace.Measure("Local OCR"))document=await OcrEngine.RecognizeDocumentAsync(image,source.Code,token.Token);
                token.Token.ThrowIfCancellationRequested();
            }
            if(twoWay&&!forceDirection&&!reused){
                var detected=document==null?null:await ImageLanguage.DetectAsync(document,token.Token,HasIndexRuntime);
                if(detected?.Code!=source.Code){
                    var alternate=OcrPackages.ForLanguage(target.Code);
                    if(alternate!=null&&File.Exists(alternate.Path)){
                        // Latin languages (and zh/ja) share model and dictionary.
                        // Identical pixels would produce exactly the same document.
                        var other=document;
                        var otherLanguage=detected;
                        if(alternate!=OcrPackages.ForLanguage(source.Code)){
                            using(trace.Measure("Local OCR direction retry"))other=await OcrEngine.RecognizeDocumentAsync(image,target.Code,token.Token);
                            otherLanguage=other==null?null:await ImageLanguage.DetectAsync(other,token.Token,HasIndexRuntime);
                        }
                        if(other!=null&&otherLanguage?.Code==target.Code){document=other;(source,target)=(target,source);}
                        else if(document==null&&other==null){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.T("No text recognized. Nothing was translated.");return;}
                        else{RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;OfferImageDirection(image,source,target,screenRegion);return;}
                    }else{RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;OfferImageDirection(image,source,target,screenRegion);return;}
                }
            }
            if(document is null){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.T("No text recognized. Nothing was translated.");return;}
            var order=access==TranslationAccess.Offline?imageReadingOrder:OcrReadingOrder.Standard;
            if(order==OcrReadingOrder.Standard)document=ImageLanguage.Captions(document,image.Width);
            var originalDocument=document;
            var ordered=OcrReadingLayout.Apply(document,image.Width,image.Height,order);document=ordered.Document;
            bool readingOrderFallback=order!=ordered.Applied;
            string text=document.Text;SourceText.Text=text;StatusText.Text=UiText.T("Translating recognized text locally…");
            bool fallback=false;int version=0;string backend="";
            void Draft(string? draft,int revision)=>Dispatcher.BeginInvoke((Action)(()=>{if(generation==ticket&&active==token&&!token.IsCancellationRequested&&revision==version){if(!string.IsNullOrWhiteSpace(draft))trace.FirstOutput();ResultText.Text=draft??"";}}));
            async Task<string> Local(CancellationToken cancel)
            {
                var actual=ResolveTranslation(source.Code,target.Code);
                if(actual is not {Ready:true})throw new PlanException(PlanProblem.NoLocalModel);
                string input=screenRegion?ImageTranslationResult.RegionInput(document):text;
                accurate=actual.Value.Backend==TranslationBackend.Index9B;EnsureLocalImage(source,target,accurate);
                int revision=++version;
                if(accurate)
                {
                    string selected;using(trace.Measure("Model preparation")){await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();
                    selected=await indexLoader(index,cancel);}backend="Index9B · "+selected;
                    StatusText.Text=UiText.T("Translating recognized text locally…")+" · "+backend;
                    using var inference=trace.Measure("Local translation");return await index.TranslateAsync(input,source.Code,target.Code,d=>Draft(d,revision),cancel);
                }
                using(trace.Measure("Model preparation")){await index.UnloadAsync();await LoadVerifiedVox(cancel);}backend="VoxNexus";
                StatusText.Text=UiText.T("Translating recognized text locally…");
                using var translate=trace.Measure("Local translation");return await engine.TranslateAsync(input,source.Code,target.Code,d=>Draft(d,revision),cancel);
            }
            async Task<string> Remote(string recognized,Language from,Language to,CancellationToken cancel)
            {
                if(!plan.Connected)throw new PlanException(PlanProblem.SignedOut);
                StatusText.Text=UiText.T("Translating recognized image text with ChatGPT…");
                int revision=++version;using var network=trace.Measure("Online request");var answer=await plan.TranslateTextAsync(recognized,from,to,d=>Draft(d,revision),cancel);
                backend="ChatGPT · "+answer.Model;return answer.Translation;
            }
            var route=await ImageTextRoute.TranslateAsync(access,imageApproved,text,source,target,Remote,Local,()=>{++version;trace.ResetFirst();fallback=true;ResultText.Clear();StatusText.Text=UiText.T("ChatGPT unavailable · verified offline fallback…");},token.Token);
            token.Token.ThrowIfCancellationRequested();
            ++version;CancelButton.IsEnabled=false;
            string result=route.result;finalText=result;finalLanguage=target.Code;finalSpeechHistoryId=null;
            imageResult=new(image,document,source.Code,target.Code,result,accurate&&!route.online,backend,route.online,ReadingOrderFallback:readingOrderFallback,OriginalDocument:originalDocument,TwoWay:twoWay,ScreenRegion:screenRegion);
            ResultText.Text=result;ResultLabel.Text=UiText.T("Translation");
            StatusText.Text=(route.online?UiText.T("Image translation complete · Online"):UiText.T("Image translation complete · Offline"))+" · "+backend+(fallback?UiText.T(" · Auto fallback"):"");
            RememberPipeline(trace.Complete("Image",backend,fallback,text,result));
            var history=await LocalHistory.Store.RecordImageAsync(source.Code,target.Code,text,result,image);
            if(!history.saved)StatusText.Text+=UiText.T(" · History unavailable");
            if(history.id.HasValue)imageResult=imageResult with{HistoryId=history.id};
            ApplyInlineImage(imageResult);completedSurface=inlineImage;
            finalSource=new(source.Code,CurrentSourceCode,CurrentTargetCode);
        }catch(OperationCanceledException){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.T("Image translation cancelled.");}
        catch(IndexInitializationException e){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.IndexReason(e.Message);}
        catch(PlanException e){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.T(e.Message);}
        catch(InvalidDataException e) when(e.Message.StartsWith("Index requires",StringComparison.Ordinal)){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.T(e.Message);}
        catch(Exception){RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;StatusText.Text=UiText.T("Image translation failed. Nothing partial was saved.");}
        finally{Finish(token);if(!closing)UpdateLanguageLabels();}
        // The local explicitly requested image translation can prepare a bounded
        // aligned overlay; remote multi-region matching remains a separate explicit consent.
        if(!closing&&completedSurface!=null&&ReferenceEquals(completedSurface,inlineImage))await completedSurface.PrepareInitialOverlay();
        // Image mode never auto-speaks.
        if(runtimePrefs.MemorySaving&&ModelsLoaded)await ReleaseModelsAsync(false);
    }

    private void ClearImage(object sender,RoutedEventArgs e)
    {
        if(active!=null)return;
        ClearDirectionRetry();imageResult=null;inlineImage?.CancelWork();inlineImage=null;InlineImageHost.Content=null;
        SourceText.Clear();finalText=null;finalLanguage=null;finalSource=null;ResultText.Clear();UpdateLanguageLabels();RefreshWorkspace();
    }
    private void ApplyInlineImage(ImageTranslationResult snapshot)
    {
        inlineImage?.CancelWork();
        inlineImage=new ImagePreviewSurface(this,snapshot,t=>BuildInlineImageOverlay(snapshot,t),
            reader:text=>ShowReader(text,UiText.T("Photo translation")),
            speakText:async text=>await PlayVoice(text,snapshot.Target,field:"image"),
            startsOnImage:runtimePrefs.ImageShowsOverlay,modeChanged:mode=>ChangeRuntime(runtimePrefs with{ImageShowsOverlay=mode}));
        InlineImageHost.Content=inlineImage;
        RefreshWorkspace();
    }
    private async Task<ImageOverlayPlan> BuildInlineImageOverlay(ImageTranslationResult snapshot,CancellationToken cancel)
    {
        if(active!=null||closing||!imageMode||imageResult!=snapshot)throw new OperationCanceledException();
        var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);active=token;Busy(true);
        try{return await BuildImageOverlay(snapshot,token.Token);}
        finally{Finish(token);}
    }
    private async Task<ImageOverlayPlan> BuildImageOverlay(ImageTranslationResult snapshot,CancellationToken token)
    {
            if(snapshot.Document.Lines.Count==1)return ImageOverlayPolicy.Plan(snapshot.Complete,new[]{snapshot.Complete},snapshot.Backend);
            if(snapshot.Remote)
            {
                if(!imageApproved||!plan.Connected||snapshot.Document.Lines.Count>24)throw new PlanException(PlanProblem.Unavailable);
                var remoteSource=VoxPackage.Languages.Single(l=>l.Code==snapshot.Source);var remoteTarget=VoxPackage.Languages.Single(l=>l.Code==snapshot.Target);
                var labels=new List<string>();string? model=null;
                foreach(var line in snapshot.Document.Lines)
                {
                    token.ThrowIfCancellationRequested();
                    var answer=await plan.TranslateTextAsync(line.Text,remoteSource,remoteTarget,null,token);
                    if(model!=null&&model!=answer.Model)throw new PlanException(PlanProblem.Invalid);
                    model=answer.Model;labels.Add(answer.Translation);
                }
                if("ChatGPT · "+model!=snapshot.Backend)throw new PlanException(PlanProblem.Invalid);
                return ImageOverlayPolicy.Plan(snapshot.Complete,labels,snapshot.Backend,snapshot.Document.Lines.Select(x=>x.Text).ToArray(),snapshot.Target);
            }
            await voiceOutput.Unload();
            string backend;
            if(snapshot.Accurate){await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();backend="Index9B · "+await indexLoader(index,token);}
            else{await index.UnloadAsync();await LoadVerifiedVox(token);backend="VoxNexus";}
            var results=new List<string>();
            foreach(var line in snapshot.Document.Lines)
            {
                token.ThrowIfCancellationRequested();
                results.Add(snapshot.Accurate?await index.TranslateAsync(line.Text,snapshot.Source,snapshot.Target,_=>{},token):
                    await engine.TranslateAsync(line.Text,snapshot.Source,snapshot.Target,_=>{},token));
            }
            return ImageOverlayPolicy.Plan(snapshot.Complete,results,backend,snapshot.Document.Lines.Select(x=>x.Text).ToArray(),snapshot.Target);
    }
    private void PreviewImage(object sender,RoutedEventArgs e)
    {
        if(!imageMode||imageResult==null||active!=null||quickWindow!=null||preview!=null)return;
        var snapshot=imageResult with{ReadingOrderFallback=inlineImage?.ReadingOrderFallback??imageResult.ReadingOrderFallback};
        preview=new ImagePreview(this,snapshot,t=>BuildImageOverlay(snapshot,t));
        try{preview.ShowDialog();}finally{preview=null;}
    }

    private async void ImportSpeechModel(object sender,RoutedEventArgs e)=>await ImportSpeechModelCore(runtimePrefs.Recognition);
    private async Task ImportSpeechModelCore(string choice)
    {
        if (!voiceMode || active is not null || quickWindow is not null || capturingQuickSelection) return;
        if(choice=="Auto"){OpenPanel("Speech recognition");return;}
        var nemoPack=NemoPackages.Find(choice);
        if(nemoPack!=null){
            var folder=new OpenFolderDialog{Title=UiText.T("Import verified speech package"),Multiselect=false};
            if(folder.ShowDialog(this)!=true)return;
            var ct=new CancellationTokenSource();active=ct;Busy(true);
            try{await nemoRecognizer.UnloadAsync();await nemoPack.ImportAsync(folder.FolderName,ct.Token);StatusText.Text=UiText.T("Speech model verified. Choose a supported audio file.");}
            catch(OperationCanceledException){StatusText.Text=UiText.T("Speech model import cancelled.");}
            catch(Exception){StatusText.Text=UiText.T("Missing or invalid model file. Import or download verified bytes.");}
            finally{Finish(ct);}return;
        }
        var pack=choice=="TinyASR"?TinyPackages.ForLanguage(CurrentSourceCode):null;
        if(choice=="TinyASR"&&pack==null){StatusText.Text=UiText.T("Choose supported speech and translation languages.");return;}
        var picker = new OpenFileDialog { Filter = pack!=null?"TinyASR model (*.tzf.gz)|*.tzf.gz":"Whisper model (*.bin)|*.bin", CheckFileExists = true, Multiselect = false };
        if (picker.ShowDialog(this) != true) return;
        var token = new CancellationTokenSource();
        active = token; Busy(true); StatusText.Text = UiText.T("Checking speech-model size and SHA-256…");
        try {
            if(pack!=null){await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();await pack.ImportAsync(picker.FileName,token.Token);}
            else {await recognizer.UnloadAsync();await WhisperPackage.ImportAsync(picker.FileName, token.Token);}
            StatusText.Text = UiText.T("Speech model verified. Choose a supported audio file.");
        } catch (OperationCanceledException) { StatusText.Text = UiText.T("Speech model import cancelled."); }
        catch (Exception) { StatusText.Text = pack!=null?UiText.T("Missing or invalid model file. Import or download verified bytes."):UiText.T("Speech model import failed: use exact Kat Whisper turbo Q8 model."); }
        finally { Finish(token); }
    }

    private void RefreshSpeechEngineLabel(bool? accurate=null)=>EngineLabel.Text=(CurrentSourceCode=="auto"?AutomaticSpeechLanguageLabel:runtimePrefs.Recognition=="Auto"?AutoSpeechStatus:NemoPackages.Find(runtimePrefs.Recognition) is { } pack?pack.Title:runtimePrefs.Recognition=="TinyASR"?"TinyASR v10":"Whisper large-v3 turbo Q8")+" · "+(voiceAccess==TranslationAccess.Online?"ChatGPT":((accurate??UseAccurate)?"Index9B":"VoxNexus"))+" · CPU";
    private bool VoiceReady(out Language source, out Language target)
    {
        source = null!; target = null!;
        if (!voiceMode || active is not null || quickWindow is not null || capturingQuickSelection) return false;
        if(voiceAccess==TranslationAccess.Online&&!CurrentRemotePair){StatusText.Text=UiText.T("Choose a supported online language pair.");return false;}
        try{VoiceTranslationAccess.CheckBeforeCapture(voiceAccess,voiceApproved,()=>plan.Connected);}
        catch(PlanException e){StatusText.Text=UiText.T(e.Message);return false;}
        if (SourceLanguage.SelectedItem is not Language from || TargetLanguage.SelectedItem is not Language to)
        { StatusText.Text = UiText.T("Choose supported speech and translation languages."); return false; }
        bool automatic=from.Code=="auto";
        if(!RecognitionRoute.Supports(runtimePrefs.Recognition,from.Code)){
            StatusText.Text=UiText.T(automatic?AutoLanguageNeedsCompatible:"Choose supported speech and translation languages.");return false;
        }
        if(automatic&&!RecognitionRoute.ReadyAutomaticLanguage(runtimePrefs.Recognition,recognizer)){
            StatusText.Text=UiText.T(AutoLanguageNeedsPackage);OpenPanel("Speech recognition");return false;
        }
        if(LocalTranslationRequired&&CurrentTranslation is not {Ready:true})
        {
            StatusText.Text=UiText.T("Import verified speech and translation models first.");
            OpenPanel("Quick setup",quickSetup:automatic?new(from.Code,to.Code,true,accuratePreference,true):null);return false;
        }
        if(!RecognitionRoute.Ready(runtimePrefs.Recognition,from.Code,recognizer,tinyRecognizer,nemoRecognizer)){StatusText.Text=runtimePrefs.Recognition=="Auto"?UiText.T("No ready Auto speech model. Install a supported package or free local RAM and commit."):UiText.T("Install the selected speech model for this language in Settings.");OpenPanel("Quick setup");return false;}
        source=from; target=to;
        return true;
    }
    private async void ImportAudio(object sender, RoutedEventArgs e)
    {
        if (!VoiceReady(out var source,out var target)) return;
        var picker = new OpenFileDialog { Filter = "Local audio files (*.wav;*.mp3;*.m4a)|*.wav;*.mp3;*.m4a", CheckFileExists = true, Multiselect = false };
        if (picker.ShowDialog(this) != true) return;
        await RunVoice(source,target,async token => {
            StatusText.Text = UiText.T("Reading local audio…");
            return new CapturedSpeech(await AudioFileInput.ReadAsync(picker.FileName, token), false);
        });
    }

    private async void RecordClicked(object sender, RoutedEventArgs e)
    {
        // Only this explicit button can create a recording session. No default
        // device activation at startup, mode switch, hotkey, or test.
        if (recording is not null)
        {
            recording.RequestStop(); RecordButton.IsEnabled=false; StatusText.Text=UiText.T("Stopping recording…");
            return;
        }
        if (!VoiceReady(out var source,out var target)) return;
        var session = new RecordingSession(runtimePrefs.RecordingLimitSeconds,runtimePrefs.RecordingSilenceSeconds); recording=session;
        await RunVoice(source,target,async token => {
            SetRecordingIcon(true);
            StatusText.Text=UiText.T("Starting default Windows input… Cancel discards.");
            try {
                return await session.StartAsync(() => Dispatcher.BeginInvoke((Action)(() => {
                    if (ReferenceEquals(recording,session) && !token.IsCancellationRequested && RecordButton.IsEnabled)
                        StatusText.Text=string.Format(UiText.T(holdRecording.IsHolding?"Recording locally · Release to stop or Escape to discard (max {0} s)":"Recording locally · Stop & translate or Cancel to discard (max {0} s)"),runtimePrefs.RecordingLimitSeconds);
                })),token);
            } finally {
                recording=null; holdRecording.Complete(); SetRecordingIcon(false); RecordButton.IsEnabled=false;
                if(!token.IsCancellationRequested)StatusText.Text=UiText.T("Recognizing speech on this device…");
            }
        }, true);
    }

    private async Task RunVoice(Language source, Language target, Func<CancellationToken,Task<CapturedSpeech?>> acquire, bool fromMicrophone = false,bool forceDirection=false)
    {
        string original = SourceText.Text;bool wasExpanded=originalExpanded;
        string? previous = finalText;bool committed=false;string? previousLanguage=finalLanguage;Guid? previousSpeechId=finalSpeechHistoryId;
        string previousSourceLabel=SourceLabel.Text,previousResultLabel=ResultLabel.Text;
        void RestorePrevious(){
            originalExpanded=wasExpanded;RestoreVoice(original,previous);finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;
            SourceLabel.Text=previousSourceLabel;ResultLabel.Text=previousResultLabel;RefreshWorkspace();
        }
        var trace=new PipelineTrace();int ticket = ++generation;var access=VoiceTranslationAccess.Effective(voiceAccess);bool accurate=UseAccurate;bool twoWay=!forceDirection&&TextTwoWay.IsChecked==true&&TextTwoWay.IsEnabled;ClearDirectionRetry();
        var token = new CancellationTokenSource(); active = token;
        Busy(true); ResultText.Text = ""; ResultLabel.Text = UiText.T("Draft translation");
        try {
            token.Token.ThrowIfCancellationRequested();await index.UnloadAsync();
            int version=0;string backend="",actualSpeech="";
            CapturedSpeech? captured;
            LiveVoiceResult? completed=null;
            void Preview(LiveVoiceResult draft)
            {
                if(committed||closing||active!=token||token.IsCancellationRequested)return;
                originalExpanded=true;
                SourceLabel.Text=LanguageCode(draft.Speech.Language);
                SourceText.Text=draft.Speech.Text;SourceText.ScrollToEnd();
                if(!string.IsNullOrEmpty(draft.Translation)){
                    trace.FirstOutput();ResultText.Text=draft.Translation;ResultText.ScrollToEnd();
                }
            }
            using(trace.Measure(fromMicrophone?"Record input":"Read audio")){
                if(fromMicrophone&&recording is { } session)
                    (captured,completed)=await RecognitionRoute.RunLive(session,()=>acquire(token.Token),
                        runtimePrefs.Recognition,recognizer,tinyRecognizer,nemoRecognizer,index,source,target,twoWay,access,
                        decision=>actualSpeech=UiText.SpeechDecision(decision,runtimePrefs.Recognition=="Auto"),
                        (text,from,to,cancel)=>TranslateLocal(text,from,to,cancel,true),Preview,token.Token);
                else captured=await acquire(token.Token);
            }
            token.Token.ThrowIfCancellationRequested();
            if (captured is null) { RestorePrevious(); StatusText.Text = UiText.T("No audio recorded. Nothing was translated."); return; }
            if(completed==null&&ResultText.Text.Length!=0){
                ResultText.Clear();SourceText.Text=original;SourceLabel.Text=previousSourceLabel;
                await index.UnloadAsync();
            }
            StatusText.Text = UiText.T("Recognizing speech on this device…");
            async Task<string?> Recognize(Language language)
            {
                return await LongRecordingRecognition.Run(captured,(samples,cancel)=>RecognitionRoute.Run(runtimePrefs.Recognition,recognizer,tinyRecognizer,samples,language.Code,cancel,nemoRecognizer,decision=>{
                    actualSpeech=UiText.SpeechDecision(decision,runtimePrefs.Recognition=="Auto");
                    EngineLabel.Text=actualSpeech+" · "+(accurate?"Index9B":"VoxNexus")+" · CPU";StatusText.Text=UiText.T("Recognizing speech on this device…")+" · "+actualSpeech;
                }),token.Token);
            }
            string? transcript;bool automaticLanguage=source.Code=="auto";
            using(trace.Measure("Local speech recognition")){
                if(completed!=null){
                    transcript=completed.Speech.Text;
                    if(automaticLanguage){
                        actualSpeech=UiText.T("Whisper · automatic speech language");
                        source=VoxPackage.Languages.Single(l=>l.Code==completed.Speech.Language);
                    }else if(twoWay&&completed.Speech.Language==target.Code)(source,target)=(target,source);
                }else if(automaticLanguage){
                    actualSpeech=UiText.T("Whisper · automatic speech language");
                    StatusText.Text=UiText.T("Recognizing speech on this device…")+" · "+actualSpeech;
                    var detected=await RecognitionRoute.RunAutomaticLanguage(runtimePrefs.Recognition,recognizer,tinyRecognizer,nemoRecognizer,captured,token.Token);
                    if(detected!=null)source=VoxPackage.Languages.Single(l=>l.Code==detected.Language);
                    transcript=detected?.Text;
                }else transcript=await Recognize(source);
            }
            if(twoWay){
                var detected=transcript==null?null:await TextLanguageDetector.DetectAsync(transcript,token.Token,HasIndexRuntime);
                if(detected?.Code!=source.Code){
                    string? other=null;
                    if(RecognitionRoute.Ready(runtimePrefs.Recognition,target.Code,recognizer,tinyRecognizer,nemoRecognizer))
                        using(trace.Measure("Local speech direction retry"))other=await Recognize(target);
                    var otherLanguage=other==null?null:await TextLanguageDetector.DetectAsync(other,token.Token,HasIndexRuntime);
                    if(other!=null&&otherLanguage?.Code==target.Code){completed=null;transcript=other;(source,target)=(target,source);}
                    else{RestorePrevious();if(transcript==null&&other==null){StatusText.Text=UiText.T("No speech recognized. Nothing was translated.");return;}voiceDirectionRetry=(captured,source,target);OfferDirection(source,target);StatusText.Text=UiText.T("Cannot confidently detect a supported source. Choose the source language manually.");return;}
                }
            }
            token.Token.ThrowIfCancellationRequested();
            if (transcript is null) { RestorePrevious(); StatusText.Text = UiText.T("No speech recognized. Nothing was translated.")+" · "+actualSpeech; return; }
            SourceText.Text = transcript;
            void Draft(string? draft,int revision)=>Dispatcher.BeginInvoke((Action)(()=>{if(generation==ticket&&active==token&&!token.IsCancellationRequested&&revision==version){if(!string.IsNullOrWhiteSpace(draft))trace.FirstOutput();if(!accurate||runtimePrefs.IndexPartials)ResultText.Text=draft??"";}}));
            Task<string> Local(CancellationToken cancel)=>completed?.Translation is { } translated
                ?Task.FromResult(translated):TranslateLocal(transcript,source,target,cancel,false);
            async Task<string> TranslateLocal(string text,Language from,Language to,CancellationToken cancel,bool live)
            {
                var actual=ResolveTranslation(from.Code,to.Code);
                if(actual is not {Ready:true})throw new PlanException(PlanProblem.NoLocalModel);
                accurate=actual.Value.Backend==TranslationBackend.Index9B;EnsureLocalImage(from,to,accurate);
                int revision=++version;
                if(accurate)
                {
                    using(trace.Measure("Model preparation")){await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();backend="Index9B · "+await indexLoader(index,cancel);}
                    if(!live)StatusText.Text=UiText.T("Translating recognized speech on this device…")+" · "+backend;
                    using var translate=trace.Measure("Local translation");return await index.TranslateAsync(text,from.Code,to.Code,d=>{if(!live)Draft(d,revision);},cancel);
                }
                using(trace.Measure("Model preparation")){await index.UnloadAsync();await LoadVerifiedVox(cancel);}
                backend="VoxNexus";if(!live)StatusText.Text=UiText.T("Translating recognized speech on this device…");
                using var inference=trace.Measure("Local translation");return await engine.TranslateAsync(text,from.Code,to.Code,d=>{if(!live)Draft(d,revision);},cancel);
            }
            async Task<string> Online(string recognized,Language from,Language to,CancellationToken cancel)
            {
                if(!plan.Connected)throw new PlanException(PlanProblem.SignedOut);
                // ASR output and language IDs only. Never PCM or local path.
                StatusText.Text=UiText.T("Translating with ChatGPT…");
                int revision=++version;using var network=trace.Measure("Online request");
                var answer=await plan.TranslateTextAsync(recognized,from,to,d=>Draft(d,revision),cancel);
                backend="ChatGPT · "+answer.Model;return answer.Translation;
            }
            var route=await VoiceTranslationAccess.TranslateAsync(access,voiceApproved,transcript,source,target,Online,Local,token.Token);
            token.Token.ThrowIfCancellationRequested();string result=route.result;
            finalText=result;finalLanguage=target.Code;ResultText.Text=result;SourceLabel.Text=LanguageCode(source.Code);ResultLabel.Text=LanguageCode(target.Code);
            StatusText.Text=route.online?UiText.T("Voice translation complete · Online"):captured.ReachedLimit?string.Format(UiText.T("Recording stopped at the {0}-second limit; translation complete · Offline"),runtimePrefs.RecordingLimitSeconds):fromMicrophone?UiText.T("Voice recording translation complete · Offline"):UiText.T("Voice file translation complete · Offline");
            StatusText.Text+=" · "+actualSpeech+" · "+backend+(automaticLanguage?" · "+source.Code+" → "+target.Code:"");
            RememberPipeline(trace.Complete("Voice",actualSpeech+" · "+backend,false,transcript,result));
            originalAudio=captured.Samples;originalExpanded=true;RefreshWorkspace();
            finalSource=new(source.Code,CurrentSourceCode,CurrentTargetCode);
            // A completed result is final. Invalidate queued partials before
            // yielding the dispatcher for optional WAV encoding and disk I/O.
            ++version;CancelButton.IsEnabled=false;
            committed=true;
            var history=await LocalHistory.Store.RecordVoiceAsync(source.Code,target.Code,transcript,result,captured.Samples);
            finalSpeechHistoryId=history.id;
            if(!history.saved)StatusText.Text+=UiText.T(" · History unavailable");
        } catch (OperationCanceledException) {
            RestorePrevious(); StatusText.Text = UiText.T("Voice translation cancelled.");
        } catch (AutoSpeechUnavailableException) {
            RestorePrevious();StatusText.Text=CurrentSourceCode=="auto"?UiText.T(AutoLanguageNeedsPackage):UiText.T("No ready Auto speech model. Install a supported package or free local RAM and commit.");
        } catch (SpeechLanguageUncertainException e) {
            RestorePrevious();StatusText.Text=UiText.T(e.Message);
        } catch (PlanException e) {
            RestorePrevious();StatusText.Text=UiText.T(e.Message);
        } catch (IndexInitializationException e) {
            RestorePrevious();StatusText.Text=UiText.IndexReason(e.Message);
        } catch (UnauthorizedAccessException) {
            RestorePrevious(); StatusText.Text = UiText.T("Microphone or file access denied. Check Windows Settings → Privacy & security → Microphone or file permissions.");
        } catch (InvalidDataException) {
            RestorePrevious(); StatusText.Text = UiText.T("Invalid model or unsupported audio. Use verified model and local WAV/MP3/M4A, up to 2 minutes (64 MiB).");
        } catch (Exception) {
            RestorePrevious(); StatusText.Text = fromMicrophone ? UiText.T("Local recording or translation unavailable. Nothing was saved.") : UiText.T("Local voice translation failed. Nothing partial was saved.");
        } finally { recording=null; holdRecording.Complete(); SetRecordingIcon(false); Finish(token); }
        if(!closing&&voiceOutput.Automatic&&committed&&finalText!=null&&SpeechService.ReadyFor(finalLanguage??""))await PlayVoice(finalText,finalLanguage,finalSpeechHistoryId);
        if(runtimePrefs.MemorySaving&&ModelsLoaded)await ReleaseModelsAsync(false);
    }
    private void RestoreVoice(string original, string? previous)
    {
        SourceText.Text = original; finalText = previous; ResultText.Text = previous ?? ""; ResultLabel.Text = UiText.T("Translation");
    }

    private void Finish(CancellationTokenSource token)
    {
        lastModelUse=DateTime.UtcNow;
        if (active == token) { active = null; ++generation; }
        token.Dispose();
        Busy(false);RefreshWorkspace();RefreshPrimaryAction();UpdateStatusPresentation();
        // A cancelled operation can resume inline in OnClosing. Let the
        // original close request return before asking WPF to close again.
        if(closing)_=Dispatcher.BeginInvoke((Action)Close);
    }
    private void SetRecordingIcon(bool recordingActive){
        RecordButton.Content=KatIcon.Create(recordingActive?"Stop":"Mic",43);
        System.Windows.Automation.AutomationProperties.SetName(RecordButton,UiText.T(recordingActive?"Stop & translate":"Record"));
    }
    private void RefreshPrimaryAction(){
        if(TranslateButton==null)return;
        TranslateButton.Content=UiText.T("Translate");
        TranslateButton.IsEnabled=active==null&&quickWindow==null&&!string.IsNullOrWhiteSpace(SourceText.Text);
        RefreshActionSpacing();
    }
    private void RefreshActionSpacing(){
        if(PrimaryActions!=null)PrimaryActions.Margin=PrimaryActions.Children.OfType<UIElement>().Any(x=>x.Visibility==Visibility.Visible)?new Thickness(0,0,0,6):new Thickness(0);
    }
    private void UpdateStatusPresentation(){
        if(StatusText==null)return;
        // Quiet normal idle/workspace state; the accessibility live-region
        // retains the actual message. Errors and running operations stay visible.
        string status=StatusText.Text??"";
        bool routine=string.IsNullOrEmpty(status)||status==UiText.T("Offline text translation.")||status==UiText.T("Offline model available. Verified on first use.")||
            status==ImageAccessStatus||status.StartsWith(UiText.T("Translation: "),StringComparison.Ordinal)||
            status.StartsWith(UiText.T("Voice file translation complete"),StringComparison.Ordinal)||status.StartsWith(UiText.T("Voice recording translation complete"),StringComparison.Ordinal)||
            status.StartsWith(UiText.T("Image translation complete"),StringComparison.Ordinal);
        bool visible=active!=null||LocalHistory.Options.Diagnostics||!routine||
            status.Contains(UiText.T(" · History unavailable"),StringComparison.Ordinal);
        StatusText.Opacity=visible?1:0;StatusText.Height=visible?double.NaN:0;
        if(StatusPanel!=null)StatusPanel.Margin=visible?new Thickness(0,8,0,0):new Thickness(0);
    }
    private void CancelClicked(object sender, RoutedEventArgs e)
    {
        holdRecording.Complete();var token=active;if(token==null)return;
        // A cooperative wait can finish synchronously during Cancel(). Set
        // the transient state first; never overwrite its final cancelled
        // status or re-disable controls after Finish has already restored them.
        CancelButton.IsEnabled=false;RecordButton.IsEnabled=false;StatusText.Text=UiText.T("Cancelling…");
        token.Cancel();
    }
    private void ClearSource(object sender, RoutedEventArgs e) { if (active == null){ClearDirectionRetry();if(voiceMode||speakingField=="source")voiceOutput.Stop();if(voiceMode)originalAudio=null;SourceText.Clear();RefreshWorkspace();} }
    private void CopyResult(object sender, RoutedEventArgs e)
    {
        if (active != null || finalText is null) return;
        try { Clipboard.SetText(finalText); StatusText.Text = UiText.T("Translation copied."); }
        catch (System.Runtime.InteropServices.COMException) { StatusText.Text = UiText.T("Clipboard busy. Try Copy again."); }
    }
    private void SourceKeyDown(object sender,KeyEventArgs e)
    {
        if(voiceMode||imageMode||!hotkeys.Matches(DesktopShortcutAction.Submit,e))return;
        e.Handled=true;
        if(!e.IsRepeat&&!closing&&TranslateButton.IsEnabled)TranslateClicked(TranslateButton,new RoutedEventArgs());
    }
    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        if(VoxPackage.IsolatedPackageFixture){UpdateShortcutLabels();return;} // do not occupy owner-preview hotkeys/tray
        quickHotkey=Register(hotkeys.Quick,false);
        if(hotkeys.Quick!=null&&quickHotkey==null)StatusText.Text=UiText.T("Saved quick shortcut is unavailable. Change it in Settings.");
        if(RegionCandidateEnabled&&hasOcrRuntime)
        {
            regionHotkey=Register(hotkeys.Region,true);
            if(hotkeys.Region!=null&&regionHotkey==null)StatusText.Text=UiText.T("Saved region shortcut is unavailable. Change it in Settings.");
        }
        UpdateShortcutLabels();
        if(TrayIntegration.Enabled)tray=new TrayIntegration(this);
    }
    internal bool RegionShortcutAvailable=>RegionCandidateEnabled&&hasOcrRuntime;
    internal (HotkeyChoice? Choice,bool Registered) Shortcut(bool region)=>Shortcut(region?DesktopShortcutAction.ScreenRegion:DesktopShortcutAction.SelectedText);
    internal (HotkeyChoice? Choice,bool Registered) Shortcut(DesktopShortcutAction action)
    {
        var choice=hotkeys.Choice(action);
        return (choice,action==DesktopShortcutAction.SelectedText?quickHotkey?.Registered==true:
            action==DesktopShortcutAction.ScreenRegion?regionHotkey?.Registered==true:choice!=null);
    }
    private GlobalQuickHotkey? Register(HotkeyChoice? choice,bool region)
    {
        if(choice==null||VoxPackage.IsolatedPackageFixture)return null;
        int id;do{id=nextHotkeyId++;if(nextHotkeyId>0x4BFF)nextHotkeyId=0x4B10;}while(id==quickHotkey?.Id||id==regionHotkey?.Id);
        var candidate=new GlobalQuickHotkey(this,region?CaptureRegion:CaptureQuickSelection,id,choice.Key,choice.Modifiers);
        if(candidate.Registered)return candidate;
        candidate.Dispose();return null;
    }
    // RegisterHotKey consumes a global key before a WPF recorder can see
    // it. Pause only Kat's own registrations while recording a proposed
    // keyboard binding. Restore exact choices on cancel/conflict; ordinary
    // OS collision handling remains authoritative.
    internal void BeginShortcutCapture(){
        quickHotkey?.Dispose();regionHotkey?.Dispose();quickHotkey=regionHotkey=null;
    }
    internal void EndShortcutCapture(){
        if(closing)return;
        if(quickHotkey==null)quickHotkey=Register(hotkeys.Quick,false);
        if(RegionShortcutAvailable&&regionHotkey==null)regionHotkey=Register(hotkeys.Region,true);
        UpdateShortcutLabels();
    }
    internal bool ChangeShortcut(bool region,HotkeyChoice? choice)=>ChangeShortcut(region?DesktopShortcutAction.ScreenRegion:DesktopShortcutAction.SelectedText,choice);
    internal bool ChangeShortcut(DesktopShortcutAction action,HotkeyChoice? choice)
    {
        if(!hotkeys.Accepts(action,choice)||action==DesktopShortcutAction.ScreenRegion&&!RegionShortcutAvailable&&choice!=null)return false;
        var proposed=hotkeys.Set(action,choice);
        if(!HotkeyPreferences.Global(action)){
            try{proposed.Save();hotkeys=proposed;return true;}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}
        }
        bool region=action==DesktopShortcutAction.ScreenRegion;
        var old=region?regionHotkey:quickHotkey;
        if(hotkeys.Choice(action)==choice&&(choice==null||old?.Registered==true))return true;
        var candidate=Register(choice,region);
        if(choice!=null&&candidate==null)return false;
        try{proposed.Save();}
        catch(IOException){candidate?.Dispose();return false;}
        catch(UnauthorizedAccessException){candidate?.Dispose();return false;}
        old?.Dispose();hotkeys=proposed;
        if(region)regionHotkey=candidate;else quickHotkey=candidate;
        UpdateShortcutLabels();return true;
    }
    internal bool ResetShortcuts()
    {
        var previous=hotkeys;var next=HotkeyPreferences.Defaults;
        // Two global keys can be swapped. Release our own registrations only,
        // try both defaults, and restore the old configuration on failure.
        quickHotkey?.Dispose();regionHotkey?.Dispose();quickHotkey=regionHotkey=null;
        try{
            quickHotkey=Register(next.Quick,false);
            if(quickHotkey==null)throw new IOException("Quick shortcut unavailable.");
            if(RegionShortcutAvailable){regionHotkey=Register(next.Region,true);if(regionHotkey==null)throw new IOException("Region shortcut unavailable.");}
            next.Save();hotkeys=next;UpdateShortcutLabels();return true;
        }catch(Exception e) when(e is IOException or UnauthorizedAccessException){
            quickHotkey?.Dispose();regionHotkey?.Dispose();quickHotkey=regionHotkey=null;hotkeys=previous;
            quickHotkey=Register(previous.Quick,false);
            if(RegionShortcutAvailable)regionHotkey=Register(previous.Region,true);
            UpdateShortcutLabels();return false;
        }
    }
    private async void HandleShortcutKey(object sender,KeyEventArgs e)
    {
        if(e.Handled||closing||modal||quickWindow!=null)return;
        if(hotkeys.Matches(DesktopShortcutAction.Cancel,e)&&active!=null){
            e.Handled=true;
            if(!e.IsRepeat&&CancelButton.IsEnabled)CancelClicked(this,new RoutedEventArgs());
            return;
        }
        if(!imageMode||active!=null)return;
        if(e.Key==Key.C&&Keyboard.Modifiers==ModifierKeys.Control&&inlineImage is {IsVisible:true,CanCopy:true} surface){
            if(Keyboard.FocusedElement is System.Windows.Controls.Primitives.TextBoxBase
                &&(!surface.EditingText||Keyboard.FocusedElement is TextBox {SelectionLength:>0}))return;
            e.Handled=true;
            if(!e.IsRepeat)await surface.CopyCurrentAsync();
            return;
        }
        if(hotkeys.Matches(DesktopShortcutAction.ImageOpen,e)){e.Handled=true;if(!e.IsRepeat)ImportImage(this,new RoutedEventArgs());}
        else if(hotkeys.Matches(DesktopShortcutAction.ImagePaste,e)&&inlineImage?.EditingText!=true){e.Handled=true;if(!e.IsRepeat)await PasteImage();}
    }
    private async void PasteImageClicked(object sender,RoutedEventArgs e)=>await PasteImage();
    private async Task PasteImage()
    {
        if(!imageMode||active!=null)return;
        try{
            if(!Clipboard.ContainsImage()){StatusText.Text=UiText.T("No image on the clipboard.");return;}
            if(!ImageReady(out var source,out var target))return;
            var bitmap=Clipboard.GetImage();if(bitmap==null)return;
            var image=ImageInput.FromBitmap(bitmap);
            await RunImage(source,target,_=>Task.FromResult(image));
        }catch(Exception ex) when(ex is System.Runtime.InteropServices.COMException or InvalidDataException or IOException){StatusText.Text=UiText.T("Could not paste this local image.");}
    }
    private void UpdateShortcutLabels()
    {
        QuickInputButton.ToolTip=UiText.T("Quick translation input")+(quickHotkey?.Registered==true?" · "+hotkeys.Quick:"");
        RegionButton.Content=UiText.T("Select region")+(regionHotkey?.Registered==true?" ("+hotkeys.Region+")":"");
    }

    private async void CaptureQuickSelection()
    {
        if (closing || preview!=null || modal || !IsEnabled || capturingQuickSelection) return;
        if (quickWindow is not null) { quickWindow.Activate(); return; }
        if (active is not null) { StatusText.Text = UiText.T("Kat is busy. Try again after the current translation."); return; }
        capturingQuickSelection = true;
        string? selected = null;
        try { selected = await FocusedSelection.ReadAsync(); }
        catch (Exception) { /* Unsupported providers fall back to manual input. */ }
        finally { capturingQuickSelection = false; }
        if (!closing) OpenQuick(selected);
    }

    private void QuickInput(object sender, RoutedEventArgs e)
    {
        // Explicit button always opens manual entry, never reads another app.
        OpenQuick(null);
    }

    private void OpenQuick(string? selected,bool externalLaunch=false)
    {
        if (closing || modal || capturingQuickSelection || preview!=null || active is not null) return;
        if (quickWindow is not null) { quickWindow.Activate(); return; }
        QuickWindow? popup=null;
        popup = new QuickWindow(engine, recognizer, hasSpeechRuntime, selected,
            SourceLanguage.SelectedItem as Language, TargetLanguage.SelectedItem as Language,makeRecording:()=>new RecordingSession(runtimePrefs.RecordingLimitSeconds,runtimePrefs.RecordingSilenceSeconds),plan:plan,access:textAccess,approved:onlineApproved,index:index,useIndex:UseAccurate,voiceOutput:voiceOutput,indexLoader:indexLoader,recordingLimitSeconds:runtimePrefs.RecordingLimitSeconds,tiny:tinyRecognizer,recognition:runtimePrefs.Recognition,nemo:nemoRecognizer,reportPipeline:RememberPipeline,holdToRecord:runtimePrefs.HoldToRecord,externalLaunch:externalLaunch,shortcuts:hotkeys,voiceAccess:voiceAccess,voiceApproved:voiceApproved,requestSetup:request=>OpenQuickSetup(popup!,request),voiceUseIndex:accuratePreference,translationPreference:translationPreference,translationResolver:(s,t)=>ResolveTranslation(s,t));
        quickWindow = popup;
        ModelButton.IsEnabled = TranslateButton.IsEnabled = false;
        popup.Closed += (_, _) =>
        {
            if (ReferenceEquals(quickWindow, popup)) quickWindow = null;
            lastModelUse=DateTime.UtcNow;
            ModelButton.IsEnabled = active is null;
            RefreshPrimaryAction();
            if (closing) Dispatcher.BeginInvoke((Action)Close);
        };
        popup.Show();
        popup.Activate();
    }
    private async Task OpenQuickSetup(QuickWindow popup,QuickSetupRequest request)
    {
        if(closing||modal||active!=null||!ReferenceEquals(quickWindow,popup))return;
        // Transfer only idle runtime ownership, never the main result/history
        // or the quick draft. The popup reappears after the owned setup sheet.
        popup.Hide();modal=true;
        try{
            await voiceOutput.Unload();await UnloadVoxAsync();await recognizer.UnloadAsync();await tinyRecognizer.UnloadAsync();await nemoRecognizer.UnloadAsync();await index.UnloadAsync();
            if(closing)return;
            ShowKatWindow();
            new DesktopPanels(this,request.Source=="auto"&&request.Voice&&!RecognitionRoute.ReadyAutomaticLanguage(runtimePrefs.Recognition,recognizer)?"Speech recognition":"Quick setup",quickSetup:request).ShowDialog();
        }finally{
            modal=false;if(!closing&&ReferenceEquals(quickWindow,popup)){popup.RefreshRecognitionChoice(runtimePrefs.Recognition);popup.Show();popup.Activate();}
            RefreshVoiceOutput();UpdateAccuracy();
        }
    }
    private bool waitingForImage;
    private async Task CloseAfterImage(ImagePreviewSurface surface)
    {
        waitingForImage=true;
        await surface.StopAsync();
        // Stop may complete inline during the first close request.
        await Dispatcher.InvokeAsync(()=>{waitingForImage=false;Close();});
    }
    protected override void OnClosing(CancelEventArgs e)
    {
        if(voiceOutput.Playing){closing=true;e.Cancel=true;voiceOutput.Stop();return;}
        if (quickWindow is not null)
        {
            closing = true; e.Cancel = true; quickWindow.Close(); return;
        }
        if (active != null) { closing = true; active.Cancel(); e.Cancel = true; return; }
        if(inlineImage is {IsBusy:true} surface){
            closing=true;e.Cancel=true;
            if(!waitingForImage)_=CloseAfterImage(surface);
            return;
        }
        if(IsVoxWarming){closing=true;CancelVoxWarmup();e.Cancel=true;return;}
        closing = true;
        idleTimer.Stop();updateTimer.Stop();Updates.Cancel();
        tray?.Dispose();
        quickHotkey?.Dispose();
        regionHotkey?.Dispose();
        voiceOutput.Dispose();
        recognizer.Dispose();tinyRecognizer.Dispose();nemoRecognizer.Dispose();
        index.Dispose();
        plan.Dispose();
        engine.Dispose();
        base.OnClosing(e);
    }
}
