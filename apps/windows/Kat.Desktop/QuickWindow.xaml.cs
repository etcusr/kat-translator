using Kat.Core;
using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;

namespace Kat.Desktop;

internal sealed record QuickSetupRequest(string Source,string Target,bool Voice,bool Accurate,bool RequiresTranslation);

public partial class QuickWindow : Window
{
    private readonly VoxTranslator engine;
    private readonly WhisperRecognizer recognizer;
    private readonly TinyRecognizer? tiny;
    private readonly NemoRecognizer? nemo;
    private string recognition;
    private readonly PlanConnection? plan;
    private TranslationAccess access;
    private bool approved;
    private readonly TranslationAccess speechAccess;
    private readonly bool speechApproved;
    private readonly Func<bool> remoteConnected;
    private readonly Func<string,Language,Language,Action<string?>?,CancellationToken,Task<PlanTextResult>>? remoteTranslate;
    private readonly Func<QuickSetupRequest,Task>? requestSetup;
    private readonly Func<bool>? localModelPresent;
    private bool setupRunning;
    private readonly IndexTranslator? index;
    private readonly Func<IndexTranslator,CancellationToken,Task<string>> indexLoader;
    private readonly bool useIndex;
    private readonly Func<string,string,TranslationModelDecision?>? translationResolver;
    private readonly bool broadLanguages;
    private readonly bool speechUseIndex;
    private readonly VoiceOutput? voiceOutput;
    private readonly int recordingLimitSeconds;
    private readonly Action<PipelineSnapshot>? reportPipeline;
    private string? finalLanguage,finalSourceChoice;
    private Guid? finalSpeechHistoryId;
    private bool lastOnline;
    private readonly bool hasSpeechRuntime;
    private readonly Func<RecordingSession> makeRecording;
    private RecordingSession? recording;
    private readonly bool holdToRecord;
    private readonly HoldRecordingGesture holdRecording;
    private readonly bool startedWithSelection,externalLaunch;
    private readonly HotkeyPreferences shortcuts;
    private readonly string? initialSourceCode,initialTargetCode;
    private readonly bool initialAutoCopy;
    private bool automaticSpeech;
    private bool speakingResult;
    private readonly bool initialAutomaticSpeech;
    private readonly double? initialPositionX,initialPositionY;
    private readonly QuickPreferences preferences;
    private readonly Rect initialWork;
    private readonly Size initialSize;
    private double? positionX,positionY;
    private Rect? liveFrame,liveWork;
    private HwndSource? geometrySource;
    private bool displayChanged;
    private CancellationTokenSource? active;
    private string? finalText;
    private bool closing;
    private int generation;

    internal QuickWindow(VoxTranslator engine, WhisperRecognizer recognizer, bool hasSpeechRuntime, string? selected, Language? defaultSource, Language? defaultTarget, Func<RecordingSession>? makeRecording=null,PlanConnection? plan=null,TranslationAccess access=TranslationAccess.Offline,bool approved=false,IndexTranslator? index=null,bool useIndex=false,VoiceOutput? voiceOutput=null,Func<IndexTranslator,CancellationToken,Task<string>>? indexLoader=null,int recordingLimitSeconds=120,TinyRecognizer? tiny=null,string recognition="Whisper",NemoRecognizer? nemo=null,Action<PipelineSnapshot>? reportPipeline=null,bool holdToRecord=false,bool externalLaunch=false,HotkeyPreferences? shortcuts=null,TranslationAccess voiceAccess=TranslationAccess.Offline,bool voiceApproved=false,
        Func<bool>? remoteConnected=null,Func<string,Language,Language,Action<string?>?,CancellationToken,Task<PlanTextResult>>? remoteTranslate=null,
        Func<QuickSetupRequest,Task>? requestSetup=null,Func<bool>? localModelPresent=null,bool? voiceUseIndex=null,TranslationModelPreference? translationPreference=null,Func<string,string,TranslationModelDecision?>? translationResolver=null)
    {
        this.shortcuts=shortcuts??HotkeyPreferences.Load();this.externalLaunch=externalLaunch;this.holdToRecord=holdToRecord;this.reportPipeline=reportPipeline;this.tiny=tiny;this.nemo=nemo;this.recognition=recognition;this.recordingLimitSeconds=recordingLimitSeconds;this.indexLoader=indexLoader??IndexCapability.LoadForTranslationAsync;this.voiceOutput=voiceOutput;this.plan=plan;this.access=useIndex?TranslationAccess.Offline:access;this.approved=approved;this.index=index;this.useIndex=translationPreference.HasValue?translationPreference==TranslationModelPreference.Index9B:useIndex;this.translationResolver=translationResolver;
        broadLanguages=translationResolver!=null?IndexTranslator.RuntimeAvailable:useIndex;
        if(translationResolver!=null)this.access=access;
        speechAccess=VoiceTranslationAccess.Effective(voiceAccess);speechApproved=voiceApproved;speechUseIndex=speechAccess==TranslationAccess.Offline&&(voiceUseIndex??useIndex);
        this.remoteConnected=remoteConnected??(()=>plan?.Connected==true);this.remoteTranslate=remoteTranslate??(plan==null?null:plan.TranslateTextAsync);this.requestSetup=requestSetup;this.localModelPresent=localModelPresent;
        this.engine = engine;this.recognizer=recognizer;this.hasSpeechRuntime=hasSpeechRuntime;this.makeRecording=makeRecording??(()=>new RecordingSession(recordingLimitSeconds));
        startedWithSelection = !string.IsNullOrWhiteSpace(selected);
        preferences = QuickPreferences.Load(this.useIndex);
        InitializeComponent();
        QuickShortcutHint.Text=this.shortcuts.Submit is {} submit?"Ctrl+V · "+submit:"Ctrl+V";
        holdRecording=new(this,QuickMic,()=>this.holdToRecord,()=>recording!=null,
            ()=>RecordClicked(QuickMic,new RoutedEventArgs()),()=>RecordClicked(QuickMic,new RoutedEventArgs()),()=>CancelClicked(QuickMic,new RoutedEventArgs()));
        automaticSpeech=preferences.AutomaticSpeech??true;initialAutomaticSpeech=automaticSpeech;
        if(voiceOutput!=null){voiceOutput.Changed+=RefreshSpeak;Closed+=(_,_)=>{voiceOutput.Changed-=RefreshSpeak;if(speakingResult)voiceOutput.Stop();};}
        var languages=broadLanguages?IndexLanguages.All:VoxPackage.Languages;
        QuickSourceLanguage.ItemsSource=TextLanguageDetector.Available?new[]{TextLanguageDetector.Automatic}.Concat(languages):languages;
        QuickTargetLanguage.ItemsSource=languages;
        QuickSourceLanguage.SelectedItem = TextLanguageDetector.Available&&(preferences.Source=="auto"||(preferences.Source is null&&defaultSource?.Code=="auto"))?TextLanguageDetector.Automatic:Pick(languages,preferences.Source, defaultSource?.Code=="auto"?null:defaultSource, "en");
        QuickTargetLanguage.SelectedItem = Pick(languages,preferences.Target, defaultTarget, "ru");
        QuickAutoCopy.IsChecked = preferences.AutoCopy;
        initialSourceCode=(QuickSourceLanguage.SelectedItem as Language)?.Code;
        initialTargetCode=(QuickTargetLanguage.SelectedItem as Language)?.Code;
        initialAutoCopy=QuickAutoCopy.IsChecked==true;
        QuickSourceText.Text = selected ?? "";
        QuickSourcePanel.IsExpanded = externalLaunch||!startedWithSelection;
        if(!QuickSourcePanel.IsExpanded)MinHeight=140;else MinHeight=300;
        QuickSourcePanel.Expanded+=(_,_)=>ShowEditor();
        QuickSourcePanel.Collapsed+=(_,_)=>{QuickExpandSource.Visibility=Visibility.Visible;QuickFooter.Visibility=Visibility.Collapsed;MinHeight=140;};
        QuickExpandSource.Visibility=QuickSourcePanel.IsExpanded?Visibility.Collapsed:Visibility.Visible;
        QuickFooter.Visibility=QuickSourcePanel.IsExpanded?Visibility.Visible:Visibility.Collapsed;
        QuickSourceText.TextChanged+=(_,_)=>{InvalidateResult();QuickPlaceholder.Visibility=string.IsNullOrEmpty(QuickSourceText.Text)?Visibility.Visible:Visibility.Collapsed;QuickTranslate.IsEnabled=active==null&&!string.IsNullOrWhiteSpace(QuickSourceText.Text);};
        QuickPlaceholder.Visibility=string.IsNullOrEmpty(QuickSourceText.Text)?Visibility.Visible:Visibility.Collapsed;
        QuickTranslate.IsEnabled=!string.IsNullOrWhiteSpace(QuickSourceText.Text);
        RefreshSpeak();
        UpdateMic(false);RefreshQuickAccess();
        QuickTargetLanguage.SelectionChanged+=(_,_)=>{InvalidateResult(pairOnly:true);UpdateMic(active!=null);RefreshSpeak();};
        QuickTargetLanguage.UserSelected+=async(_,_)=>{if(!QuickSourcePanel.IsExpanded)await Run();};
        QuickSourceLanguage.UserSelected+=async(_,_)=>{if(!QuickSourcePanel.IsExpanded)await Run();};
        QuickSourceLanguage.SelectionChanged+=(_,_)=>{InvalidateResult(pairOnly:true);UpdateMic(active!=null);QuickSwap.IsEnabled=active==null&&(QuickSourceLanguage.SelectedItem as Language)?.Code!="auto";};
        QuickSwap.IsEnabled=(QuickSourceLanguage.SelectedItem as Language)?.Code!="auto";
        initialWork=SystemParameters.WorkArea;
        positionX=QuickGeometry.Valid(preferences.PositionX)?preferences.PositionX:null;
        positionY=QuickGeometry.Valid(preferences.PositionY)?preferences.PositionY:null;
        initialPositionX=positionX;initialPositionY=positionY;
        initialSize=startedWithSelection?QuickGeometry.SelectionSize(selected!,initialWork,MinWidth,MinHeight):
            new Size(QuickPreferences.Clamp(preferences.Width,MinWidth,initialWork.Width-24),
                     QuickPreferences.Clamp(preferences.Height,MinHeight,initialWork.Height-24));
        Width=initialSize.Width;Height=initialSize.Height;
        var origin=QuickGeometry.Place(initialWork,initialSize,positionX,positionY);
        WindowStartupLocation=WindowStartupLocation.Manual;Left=origin.X;Top=origin.Y;
        bool initialized = false;
        Loaded += async (_, _) =>
        {
            if (initialized) return;
            initialized = true;
            if (startedWithSelection&&!externalLaunch) await Run();
            else if(startedWithSelection){QuickStatus.Text=UiText.T("Text opened. Review it and press Translate.");QuickSourceText.Focus();}
            else { QuickStatus.Text = this.access==TranslationAccess.Offline?UiText.T("Enter text to translate offline."):this.access==TranslationAccess.Automatic?UiText.T("Enter text · Auto (ChatGPT or offline)."):UiText.T("Enter text · Online (ChatGPT)."); QuickSourceText.Focus(); }
        };
    }

    private void ExpandSource(object sender,RoutedEventArgs e)
    {
        QuickSourcePanel.IsExpanded=true;
        QuickSourceText.Focus();
    }

    private void ShowEditor()
    {
        QuickExpandSource.Visibility=Visibility.Collapsed;
        QuickFooter.Visibility=Visibility.Visible;
        QuickCancel.Visibility=active!=null?Visibility.Visible:Visibility.Collapsed;
        MinHeight=300;
        if(!startedWithSelection||WindowState!=WindowState.Normal)return;
        // Make room for the original and the action row on the window's current
        // monitor. Programmatic expansion must not overwrite the saved position.
        var work=KatDialog.WorkArea(this);
        double height=Math.Min(Math.Max(Height,initialSize.Height+148),Math.Max(MinHeight,work.Height-2*QuickGeometry.Inset));
        double top=work.Top+QuickGeometry.Inset;
        Top=Math.Clamp(Top,top,Math.Max(top,work.Bottom-QuickGeometry.Inset-height));
        Height=height;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        geometrySource=HwndSource.FromHwnd(new WindowInteropHelper(this).Handle);
        geometrySource?.AddHook(GeometryMessage);
    }
    private Rect GeometryFrame()=>new(Left,Top,ActualWidth,ActualHeight);
    private nint GeometryMessage(nint hwnd,int message,nint wparam,nint lparam,ref bool handled)
    {
        const int EnterMove=0x0231,ExitMove=0x0232,DisplayChange=0x007e,DpiChange=0x02e0;
        if(message is DisplayChange or DpiChange){if(IsLoaded)displayChanged=true;liveFrame=null;liveWork=null;}
        if(message==EnterMove&&WindowState==WindowState.Normal){liveFrame=GeometryFrame();liveWork=SystemParameters.WorkArea;}
        else if(message==ExitMove){
            if(liveFrame is Rect before&&liveWork is Rect work){
                var after=GeometryFrame();
                if(work==SystemParameters.WorkArea&&WindowState==WindowState.Normal&&
                   (Math.Abs(after.Left-before.Left)>1||Math.Abs(after.Top-before.Top)>1)&&
                   QuickGeometry.Normalize(work,after,positionX,positionY) is Point relative)
                {positionX=relative.X;positionY=relative.Y;}
            }
            liveFrame=null;liveWork=null;
        }
        return 0;
    }
    private void RefreshQuickAccess()
    {
        var accent=(System.Windows.Media.Brush)FindResource("Accent");
        var dark=new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(25,25,25));
        foreach(var (button,mode) in new[]{(QuickAccessOffline,TranslationAccess.Offline),(QuickAccessAuto,TranslationAccess.Automatic),(QuickAccessOnline,TranslationAccess.Online)}){
            bool selected=access==mode;
            button.Background=selected?accent:dark;button.Foreground=selected?dark:System.Windows.Media.Brushes.White;
            button.IsEnabled=active==null&&(mode==TranslationAccess.Offline||(!useIndex||translationResolver!=null)&&plan!=null);
            System.Windows.Automation.AutomationProperties.SetItemStatus(button,selected?UiText.T("Selected mode"):"");
        }
        QuickAccessAuto.ToolTip=useIndex&&translationResolver==null?UiText.T("Index accuracy mode remains offline."):UiText.T("Try ChatGPT when signed in, otherwise verified offline model");
        QuickAccessOnline.ToolTip=useIndex&&translationResolver==null?UiText.T("Index accuracy mode remains offline."):UiText.T("Explicit ChatGPT translation");
    }
    private void QuickAccessClicked(object sender,RoutedEventArgs e)
    {
        if(active!=null||closing)return;
        var requested=sender==QuickAccessOffline?TranslationAccess.Offline:sender==QuickAccessAuto?TranslationAccess.Automatic:TranslationAccess.Online;
        if(requested!=TranslationAccess.Offline&&(useIndex&&translationResolver==null||plan==null))return;
        if(requested==TranslationAccess.Online&&!RemotePair((QuickSourceLanguage.SelectedItem as Language)?.Code??"",(QuickTargetLanguage.SelectedItem as Language)?.Code??"")){QuickStatus.Text=UiText.T("Choose a supported online language pair.");return;}
        if(requested!=TranslationAccess.Offline&&!approved){
            var consent=UiText.T("Online quick translation sends only selected or entered text to ChatGPT. Auto uses the verified offline model when unavailable. Voice remains local. Allow text transfer for this quick window?");
            if(KatDialog.Show(this,consent,UiText.T("Online translation"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
            approved=true;
        }
        if(requested==TranslationAccess.Online){
            try{
                if(plan==null||!plan.Connected){QuickStatus.Text=UiText.T("Sign in to ChatGPT in main Kat. Current quick mode retained.");return;}
            }catch(PlanException ex){QuickStatus.Text=UiText.T(ex.Message);return;}
        }
        access=requested;RefreshQuickAccess();
        // Mode affects only the next explicit translation. Never send or
        // discard the selected/entered text and existing result on a switch.
        QuickStatus.Text=UiText.T(requested switch{
            TranslationAccess.Offline=>"Next quick text translation · Offline",
            TranslationAccess.Automatic=>"Next quick text translation · Auto",
            _=>"Next quick text translation · Online (ChatGPT)"
        });
    }

    private static Language Pick(IReadOnlyList<Language> languages,string? saved, Language? fallback, string code) =>
        languages.FirstOrDefault(l=>l.Code==saved)??languages.FirstOrDefault(l=>l.Code==fallback?.Code)??languages.First(l=>l.Code==code);

    // Keep an unchanged result on cancellation or retry, but never restore it
    // over a different draft. Recognition previews write the editor while busy.
    private void InvalidateResult(bool pairOnly=false)
    {
        if(active!=null||finalText==null)return;
        if(pairOnly&&finalSourceChoice==(QuickSourceLanguage.SelectedItem as Language)?.Code&&
            finalLanguage==(QuickTargetLanguage.SelectedItem as Language)?.Code)return;
        if(speakingResult)voiceOutput?.Stop();
        finalText=finalSourceChoice=finalLanguage=null;finalSpeechHistoryId=null;
        QuickResultText.Clear();QuickStatus.Text="";
        QuickShare.IsEnabled=QuickCopy.IsEnabled=false;
        QuickCopy.Visibility=QuickCopied.Visibility=Visibility.Collapsed;
    }

    internal void RefreshRecognitionChoice(string choice)
    {
        recognition=choice;
        UpdateMic(active!=null);
    }

    private void RefreshSpeak()
    {
        var target=(QuickTargetLanguage.SelectedItem as Language)?.Code??"";
        bool supported=voiceOutput!=null&&SpeechService.RuntimeAvailable&&SpeechVoicePackage.Supports(target);
        bool ready=supported&&SpeechVoicePackage.Installed;
        bool enabled=automaticSpeech&&ready;
        QuickSpeak.IsEnabled=ready||speakingResult&&voiceOutput?.Playing==true;
        KatIcon.Set(QuickSpeak,enabled?"Speaker":"SpeakerOff",19);
        QuickSpeak.Foreground=(System.Windows.Media.Brush)FindResource(enabled?"Accent":"Muted");
        QuickSpeak.ToolTip=UiText.T(!supported?"Offline voice unavailable":!ready?"Install verified offline voices in Settings":"Speak automatically");
        System.Windows.Automation.AutomationProperties.SetItemStatus(QuickSpeak,enabled?UiText.T("Enabled"):UiText.T("Disabled"));
    }
    private void QuickSpeakClicked(object sender,RoutedEventArgs e)
    {
        if(voiceOutput==null||!QuickSpeak.IsEnabled)return;
        automaticSpeech=!automaticSpeech;if(!automaticSpeech&&speakingResult)voiceOutput.Stop();RefreshSpeak();
    }
    private void QuickCloseClicked(object sender,RoutedEventArgs e)=>Close();
    private void Busy(bool busy)
    {
        if(busy)voiceOutput?.Stop();RefreshSpeak();
        QuickSourceLanguage.IsEnabled = QuickTargetLanguage.IsEnabled = !busy;
        QuickSwap.IsEnabled=!busy&&(QuickSourceLanguage.SelectedItem as Language)?.Code!="auto";
        QuickSourceText.IsReadOnly = busy;
        QuickAutoCopy.IsEnabled=!busy;QuickTranslate.Visibility=busy?Visibility.Collapsed:Visibility.Visible;QuickTranslate.IsEnabled=!busy&&!string.IsNullOrWhiteSpace(QuickSourceText.Text);
        QuickCancel.IsEnabled = busy;QuickCancel.Visibility=busy&&QuickSourcePanel.IsExpanded?Visibility.Visible:Visibility.Collapsed;if(busy)QuickCopied.Visibility=Visibility.Collapsed;
        RefreshQuickAccess();UpdateMic(busy);
        QuickCopy.IsEnabled = !busy && finalText is not null;QuickCopy.Visibility=QuickCopy.IsEnabled?Visibility.Visible:Visibility.Collapsed;QuickShare.IsEnabled=!busy&&NativeShare.Available&&finalText!=null;
        QuickResultText.IsHitTestVisible = QuickResultText.Focusable = !busy;
    }

    private static bool RemotePair(string from,string to)=>(from=="auto"||VoxPackage.Supports(from))&&VoxPackage.Supports(to);
    private TranslationModelDecision? Resolve(string from,string to,bool requestedIndex)
    {
        if(translationResolver!=null)return translationResolver(from,to);
        var backend=requestedIndex?TranslationBackend.Index9B:TranslationBackend.VoxNexus;
        return TranslationModelRouting.Supports(backend,from,to)?new(backend,LocalTranslationPresent(requestedIndex)):null;
    }
    private bool SpeechPair(string from,string to)=>from!=to&&RecognitionRoute.Supports(recognition,from)&&
        (speechAccess==TranslationAccess.Online?RemotePair(from,to):Resolve(from,to,speechUseIndex)!=null);
    private bool LocalTranslationPresent(bool accurate){
        if(localModelPresent!=null)return localModelPresent();
        if(accurate)return IndexCapability.Status().ready;
        try{var file=new FileInfo(VoxPackage.InstalledPath);return file.Exists&&file.Length==VoxPackage.Bytes&&!file.Attributes.HasFlag(FileAttributes.ReparsePoint);}
        catch(Exception e) when(e is IOException or UnauthorizedAccessException){return false;}
    }
    private async Task OpenRequiredSetup(Language from,Language to,bool voice,bool local){
        if(!voice)QuickSourcePanel.IsExpanded=true;
        QuickStatus.Text=UiText.T("Open Quick setup in Kat to prepare the required models.");
        if(requestSetup==null||setupRunning)return;
        setupRunning=true;UpdateMic(true);QuickTranslate.IsEnabled=false;
        try{await requestSetup(new(from.Code,to.Code,voice,local&&Resolve(from.Code,to.Code,voice?speechUseIndex:useIndex)?.Backend==TranslationBackend.Index9B,local));}
        catch(Exception){QuickStatus.Text=UiText.T("Could not open Quick setup.");}
        finally{setupRunning=false;UpdateMic(false);RefreshSpeak();QuickTranslate.IsEnabled=active==null&&!string.IsNullOrWhiteSpace(QuickSourceText.Text);}
    }
    private void UpdateMic(bool busy)
    {
        string from=(QuickSourceLanguage.SelectedItem as Language)?.Code??"",to=(QuickTargetLanguage.SelectedItem as Language)?.Code??"";
        bool pair=SpeechPair(from,to);
        bool ready=RecognitionRoute.Ready(recognition,from,recognizer,tiny,nemo)&&(!VoiceTranslationAccess.RequiresLocal(speechAccess)||Resolve(from,to,speechUseIndex) is {Ready:true});
        QuickMic.IsEnabled=recording is not null || (!busy&&!setupRunning&&hasSpeechRuntime&&pair&&(ready||requestSetup!=null));
        KatIcon.Set(QuickMic,recording is null?"Mic":"Stop",19);
        System.Windows.Automation.AutomationProperties.SetName(QuickMic,recording is null?UiText.T("Record voice locally"):UiText.T("Stop and translate voice"));
        QuickMic.ToolTip=recording is not null?UiText.T("Stop and translate"):!pair?UiText.T(from=="auto"?"Automatic speech language requires Whisper or automatic recognition. Choose a language or change recognition in Settings.":"Choose a supported explicit speech pair."):!ready?UiText.T("Open Quick setup in Kat to prepare the required models."):UiText.T(holdToRecord?"Hold the microphone button or Space; release to stop. Escape discards.":"Record voice locally");
        System.Windows.Automation.AutomationProperties.SetHelpText(QuickMic,QuickMic.ToolTip?.ToString()??"");
    }

    private async void RecordClicked(object sender,RoutedEventArgs e)
    {
        // The global shortcut never begins capture. Only this visible button
        // explicitly starts input; another click stops, Escape/Cancel discards.
        if(recording is not null){recording.RequestStop();QuickMic.IsEnabled=false;QuickStatus.Text=UiText.T("Stopping recording…");return;}
        if(active!=null||closing||setupRunning||!hasSpeechRuntime)return;
        if(QuickSourceLanguage.SelectedItem is not Language from||QuickTargetLanguage.SelectedItem is not Language to||!SpeechPair(from.Code,to.Code))return;
        try{VoiceTranslationAccess.CheckBeforeCapture(speechAccess,speechApproved,remoteConnected);}
        catch(PlanException failure){QuickStatus.Text=UiText.T(failure.Message);return;}
        bool local=VoiceTranslationAccess.RequiresLocal(speechAccess);
        if(!RecognitionRoute.Ready(recognition,from.Code,recognizer,tiny,nemo)||local&&Resolve(from.Code,to.Code,speechUseIndex) is not {Ready:true}){
            await OpenRequiredSetup(from,to,true,local);return;
        }
        recording=makeRecording();
        await Run(recording);
    }

    private async Task Run(RecordingSession? capture=null)
    {
        if (active is not null || closing||setupRunning) return;
        var requestAccess=capture==null?access:speechAccess;bool requestApproved=capture==null?approved:speechApproved;bool requestAccurate=capture==null?useIndex:speechUseIndex;
        if (QuickSourceLanguage.SelectedItem is not Language source || QuickTargetLanguage.SelectedItem is not Language target ||
            (capture is null&&string.IsNullOrWhiteSpace(QuickSourceText.Text)))
        { recording=null;UpdateMic(false);QuickStatus.Text = UiText.T("Choose both languages and enter text."); return; }
        if(requestAccess==TranslationAccess.Online&&!RemotePair(source.Code,target.Code)){QuickSourcePanel.IsExpanded=true;QuickStatus.Text=UiText.T("Choose a supported online language pair.");return;}
        if(requestAccess==TranslationAccess.Automatic&&!RemotePair(source.Code,target.Code))requestAccess=TranslationAccess.Offline;
        if(capture!=null&&requestAccess==TranslationAccess.Offline&&Resolve(source.Code,target.Code,requestAccurate) is not {Ready:true}){
            recording=null;UpdateMic(false);await OpenRequiredSetup(source,target,true,true);return;
        }
        bool needsSetup=false;
        string original = QuickSourceText.Text;bool wasExpanded=QuickSourcePanel.IsExpanded;
        string? previous = finalText;bool previousOnline=lastOnline;bool committed=false;string? previousLanguage=finalLanguage;Guid? previousSpeechId=finalSpeechHistoryId;
        var trace=new PipelineTrace();int ticket = ++generation;
        var token = new CancellationTokenSource();
        active = token;
        Busy(true);
        QuickResultText.Clear();
        QuickStatus.Text = UiText.T("Preparing local model…");
        string? actualSpeech=null;string backend="VoxNexus";float[]? retainedPcm=null;
        try
        {
            bool automaticSpeechLanguage=capture!=null&&source.Code=="auto";
            bool fellBack=false;int previewVersion=0;
            LiveVoiceResult? completed=null;
            if(capture is not null)
            {
                if(index!=null)await index.UnloadAsync();
                QuickStatus.Text=UiText.T("Starting local input… Cancel discards.");
                CapturedSpeech? speech;
                async Task<CapturedSpeech?> Acquire()
                {
                    try{
                        using var recordingStage=trace.Measure("Record input");
                        return await capture.StartAsync(()=>Dispatcher.BeginInvoke((Action)(()=>{
                            if(active==token&&recording==capture&&!token.IsCancellationRequested&&QuickMic.IsEnabled)
                                QuickStatus.Text=string.Format(UiText.T(holdRecording.IsHolding?"Recording locally · Release to stop or Escape to discard (max {0} s)":"Recording locally · Stop and translate or Cancel (max {0} s)"),recordingLimitSeconds);
                        })),token.Token);
                    }finally{
                        recording=null;holdRecording.Complete();UpdateMic(true);
                        if(!token.IsCancellationRequested)QuickStatus.Text=UiText.T("Recognizing locally…");
                    }
                }
                void Preview(LiveVoiceResult draft)
                {
                    if(committed||closing||active!=token||token.IsCancellationRequested)return;
                    QuickSourcePanel.IsExpanded=true;QuickCancel.Visibility=Visibility.Visible;
                    QuickSourceText.Text=draft.Speech.Text;QuickSourceText.ScrollToEnd();
                    if(!string.IsNullOrEmpty(draft.Translation)){
                        trace.FirstOutput();QuickResultText.Text=draft.Translation;QuickResultText.ScrollToEnd();
                    }
                }
                (speech,completed)=await RecognitionRoute.RunLive(capture,Acquire,recognition,recognizer,tiny,nemo,index,
                    source,target,false,requestAccess,decision=>actualSpeech=UiText.SpeechDecision(decision,recognition=="Auto"),
                    (text,from,to,cancel)=>TranslateLocal(text,from,to,cancel,true),Preview,token.Token);
                token.Token.ThrowIfCancellationRequested();
                if(speech is null)
                {
                    finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";QuickStatus.Text=UiText.T("No audio recorded.");return;
                }
                if(completed==null&&QuickResultText.Text.Length!=0){
                    QuickResultText.Clear();QuickSourceText.Text=original;
                    if(index!=null)await index.UnloadAsync();
                }
                string? transcript;
                using(trace.Measure("Local speech recognition")){
                    if(completed!=null){
                        transcript=completed.Speech.Text;
                        if(automaticSpeechLanguage){
                            actualSpeech=UiText.T("Whisper · automatic speech language");
                            source=VoxPackage.Languages.Single(l=>l.Code==completed.Speech.Language);
                        }
                    }else if(automaticSpeechLanguage){
                        actualSpeech=UiText.T("Whisper · automatic speech language");QuickStatus.Text=UiText.T("Recognizing locally…")+" · "+actualSpeech;
                        var detected=await RecognitionRoute.RunAutomaticLanguage(recognition,recognizer,tiny,nemo,speech,token.Token);
                        if(detected!=null)source=VoxPackage.Languages.Single(l=>l.Code==detected.Language);
                        transcript=detected?.Text;
                    }else transcript=await LongRecordingRecognition.Run(speech,(samples,cancel)=>RecognitionRoute.Run(recognition,recognizer,tiny,samples,source.Code,cancel,nemo,decision=>{actualSpeech=UiText.SpeechDecision(decision,recognition=="Auto");QuickStatus.Text=UiText.T("Recognizing locally…")+" · "+actualSpeech;}),token.Token);
                }
                token.Token.ThrowIfCancellationRequested();
                if(string.IsNullOrWhiteSpace(transcript))
                {
                    finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";QuickStatus.Text=UiText.T("No speech recognized.")+" · "+actualSpeech;return;
                }
                retainedPcm=speech.Samples;QuickSourceText.Text=transcript;
                QuickSourcePanel.IsExpanded=true;
            }
            string input=QuickSourceText.Text;
            var selectedSource=source;bool automatic=source.Code=="auto";
            TranslationTextProbe probe=default;
            if(capture==null){
                bool detecting=automatic&&requestAccess!=TranslationAccess.Online;
                if(detecting)QuickStatus.Text=UiText.T("Detecting language locally…");
                using(detecting?trace.Measure("Language detection"):null)
                    probe=await TranslationModelRouting.ProbeTextAsync(input,source,target,requestAccess,broadLanguages,token.Token);
                requestAccess=probe.Access;
            }
            void Draft(string? text,int version)=>Dispatcher.BeginInvoke((Action)(()=>{
                if(generation==ticket&&active==token&&!token.IsCancellationRequested&&version==previewVersion){if(!string.IsNullOrWhiteSpace(text))trace.FirstOutput();QuickResultText.Text=text??"";}
            }));
            async Task<string> Local(CancellationToken cancel)
            {
                source=selectedSource;
                if(automatic)
                {
                    source=probe.LocalSource??throw new InvalidDataException("Cannot confidently detect a supported source. Choose the source language manually.");
                }
                if(probe.Passthrough){requestAccurate=false;backend=source.Code+" → "+target.Code;return input;}
                if(completed?.Translation is { } translated)return translated;
                return await TranslateLocal(input,source,target,cancel,false);
            }
            async Task<string> TranslateLocal(string text,Language from,Language to,CancellationToken cancel,bool live)
            {
                var actual=Resolve(from.Code,to.Code,requestAccurate);
                if(actual is not {Ready:true}){needsSetup=capture==null;throw new PlanException(PlanProblem.NoLocalModel);}
                requestAccurate=actual.Value.Backend==TranslationBackend.Index9B;
                if(requestAccurate)
                {
                    if(index==null)throw new PlanException(PlanProblem.NoLocalModel);
                    using(trace.Measure("Model preparation")){if(voiceOutput!=null)await voiceOutput.Unload();await engine.UnloadAsync();await recognizer.UnloadAsync();if(tiny!=null)await tiny.UnloadAsync();if(nemo!=null)await nemo.UnloadAsync();
                    await indexLoader(index,cancel);}backend="Index9B · "+index.ActiveBackend;if(!live)QuickStatus.Text=UiText.T("Draft translation · Index9B offline");
                    int ix=++previewVersion;using var ixInference=trace.Measure("Local translation");return await index.TranslateAsync(text,from.Code,to.Code,d=>{if(!live)Draft(d,ix);},cancel);
                }
                if(!File.Exists(VoxPackage.InstalledPath))throw new PlanException(PlanProblem.NoLocalModel);
                using(trace.Measure("Model preparation")){if(index!=null)await index.UnloadAsync();
                await engine.LoadAsync(VoxPackage.InstalledPath,cancel);}backend="VoxNexus";
                if(!live)QuickStatus.Text=fellBack?UiText.T("Auto fallback · Draft translation · Offline"):UiText.T("Draft translation · Offline");
                int version=++previewVersion;using var inference=trace.Measure("Local translation");
                return await engine.TranslateAsync(text,from.Code,to.Code,d=>{if(!live)Draft(d,version);},cancel);
            }
            async Task<string> Network(CancellationToken cancel)
            {
                if(remoteTranslate==null||!remoteConnected())throw new PlanException(PlanProblem.SignedOut);
                QuickStatus.Text=UiText.T("Draft translation · ChatGPT");
                int version=++previewVersion;
                using var network=trace.Measure("Online request");var translation=await remoteTranslate(input,selectedSource,target,d=>Draft(d,version),cancel);backend="ChatGPT · "+translation.Model;
                source=VoxPackage.Languages.Single(l=>l.Code==translation.Language);
                return translation.Translation;
            }
            async Task<string> SpeechNetwork(string recognized,Language from,Language to,CancellationToken cancel)
            {
                if(remoteTranslate==null||!remoteConnected())throw new PlanException(PlanProblem.SignedOut);
                QuickStatus.Text=UiText.T("Draft translation · ChatGPT");int version=++previewVersion;
                using var network=trace.Measure("Online request");
                var translation=await remoteTranslate(recognized,from,to,d=>Draft(d,version),cancel);backend="ChatGPT · "+translation.Model;
                return translation.Translation;
            }
            // Separate Voice authorization and exact local ASR transcript.
            // Auto in Voice is strictly local, never a hidden online fallback.
            var route=capture!=null
                ?await VoiceTranslationAccess.TranslateAsync(requestAccess,requestApproved,input,source,target,SpeechNetwork,Local,token.Token)
                :await PlanRouting.TextAsync(requestAccess,requestApproved,Network,Local,
                    ()=>{previewVersion++;trace.ResetFirst();fellBack=true;QuickResultText.Clear();QuickStatus.Text=UiText.T("ChatGPT unavailable · verified offline fallback…");},token.Token);
            token.Token.ThrowIfCancellationRequested();string result=route.result;lastOnline=route.online;
            finalText=result;finalLanguage=target.Code;QuickResultText.Text=result;
            QuickStatus.Text=UiText.T("Translation complete · ")+(lastOnline?UiText.T("Online"):UiText.T("Offline"));
            if(!closing&&QuickAutoCopy.IsChecked==true)CopyComplete();
            if(requestAccurate&&requestAccess==TranslationAccess.Offline)QuickStatus.Text+=" · Index9B "+index?.ActiveBackend;
            if(fellBack)QuickStatus.Text+=UiText.T(" · Auto fallback");
            if(actualSpeech!=null)QuickStatus.Text+=" · "+actualSpeech;
            if(automatic||automaticSpeechLanguage)QuickStatus.Text+=" · "+source.Code+" → "+target.Code;
            reportPipeline?.Invoke(trace.Complete("Quick",actualSpeech is null?backend:actualSpeech+" · "+backend,fellBack,input,result));
            finalSourceChoice=(QuickSourceLanguage.SelectedItem as Language)?.Code;
            committed=true;
            if(retainedPcm!=null){
                ++previewVersion;QuickCancel.IsEnabled=false;
                var history=await LocalHistory.Store.RecordVoiceAsync(source.Code,target.Code,input,result,retainedPcm);
                finalSpeechHistoryId=history.id;
                if(!history.saved)QuickStatus.Text+=UiText.T(" · History unavailable");
            }else if(!LocalHistory.RecordResult("Text",source.Code,target.Code,input,result,null,out finalSpeechHistoryId))
                QuickStatus.Text+=UiText.T(" · History unavailable");
        }
        catch (OperationCanceledException)
        {
            QuickSourceText.Text=original;lastOnline=previousOnline;finalText = previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId; QuickResultText.Text = previous ?? "";
            QuickStatus.Text = UiText.T("Translation cancelled.");
        }
        catch(AutoSpeechUnavailableException)
        {QuickSourceText.Text=original;lastOnline=previousOnline;finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";QuickStatus.Text=UiText.T((QuickSourceLanguage.SelectedItem as Language)?.Code=="auto"?"Automatic speech language requires the verified Whisper model and enough local memory.":"No ready Auto speech model. Install a supported package or free local RAM and commit.");}
        catch(SpeechLanguageUncertainException e)
        {QuickSourceText.Text=original;lastOnline=previousOnline;finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";QuickSourcePanel.IsExpanded=true;QuickStatus.Text=UiText.T(e.Message);}
        catch(IndexInitializationException e)
        {QuickSourceText.Text=original;lastOnline=previousOnline;finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";QuickStatus.Text=UiText.IndexReason(e.Message);}
        catch(PlanException e)
        {
            QuickSourceText.Text=original;lastOnline=previousOnline;finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";QuickStatus.Text=UiText.T(e.Message);
        }
        catch(InvalidDataException e) when(e.Message.StartsWith("Cannot confidently",StringComparison.Ordinal)||e.Message.StartsWith("Index requires",StringComparison.Ordinal))
        {
            QuickSourceText.Text=original;lastOnline=previousOnline;finalText=previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId;QuickResultText.Text=previous??"";
            QuickSourcePanel.IsExpanded=true;QuickStatus.Text=UiText.T(e.Message);
        }
        catch (Exception)
        {
            QuickSourceText.Text=original;lastOnline=previousOnline;finalText = previous;finalLanguage=previousLanguage;finalSpeechHistoryId=previousSpeechId; QuickResultText.Text = previous ?? "";
            QuickStatus.Text = capture is null?UiText.T("Local translation failed. Nothing partial was copied or saved."):UiText.T("Local voice translation failed. Check Windows microphone permissions and models. Nothing partial was copied or saved.");
        }
        finally
        {
            if(capture!=null&&!committed){QuickSourceText.Text=original;QuickSourcePanel.IsExpanded=wasExpanded;}
            // Show the editor and Translate immediately after a failed selection.
            if(capture==null&&!committed&&!closing)QuickSourcePanel.IsExpanded=true;
            recording=null;holdRecording.Complete();
            if (active == token) { active = null; ++generation; }
            token.Dispose();
            Busy(false);RefreshSpeak();
            if (closing) Close();
        }
        if(!closing&&needsSetup)await OpenRequiredSetup(source,target,false,true);
        if(!closing&&automaticSpeech&&voiceOutput!=null&&committed&&finalText!=null&&finalLanguage!=null&&SpeechService.ReadyFor(finalLanguage))
        {
            speakingResult=true;
            try{if(!await voiceOutput.Toggle(finalText,finalLanguage,()=>index?.UnloadAsync()??Task.CompletedTask,finalSpeechHistoryId))QuickStatus.Text+=UiText.T(" · History unavailable");}
            catch(Exception){QuickStatus.Text=UiText.T("Local voice unavailable. Verify offline voices.");}
            finally{speakingResult=false;RefreshSpeak();}
        }
    }

    private void CopyComplete()
    {
        if (finalText is null) return;
        try { Clipboard.SetText(finalText); QuickCopied.Visibility=Visibility.Visible; QuickStatus.Text = UiText.T("Translation copied · ")+(lastOnline?UiText.T("Online"):UiText.T("Offline")); }
        catch (System.Runtime.InteropServices.COMException) { QuickStatus.Text = UiText.T("Clipboard busy. Try Copy again."); }
    }
    private void Swap(object sender, RoutedEventArgs e)
    {
        if (active is not null) return;
        object? from = QuickSourceLanguage.SelectedItem;
        if((from as Language)?.Code=="auto")return;
        QuickSourcePanel.IsExpanded=true;
        QuickSourceLanguage.SelectedItem = QuickTargetLanguage.SelectedItem;
        QuickTargetLanguage.SelectedItem = from;
    }
    private async void TranslateClicked(object sender, RoutedEventArgs e) => await Run();
    private void CancelClicked(object sender, RoutedEventArgs e)
    {
        holdRecording.Complete();var token=active;if(token==null)return;
        // Set the transient state before cooperative cancellation can
        // synchronously restore the completed result and enabled controls.
        QuickCancel.IsEnabled=false;QuickMic.IsEnabled=false;QuickStatus.Text=UiText.T("Cancelling…");
        token.Cancel();
    }
    private void QuickShareClicked(object sender,RoutedEventArgs e){if(active==null&&finalText!=null&&!NativeShare.Show(this,finalText))QuickStatus.Text=UiText.T("Windows sharing is unavailable. Use Copy instead.");}
    private void CopyClicked(object sender, RoutedEventArgs e) { if (active is null) CopyComplete(); }
    private async void SourceKeyDown(object sender, KeyEventArgs e)
    {
        if(!shortcuts.Matches(DesktopShortcutAction.Submit,e))return;
        e.Handled=true;
        if(!e.IsRepeat&&QuickTranslate.IsEnabled)await Run();
    }
    private void WindowKeyDown(object sender, KeyEventArgs e)
    {
        if(!(holdRecording.IsHolding&&e.Key==Key.Escape)&&!shortcuts.Matches(DesktopShortcutAction.Cancel,e))return;
        e.Handled=true;
        if(e.IsRepeat||closing)return;
        if(holdRecording.IsHolding)holdRecording.Abort();
        else if(active==null)Close();
        else if(QuickCancel.IsEnabled)CancelClicked(this,new RoutedEventArgs());
    }
    protected override void OnClosing(CancelEventArgs e)
    {
        if (active is {} pending)
        {
            // Cancel may finish Run inline. In that case this very Close can
            // finish; asking WPF to close again inside OnClosing would throw.
            pending.Cancel();
            if(active!=null){closing=true;e.Cancel=true;return;}
        }
        // Selected-text estimates and a system display clamp never overwrite
        // the last deliberate manual size. Native move/resize messages alone
        // update the normalized position.
        bool changedManually=!startedWithSelection&&!displayChanged&&WindowState==WindowState.Normal&&
            initialWork==SystemParameters.WorkArea&&QuickGeometry.Normalize(initialWork,GeometryFrame(),positionX,positionY)!=null&&
            (Math.Abs(ActualWidth-initialSize.Width)>1||Math.Abs(ActualHeight-initialSize.Height)>1);
        var source=(QuickSourceLanguage.SelectedItem as Language)?.Code;
        var target=(QuickTargetLanguage.SelectedItem as Language)?.Code;
        bool autoCopy=QuickAutoCopy.IsChecked==true;
        // An externally prefilling action should not persist implicit default
        // language/geometry/copy settings merely by opening and closing.
        if(!externalLaunch||changedManually||source!=initialSourceCode||target!=initialTargetCode||
            autoCopy!=initialAutoCopy||automaticSpeech!=initialAutomaticSpeech||positionX!=initialPositionX||positionY!=initialPositionY)
            (preferences with
            {
                Source = source, Target = target,
                Width = changedManually ? ActualWidth : preferences.Width,
                Height = changedManually ? ActualHeight : preferences.Height,
                PositionX=positionX,PositionY=positionY,AutoCopy = autoCopy,AutomaticSpeech=automaticSpeech
            }).Save(useIndex);
        geometrySource?.RemoveHook(GeometryMessage);geometrySource=null;
        base.OnClosing(e);
    }
}
