using Kat.Core;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Collections.Concurrent;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Kat.Desktop;

/// <summary>One desktop language selector shared by main and quick surfaces.
/// Flags are separate decorative graphics, never model or dialect claims.</summary>
public sealed class LanguageSelect : Button
{
    private Popup? picker;
    private object? selected;
    private static HashSet<string>? favorites;
    private static readonly Brush Accent = new SolidColorBrush(Color.FromRgb(201,250,51));
    private static readonly Brush Muted = new SolidColorBrush(Color.FromRgb(167,174,160));
    private static readonly Brush Surface = new SolidColorBrush(Color.FromRgb(30,30,30));
    private static readonly Brush Supported = new SolidColorBrush(Color.FromRgb(102,194,88));
    public IEnumerable<Language> ItemsSource { get; set; } = VoxPackage.Languages;
    private string caption="";
    public string Caption {get=>caption;set{if(caption==value)return;caption=value;Refresh();}}
    public string PickerTitle { get; set; } = "Choose language";
    public event EventHandler? SelectionChanged;
    public event EventHandler? UserSelected;
    public object? SelectedItem { get=>selected; set {selected=value; Refresh();SelectionChanged?.Invoke(this,EventArgs.Empty);} }

    public LanguageSelect(){
        // WPF's implicit Button style doesn't apply to derived controls
        // instantiated in code. Keep every chooser dark, including Setup and
        // voice pages; explicit main/Quick XAML styles still override this.
        if(Application.Current?.TryFindResource(typeof(Button)) is Style baseStyle)Style=baseStyle;
        HorizontalContentAlignment=HorizontalAlignment.Stretch;MinHeight=44;
        SizeChanged+=(_,_)=>{if(Content is StackPanel panel&&panel.Children.OfType<StackPanel>().LastOrDefault()?.Children.OfType<TextBlock>().FirstOrDefault() is {} title)title.MaxWidth=Math.Max(52,ActualWidth-72);};
    }
    // Embedded flags are immutable and shared across controls/popups. Decode
    // each region once, not every row every time the query changes.
    private static readonly ConcurrentDictionary<string,BitmapSource> FlagImages=new();
    public static Image Flag(string id,double size=26)
    {
        string region=LanguageFlagRegions.Regions.GetValueOrDefault(id,"globe");
        var source=FlagImages.GetOrAdd(region,key=>{
            var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;
            bitmap.UriSource=new Uri("pack://application:,,,/KatTranslator;component/Flags/"+key+".png");
            bitmap.EndInit();bitmap.Freeze();return bitmap;
        });
        return new Image{Width=size,Height=size,Stretch=Stretch.Uniform,Focusable=false,Source=source};
    }
    [DllImport("icu.dll",CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern int uloc_getDisplayName([MarshalAs(UnmanagedType.LPUTF8Str)]string code,[MarshalAs(UnmanagedType.LPUTF8Str)]string locale,[Out,MarshalAs(UnmanagedType.LPArray,ArraySubType=UnmanagedType.U2)]char[] buffer,int capacity,ref int error);
    private static readonly ConcurrentDictionary<(string,string),string> Names=new();
    internal static string Display(Language language,string locale)
    {
        if(language.Code=="auto")return UiText.Translate("Auto",locale);
        if(locale=="en")return language.Name;
        return Names.GetOrAdd((language.Code,locale),key=>{
            try{
                var buffer=new char[256];int error=0;int n=uloc_getDisplayName(key.Item1,key.Item2,buffer,buffer.Length,ref error);
                if(error<=0&&n>0&&n<buffer.Length){var result=new string(buffer,0,n);if(result!=language.Code&&!string.IsNullOrWhiteSpace(result))return result;}
            }catch(DllNotFoundException){}catch(EntryPointNotFoundException){}
            return language.Name;
        });
    }
    private static string Display(Language language)=>Display(language,UiText.Current);
    private static string Accessible(Language language)=>Display(language)+" ("+language.Code+")";
    private void Refresh()
    {
        if(selected is not Language l)return;
        var panel=new StackPanel{VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Stretch};
        if(!string.IsNullOrEmpty(caption))panel.Children.Add(new TextBlock{Text=caption,TextTrimming=TextTrimming.CharacterEllipsis,Foreground=new SolidColorBrush(Color.FromRgb(118,138,49)),FontSize=12,Margin=new Thickness(0,0,0,3)});
        var value=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        var flag=Flag(l.Code,21);flag.Margin=new Thickness(0,0,4,0);value.Children.Add(flag);
        value.Children.Add(new TextBlock{Text=Display(l),MaxWidth=Math.Max(52,ActualWidth>0?ActualWidth-72:480),FontWeight=FontWeights.SemiBold,
            TextTrimming=TextTrimming.CharacterEllipsis,VerticalAlignment=VerticalAlignment.Center});
        var arrow=KatIcon.Create("Chevron",11);arrow.Foreground=Foreground;arrow.VerticalAlignment=VerticalAlignment.Center;arrow.Margin=new Thickness(5,0,0,0);value.Children.Add(arrow);
        panel.Children.Add(value);Content=panel;
        AutomationProperties.SetName(this,PickerTitle+": "+Accessible(l));
    }
    private static HashSet<string> Favorites
    {
        get {
            if(favorites is not null)return favorites;
            try {
                string p=Path.Combine(VoxPackage.StorageRoot,"favorite-languages.json");
                if(new FileInfo(p).Exists&&new FileInfo(p).Length<8192)
                    favorites=new HashSet<string>((JsonSerializer.Deserialize<string[]>(File.ReadAllText(p))??[])
                        .Where(IndexLanguages.Supports),StringComparer.Ordinal);
            } catch(IOException){} catch(UnauthorizedAccessException){} catch(JsonException){}
            return favorites??=new HashSet<string>(["en","ru","vi"],StringComparer.Ordinal);
        }
    }
    private static void SaveFavorites()
    {
        string p=Path.Combine(VoxPackage.StorageRoot,"favorite-languages.json"),tmp=p+".part";
        try {Directory.CreateDirectory(VoxPackage.StorageRoot);File.WriteAllText(tmp,JsonSerializer.Serialize(Favorites));File.Move(tmp,p,true);}
        catch(IOException){}catch(UnauthorizedAccessException){}
        finally {try {if(File.Exists(tmp))File.Delete(tmp);}catch(IOException){}catch(UnauthorizedAccessException){}}
    }
    // Create controls only as the viewport reaches a row. Keeping the factories
    // scoped to this popup also keeps its owner, selection and voice state current.
    private sealed class LanguageResults : ItemsControl
    {
        protected override void PrepareContainerForItemOverride(DependencyObject element,object item)
        {
            base.PrepareContainerForItemOverride(element,item);
            if(element is ContentPresenter presenter&&item is Func<FrameworkElement> create)
                presenter.Content=create();
        }
        internal void ResetScroll()
        {
            if(VisualTreeHelper.GetChildrenCount(this)>0&&VisualTreeHelper.GetChild(this,0) is ScrollViewer scroll)
                scroll.ScrollToTop();
        }
    }

    protected override void OnClick()
    {
        base.OnClick();
        if(picker?.IsOpen==true){picker.IsOpen=false;return;}
        var owner=Window.GetWindow(this);
        if(owner is null)return;
        var area=KatDialog.WorkArea(owner);
        var body=new DockPanel{LastChildFill=true,Width=Math.Min(540,Math.Min(area.Width,owner.ActualWidth)-34),
            MaxHeight=Math.Min(620,Math.Max(200,area.Height-48)),Background=Surface};
        var header=new DockPanel{Margin=new Thickness(14,8,14,4)};
        var close=new Button{Content="×",FontSize=18,MinWidth=32,Padding=new Thickness(6),Margin=new Thickness(0)};
        AutomationProperties.SetAutomationId(close,"LanguagePickerClose");
        AutomationProperties.SetName(close,UiText.T("Close language picker"));
        DockPanel.SetDock(close,Dock.Right);header.Children.Add(close);
        header.Children.Add(new TextBlock{Text=PickerTitle,TextWrapping=TextWrapping.Wrap,FontWeight=FontWeights.SemiBold,FontSize=15,VerticalAlignment=VerticalAlignment.Center});
        DockPanel.SetDock(header,Dock.Top);body.Children.Add(header);
        var search=new TextBox{Margin=new Thickness(14,4,14,7),FontSize=15,MinHeight=36,
            ToolTip=UiText.T("Language name, native name or code")};
        AutomationProperties.SetAutomationId(search,"LanguagePickerSearch");
        AutomationProperties.SetName(search,UiText.T("Language name or code"));
        DockPanel.SetDock(search,Dock.Top);body.Children.Add(search);
        var support=new TextBlock{Text=ItemsSource.Any(l=>l.Code!="auto"&&!PlanLanguages.Supports(l.Code))?UiText.T("Index-Translate · 9B · 150 catalog languages"):UiText.T("VoxNexus · 0.6B · 31 offline text languages"),Margin=new Thickness(14,3,14,8),Foreground=Muted,FontSize=12};
        DockPanel.SetDock(support,Dock.Top);body.Children.Add(support);
        // Snapshot inexpensive local presence once per popup; never load or
        // hash a model, open the microphone, or fetch anything while searching.
        string recognition=RuntimePreferences.Load().Recognition;
        bool voiceRuntime=SpeechService.RuntimeAvailable,voiceFiles=voiceRuntime&&SpeechVoicePackage.Installed;
        string speechSupported=UiText.T("Speech recognition supported by selected model");
        string speechUnsupported=UiText.T("Speech recognition unavailable for selected model");
        string voicePresent=UiText.T("Local voice files present; checked before use");
        string voiceMissing=UiText.T("Voice available; install the offline voice package");
        string voiceUnavailable=UiText.T("Offline voice unavailable");
        TextBlock Glyph(string glyph,Brush brush,double width=24)=>new(){Text=glyph,FontFamily=new FontFamily("Segoe MDL2 Assets"),FontSize=17,
            Foreground=brush,Width=width,TextAlignment=TextAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
        FrameworkElement Symbol(string glyph,Brush brush,string label,string id,bool missing=false,bool unavailable=false){
            var surface=new Grid{Width=28,Height=30,VerticalAlignment=VerticalAlignment.Center,ToolTip=label};
            var primary=Glyph(glyph,brush);
            AutomationProperties.SetAutomationId(primary,id);AutomationProperties.SetName(primary,label);surface.Children.Add(primary);
            if(missing||unavailable)surface.Children.Add(new TextBlock{Text=missing?"↓":"×",Foreground=missing?Accent:Muted,FontSize=13,FontWeight=FontWeights.Bold,
                HorizontalAlignment=HorizontalAlignment.Right,VerticalAlignment=VerticalAlignment.Bottom});
            return surface;
        }
        var legend=new Expander{Header=UiText.T("Icons and language support"),Foreground=Accent,Margin=new Thickness(14,0,14,7)};
        AutomationProperties.SetAutomationId(legend,"LanguageSupportLegend");
        var legendRows=new StackPanel{Margin=new Thickness(0,6,0,4)};
        void AddLegend(string glyph,Brush color,string label,bool missing=false,bool unavailable=false){
            var line=new DockPanel{Margin=new Thickness(0,2,0,2)};
            var symbol=Symbol(glyph,color,label,"",missing,unavailable);DockPanel.SetDock(symbol,Dock.Left);line.Children.Add(symbol);
            line.Children.Add(new TextBlock{Text=label,TextWrapping=TextWrapping.Wrap,Foreground=Muted,Margin=new Thickness(5,0,0,0),VerticalAlignment=VerticalAlignment.Center});legendRows.Children.Add(line);
        }
        AddLegend("\uE720",Supported,speechSupported);AddLegend("\uE720",Muted,speechUnsupported);
        AddLegend("\uE767",Supported,voicePresent);AddLegend("\uE767",Supported,voiceMissing,true);
        AddLegend("\uE767",Muted,voiceUnavailable,false,true);
        legendRows.Children.Add(new TextBlock{Text=UiText.T("Flags are decorative. Text support is listed here; speech and image recognition depend on their installed models. ★ marks favorites."),TextWrapping=TextWrapping.Wrap,Foreground=Muted,Margin=new Thickness(0,7,0,4)});
        if(owner is MainWindow)legendRows.Children.Add(new TextBlock{Text=UiText.T("Select the speaker icon to open offline voice settings."),TextWrapping=TextWrapping.Wrap,Foreground=Muted,Margin=new Thickness(0,4,0,4)});
        legend.Content=legendRows;
        DockPanel.SetDock(legend,Dock.Top);body.Children.Add(legend);
        var rows=new LanguageResults{Style=(Style)FindResource("LanguageResults"),Margin=new Thickness(9,0,9,10)};
        body.Children.Add(rows);
        var border=new Border{Child=body,CornerRadius=new CornerRadius(14),Background=Surface,
            BorderBrush=new SolidColorBrush(Color.FromRgb(65,65,65)),BorderThickness=new Thickness(1),Padding=new Thickness(2)};
        var pop=new Popup{Placement=PlacementMode.Center,PlacementTarget=owner,StaysOpen=false,AllowsTransparency=true,Child=border};
        picker=pop;
        AutomationProperties.SetAutomationId(border,"LanguagePickerPanel");
        // Snapshot once for this popup. Search only filters an already sorted
        // immutable catalog; favorites regroup it without sorting or decoding.
        string NativeLabel(Language l)=>l.Code=="auto"?UiText.T("Automatic detection"):l.NativeName;
        var catalog=ItemsSource.Select(l=>(Language:l,Search:new[]{l.Code,l.Name,NativeLabel(l),Display(l)}))
            .OrderBy(x=>x.Search[3],StringComparer.Create(CultureInfo.GetCultureInfo(UiText.Current),true)).ToArray();
        Language? keyboardChoice=null;
        Language[]? shown=null;
        void Choose(Language language)
        {
            SelectedItem=language;
            pop.IsOpen=false;
            UserSelected?.Invoke(this,EventArgs.Empty);
        }
        FrameworkElement Row(Language l)
        {
            var row=new DockPanel{Margin=new Thickness(3,0,3,1)};
            var star=new Button{Content=Favorites.Contains(l.Code)?"★":"☆",FontSize=18,Foreground=Accent,
                Padding=new Thickness(7,2,7,2),Margin=new Thickness(2),ToolTip=UiText.T("Toggle favorite")};
            AutomationProperties.SetAutomationId(star,"LanguageFavorite."+l.Code);
            AutomationProperties.SetName(star,UiText.T("Favorite")+" "+Display(l));
            star.Click+=(_,_)=>{if(!Favorites.Add(l.Code))Favorites.Remove(l.Code);SaveFavorites();shown=null;Render();};
            if(l.Code!="auto"){
                DockPanel.SetDock(star,Dock.Right);row.Children.Add(star);
                bool hasVoice=voiceRuntime&&SpeechVoicePackage.Supports(l.Code);
                string voiceLabel=!hasVoice?voiceUnavailable:voiceFiles?voicePresent:voiceMissing;
                var voice=Symbol("\uE767",hasVoice?Supported:Muted,voiceLabel,"LanguageVoiceStatus."+l.Code,hasVoice&&!voiceFiles,!hasVoice);
                if(hasVoice&&owner is MainWindow main){
                    var action=new Button{Content=voice,MinHeight=36,Width=34,Margin=new Thickness(1),Padding=new Thickness(0),Background=Surface,
                        ToolTip=voiceLabel+" · "+UiText.T("Offline voices")};
                    AutomationProperties.SetAutomationId(action,"LanguageVoice."+l.Code);
                    AutomationProperties.SetName(action,voiceLabel+" · "+UiText.T("Offline voices"));
                    action.Click+=(_,_)=>{pop.IsOpen=false;main.OpenOfflineVoiceSettings(l.Code);};
                    DockPanel.SetDock(action,Dock.Right);row.Children.Add(action);
                }else{DockPanel.SetDock(voice,Dock.Right);row.Children.Add(voice);}
                bool recognizes=RecognitionRoute.Supports(recognition,l.Code);
                var mic=Symbol("\uE720",recognizes?Supported:Muted,recognizes?speechSupported:speechUnsupported,"LanguageSpeechStatus."+l.Code);
                DockPanel.SetDock(mic,Dock.Right);row.Children.Add(mic);
            }
            var line=new DockPanel();
            if((selected as Language)?.Code==l.Code){
                var check=new TextBlock{Text="✓",Foreground=Accent,FontSize=18,VerticalAlignment=VerticalAlignment.Center};DockPanel.SetDock(check,Dock.Right);line.Children.Add(check);
            }
            var flag=Flag(l.Code,28);flag.Margin=new Thickness(2,0,10,0);DockPanel.SetDock(flag,Dock.Left);line.Children.Add(flag);
            var names=new StackPanel{VerticalAlignment=VerticalAlignment.Center};
            names.Children.Add(new TextBlock{Text=Display(l),Foreground=Brushes.White,FontSize=15,TextTrimming=TextTrimming.CharacterEllipsis});
            names.Children.Add(new TextBlock{Text=NativeLabel(l)+" · "+l.Code,Foreground=Muted,FontSize=12,TextTrimming=TextTrimming.CharacterEllipsis});
            line.Children.Add(names);
            var choice=new Button{Content=line,HorizontalContentAlignment=HorizontalAlignment.Stretch,Background=Surface,
                Padding=new Thickness(4),Margin=new Thickness(0),MinHeight=46};
            AutomationProperties.SetAutomationId(choice,"LanguageChoice."+l.Code);
            AutomationProperties.SetName(choice,Accessible(l));
            choice.Click+=(_,_)=>Choose(l);
            row.Children.Add(choice);
            return new Border{Child=row,BorderThickness=new Thickness(0,0,0,1),BorderBrush=new SolidColorBrush(Color.FromRgb(57,57,57))};
        }
        void Render()
        {
            string q=search.Text.Trim();
            const CompareOptions options=CompareOptions.IgnoreCase|CompareOptions.IgnoreNonSpace;
            var compare=CultureInfo.InvariantCulture.CompareInfo;
            var matches=new List<Language>();
            Language? code=null,exact=null;
            int exactNames=0;
            foreach(var (language,terms) in catalog){
                if(q.Length==0){matches.Add(language);continue;}
                bool found=false;
                foreach(string term in terms){
                    if(compare.IndexOf(term,q,options)<0)continue;
                    found=true;
                    if(compare.Compare(term,q,options)==0){exact=language;exactNames++;break;}
                }
                if(found)matches.Add(language);
                if(language.Code.Equals(q,StringComparison.OrdinalIgnoreCase))code=language;
            }
            // An exact code wins, then a single result or an unambiguous full
            // name. Update Enter even when the visible rows did not change.
            keyboardChoice=q.Length==0?null:code??(matches.Count==1?matches[0]:exactNames==1?exact:null);
            if(shown!=null&&matches.SequenceEqual(shown)){rows.ResetScroll();return;}
            var all=shown=matches.ToArray();
            var items=new List<Func<FrameworkElement>>();
            void Group(string title,IEnumerable<Language> values)
            {
                bool header=false;
                foreach(var language in values)
                {
                    if(!header)items.Add(()=>new TextBlock{Text=title,FontSize=11,Foreground=Muted,FontWeight=FontWeights.SemiBold,Margin=new Thickness(7,10,7,4)});
                    header=true;
                    items.Add(()=>Row(language));
                }
            }
            Group(UiText.T("Automatic detection"),all.Where(l=>l.Code=="auto"));
            Group(UiText.T("Favorites"),all.Where(l=>l.Code!="auto"&&Favorites.Contains(l.Code)));
            Group(UiText.T("All languages"),all.Where(l=>l.Code!="auto"&&!Favorites.Contains(l.Code)));
            if(all.Length==0)items.Add(()=>new TextBlock{Text=UiText.T("No matching languages"),Foreground=Muted,Margin=new Thickness(8)});
            rows.ItemsSource=items;
            rows.ResetScroll();
        }
        close.Click+=(_,_)=>pop.IsOpen=false;
        body.PreviewKeyDown+=(_,e)=>{if(e.Key==Key.Escape){pop.IsOpen=false;e.Handled=true;}};
        search.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Enter&&Keyboard.Modifiers==ModifierKeys.None&&keyboardChoice is {} language){
                e.Handled=true;
                Choose(language);
            }
        };
        search.TextChanged+=(_,_)=>Render();
        pop.Closed+=(_,_)=>{if(ReferenceEquals(picker,pop))picker=null;};
        pop.Opened+=(_,_)=>{search.Focus();Keyboard.Focus(search);};
        Render();pop.IsOpen=true;
    }
}
