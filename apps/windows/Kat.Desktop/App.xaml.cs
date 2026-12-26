using System.Windows;
namespace Kat.Desktop;
public partial class App : Application
{
    private Mutex? instance;
    private Mutex? directInstallerMutex;
    private bool ownsInstance;
    private KatTextInbox? inbox;
    private readonly bool fixtureOwnsStartup;
    internal bool FixtureOwnsStartup=>fixtureOwnsStartup;
    public App() { }
    // Internal in-process WPF fixtures supply the window and their own
    // arguments. Ordinary KatTranslator.exe always calls the public ctor.
    internal App(bool fixtureOwnsStartup)=>this.fixtureOwnsStartup=fixtureOwnsStartup;
    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if(fixtureOwnsStartup)return;
        if(Kat.Core.VoxPackage.DirectPreview)directInstallerMutex=new Mutex(false,Kat.Core.VoxPackage.DirectUpdateFixture?@"Local\KatDirectPreviewIsolatedTest":@"Local\KatDirectPreview");
        InboundRequest request;
#if KAT_ISOLATED_PACKAGE_FIXTURE
        NativeShareTarget? share=null;
#endif
        try{
#if KAT_ISOLATED_PACKAGE_FIXTURE
            share=NativeShareTarget.Open();
            request=share!=null?await share.ReadAsync():InboundText.Arguments(e.Args);
#else
            request=InboundText.Arguments(e.Args);
#endif
        }
        catch(Exception){
#if KAT_ISOLATED_PACKAGE_FIXTURE
            if(share!=null){share.Dispose();Shutdown(2);return;}
#endif
            KatDialog.Show(UiText.T("Open a nonempty local UTF-8 text file up to 100,000 characters."),"Kat translator");Shutdown(2);return;
        }
        try
        {
            string name=InboundText.InstanceName;
            instance=new Mutex(false,@"Local\"+name);
            try{ownsInstance=instance.WaitOne(0);}catch(AbandonedMutexException){ownsInstance=true;}
            if(!ownsInstance)
            {
                bool accepted=await InboundText.SendAsync(name,request);
#if KAT_ISOLATED_PACKAGE_FIXTURE
                share?.Complete(accepted);
#endif
                Shutdown(accepted?0:3);return;
            }
            var owner=new MainWindow();MainWindow=owner;
            inbox=new KatTextInbox(name,Dispatcher,owner.ReceiveAction);
            owner.Show();
            if(request.Kind!=InboundKind.Activate){
                bool accepted=owner.ReceiveAction(request);
#if KAT_ISOLATED_PACKAGE_FIXTURE
                share?.Complete(accepted);
#endif
            }
        }
        catch(Exception){
#if KAT_ISOLATED_PACKAGE_FIXTURE
            if(share!=null){share.Dispose();Shutdown(3);return;}
#endif
            KatDialog.Show(UiText.T("Could not open Kat text. Try again when Kat is available."),"Kat translator");Shutdown(3);
        }
#if KAT_ISOLATED_PACKAGE_FIXTURE
        finally{share?.Dispose();}
#endif
    }
    protected override void OnExit(ExitEventArgs e)
    {
        inbox?.Dispose();directInstallerMutex?.Dispose();
        if(ownsInstance)instance?.ReleaseMutex();instance?.Dispose();
        base.OnExit(e);
    }
}
