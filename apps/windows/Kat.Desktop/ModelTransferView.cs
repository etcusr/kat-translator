using Kat.Core;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace Kat.Desktop;

/// <summary>Actual progress for one explicitly approved transfer. Pause only
/// stops the current HTTP segment; Resume continues the retained stage.
/// Closing/cancelling the owning sheet cancels and cleans the stage.</summary>
internal sealed class ModelTransferView
{
    internal StackPanel Element{get;}=new(){Margin=new Thickness(8,3,8,7),Visibility=Visibility.Collapsed};
    internal Button PauseButton{get;}=new();
    internal ProgressBar Meter{get;}=new(){Minimum=0,Maximum=100,Height=8,Margin=new Thickness(0,3,0,3)};
    internal TextBlock State{get;}=new(){FontSize=14,TextWrapping=TextWrapping.Wrap};
    private DownloadPauseControl? active;
    private long size,received;
    internal ModelTransferView(string id)
    {
        AutomationProperties.SetAutomationId(PauseButton,id+"PauseResume");
        AutomationProperties.SetAutomationId(Meter,id+"Progress");
        AutomationProperties.SetAutomationId(State,id+"TransferState");
        Element.Children.Add(Meter);Element.Children.Add(State);Element.Children.Add(PauseButton);
        PauseButton.Click+=(_,_)=>{if(active==null)return;if(active.Paused)active.Resume();else active.Pause();Refresh();};
    }
    internal DownloadPauseControl Begin(long bytes)
    {
        if(active!=null||bytes<=0)throw new InvalidOperationException("Transfer already active or empty.");
        size=bytes;received=0;active=new();Element.Visibility=Visibility.Visible;Refresh();return active;
    }
    internal void Update(DownloadPauseControl control,long bytes)
    {
        if(!ReferenceEquals(active,control))return;
        received=Math.Clamp(bytes,0,size);Refresh();
    }
    private void Refresh()
    {
        if(active==null)return;
        Meter.Value=100d*received/size;
        PauseButton.Content=UiText.T(active.Paused?"Resume download":"Pause download");
        State.Text=UiText.T(active.Paused?"Download paused":"Download progress")+" · "+(received/1048576d).ToString("0.#")+"/"+(size/1048576d).ToString("0.#")+" MiB · "+Meter.Value.ToString("0")+"%";
    }
    internal void Finish(DownloadPauseControl? control)
    {
        if(!ReferenceEquals(active,control))return;
        active=null;Element.Visibility=Visibility.Collapsed;
    }
}

internal static class ModelRemovalPrompt
{
    internal static bool Confirm(Window owner,string name)=>
        KatDialog.Show(owner,name+"\n\n"+UiText.T("Remove this local model package? Active model processing stops. Settings, translations and history stay intact. To use it again, download or import the verified package."),UiText.T("Remove model package"),MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)==MessageBoxResult.Yes;
}
