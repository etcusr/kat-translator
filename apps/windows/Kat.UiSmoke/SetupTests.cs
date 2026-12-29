using Kat.Core;
using Kat.Desktop;
using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

internal static partial class Program
{
    static void Ukrainian(MainWindow main)
    {
        const string text="Сьогодні ми їдемо до Києва. Підкажіть, будь ласка, о котрій годині відправляється наступний потяг?";
        var ru=IndexLanguages.All.Single(x=>x.Code=="ru");
        var uk=IndexLanguages.All.Single(x=>x.Code=="uk");
        Check(main.SourceLanguage.ItemsSource.Contains(uk)&&main.TargetLanguage.ItemsSource.Contains(uk),"Missing Ukrainian selector.");
        Check(RecognitionRoute.Supports("Auto","uk")&&RecognitionRoute.Supports("Whisper","uk")&&
            RecognitionRoute.Supports("TinyASR","uk")&&SpeechVoicePackage.Supports("uk")&&
            OcrPackages.ForLanguage("uk")==OcrPackages.Russian,"Missing Ukrainian media route.");
        var available=new TranslationModelAvailability(true,true,true,true);
        foreach(var (from,to) in new[]{(uk,ru),(ru,uk)}){
            Check(TranslationModelRouting.Resolve(TranslationModelPreference.Auto,from.Code,to.Code,available)
                is {Backend:TranslationBackend.Index9B,Ready:true},"Wrong Ukrainian translation model.");
            Check(PlanWire.Request(text,from,to,new PlanChoice("fixture",false)).Length>0,"Ukrainian online request rejected.");
        }
        var plan=LanguageSetupPlan.Build("uk",["ru"],true,true,true,true,"Whisper",true,true,false,true,true);
        Check(plan.Unsupported.Count==0&&plan.Requirements.Any(x=>x.Id=="index")&&
            plan.Requirements.Count(x=>x.Id==OcrPackages.Russian.Id)==1,"Ukrainian setup omitted or duplicated packages.");
        if(TextLanguageDetector.Available){
            var automatic=Task.Run(()=>TextLanguageDetector.DetectAsync(text,default)).GetAwaiter().GetResult();
            Check(automatic?.Code=="uk","Ukrainian auto detection failed.");
        }
        Console.WriteLine("UKRAINIAN_PASS selectors, both directions, automatic source, local setup, online request, ASR and speech routes.");
    }

    static void SetupInteractions(MainWindow main)
    {
        Ukrainian(main);
        foreach(var (locale,expected) in new[]{("uk-UA","uk"),("es-MX","es"),("sr-Latn-RS","sr-Latn"),
            ("uz-Cyrl-UZ","uz-Cyrl"),("zh-Hant-TW","zh"),("nb-NO","no"),("fil-PH","tl"),("und","ru")})
            Check(SetupSelection.InitialPrimary(locale,"ru-RU")==expected,"Wrong setup language for "+locale);
        // Enter from Settings. This path is editable and never auto-starts a
        // package check or download. No changes are applied to the workspace.
        var directory=Directory.CreateTempSubdirectory("kat-setup-");
        var profile=new SetupSelectionStore(directory.FullName);
        profile.Save(new("es",["ru"],true,false,true,false));
        var original=(main.CurrentSourceCode,main.CurrentTargetCode,main.RuntimeSettings);
        var window=new DesktopPanels(main,"Settings",setupProfile:profile){Width=380,Height=310,FontSize=20};
        T Find<T>(string id) where T:FrameworkElement=>Descendants(window).OfType<T>()
            .Single(e=>AutomationProperties.GetAutomationId(e)==id);
        static Language Lang(string code)=>IndexLanguages.All.Single(l=>l.Code==code);
        void Choose(LanguageSelect selector,string code)
        {
            selector.BringIntoView();Flush();
            const BindingFlags flags=BindingFlags.NonPublic|BindingFlags.Instance;
            typeof(LanguageSelect).GetMethod("OnClick",flags)!.Invoke(selector,null);Flush();
            var popup=(Popup)typeof(LanguageSelect).GetField("picker",flags)!.GetValue(selector)!;
            var search=Descendants(popup.Child).OfType<TextBox>().Single();
            search.Text=code;Flush();
            Press(search,System.Windows.Input.Key.Enter);
            Check(!popup.IsOpen,"Setup picker did not close.");
        }
        try{
            window.Show();Flush();
            Click(Find<Button>("SettingsSetup"));Flush();
            var source=Find<LanguageSelect>("SetupPrimary");
            var target=Find<LanguageSelect>("SetupTarget");
            var add=Find<LanguageSelect>("SetupAddTarget");
            var apply=Find<Button>("SetupApply");
            string[] Order()=>Descendants(window).OfType<Button>().Select(AutomationProperties.GetAutomationId)
                .Where(id=>id.StartsWith("SetupRemove.")).Select(id=>id["SetupRemove.".Length..]).ToArray();
            void Pair(string src,params string[] list)
            {
                Flush();
                Check(Equals(source.SelectedItem,Lang(src))&&Equals(target.SelectedItem,Lang(list[0]))&&
                    Order().SequenceEqual(list)&&!target.ItemsSource.Contains(Lang(src))&&
                    !add.ItemsSource.Any(l=>l.Code==src||list.Contains(l.Code))&&!apply.IsEnabled,
                    "Wrong setup pair, ordering or verification state: "+src+" / "+string.Join(",",Order()));
            }
            Pair("es","ru");
            var saveLanguages=Find<Button>("SetupSaveLanguages");
            Check(!saveLanguages.IsEnabled&&source.Caption==UiText.T("Your main language"),"Saved primary language was not restored.");
            Choose(source,"uk");Pair("uk","ru");
            Click(saveLanguages);Flush();
            Check(profile.Load() is {Primary:"uk",Targets:["ru"]},"Ukrainian main language not saved.");
            Choose(source,"es");Pair("es","ru");
            Choose(source,"ru");Pair("ru","es");
            Check(saveLanguages.IsEnabled,"Choosing the only target must allow saving the exchanged pair.");
            Click(saveLanguages);Flush();
            Check(profile.Load() is {Primary:"ru",Targets:["es"]},"Lost the previous primary while saving a single-target swap.");
            Choose(source,"es");Pair("es","ru");
            Click(saveLanguages);Flush();
            source.SelectedItem=Lang("en");target.SelectedItem=Lang("ru");Flush();
            apply.IsEnabled=true;
            Choose(target,"fr");Pair("en","fr");
            Choose(add,"de");Pair("en","fr","de");
            Choose(target,"de");Pair("en","de","fr");
            Choose(source,"de");Pair("de","en","fr");
            Check(saveLanguages.IsEnabled&&profile.Load()?.Primary=="es","Editing silently changed the saved primary.");
            Click(saveLanguages);Flush();
            Check(!saveLanguages.IsEnabled&&profile.Load() is {Primary:"de",Targets:["en","fr"],Index:true,Speech:false,Images:true,Voices:false}
                &&original==(main.CurrentSourceCode,main.CurrentTargetCode,main.RuntimeSettings),
                "Saving languages without packages changed the workspace or erased stored options.");
            Click(Find<Button>("SetupRemove.en"));Pair("de","fr");
            Check(!Find<Button>("SetupRemove.fr").IsEnabled,"Removed the only remaining target.");

            var body=Descendants(window).OfType<ScrollViewer>().First();
            var close=Find<Button>("PanelClose");
            var consent=Find<CheckBox>("SetupRememberConsent");
            consent.FontSize=22;Flush();
            Check(body.ScrollableHeight>0&&target.TranslatePoint(new Point(),source).Y>=source.ActualHeight-1,
                "Narrow setup selectors failed to stack.");
            Check(consent.Content is TextBlock label&&label.ActualHeight>30&&label.ActualWidth<=consent.ActualWidth-21,
                "Consent is clipped instead of wrapping.");
            var center=close.TranslatePoint(new Point(close.ActualWidth/2,close.ActualHeight/2),window);
            foreach(double part in new[]{0.0,0.25,0.5,0.75,1.0,0.0}){
                var offset=body.ScrollableHeight*part;
                body.ScrollToVerticalOffset(offset);Flush();
                Check(Math.Abs(body.VerticalOffset-offset)<=1&&body.TranslatePoint(new Point(),window).Y>=center.Y+close.ActualHeight/2&&
                    window.InputHitTest(center) is DependencyObject hit&&(hit==close||close.IsAncestorOf(hit)),
                    "Scrolling setup obscured the header or missed requested offset.");
                if(part==1){
                    var end=Find<Button>("SetupManage");
                    var bottom=end.TranslatePoint(new Point(0,end.ActualHeight),body).Y;
                    Check(bottom<=body.ViewportHeight+1&&bottom>=end.ActualHeight,"Final setup action unreachable.");
                }
            }
            body.ScrollToEnd();Flush();
            double priorOffset=body.VerticalOffset;
            Click(Find<Button>("SetupManage"));Flush();
            Click(Find<Button>("PanelBack"));Pair("de","fr");
            Check(ReferenceEquals(target,Find<LanguageSelect>("SetupTarget"))&&Math.Abs(body.VerticalOffset-priorOffset)<=1,
                "Returning from package management lost the setup draft or scroll position.");
            window.Width=740;Flush();
            Check(Math.Abs(target.TranslatePoint(new Point(),source).Y)<1,"Wide setup did not restore the pair row.");
            Click(Find<Button>("PanelBack"));Flush();
            Click(Find<Button>("SettingsSetup"));Flush();
            Check(Equals(Find<LanguageSelect>("SetupPrimary").SelectedItem,Lang("de"))&&Order().SequenceEqual(new[]{"en","fr"}),
                "Closing an unsaved draft replaced the stored language plan.");
            // Construct without showing. A loaded prompt runs real package checks.
            foreach(var request in new QuickSetupRequest?[]{null,new("auto","es",false,false,true)}){
                var prompt=new DesktopPanels(main,"Quick setup",quickSetup:request,setupProfile:profile);
                try{Check(prompt.SetupProfile==null,"A current-pair prompt can overwrite the saved setup.");}
                finally{prompt.Close();}
            }
            Console.WriteLine("SETUP_INTERACTIONS_PASS primary, profile isolation, replace, add, promote, swap, remove, consent, six offsets, 380/740.");
        }finally{window.Close();Flush();directory.Delete(true);}
    }
}
