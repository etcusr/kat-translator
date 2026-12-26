namespace Kat.Core;

/// <summary>One user-started transfer session. Pause cancels only the current
/// HTTP segment, not the owning download; resume opens a new exact range.
/// Cancel/close is the caller's separate lifetime token and clears staging.</summary>
public sealed class DownloadPauseControl
{
    private readonly object gate=new();
    private TaskCompletionSource? resumed;
    private CancellationTokenSource? segment;
    public bool Paused{get{lock(gate)return resumed!=null;}}
    public void Pause()
    {
        CancellationTokenSource? active;
        lock(gate){if(resumed!=null)return;resumed=new(TaskCreationOptions.RunContinuationsAsynchronously);active=segment;}
        try{active?.Cancel();}catch(ObjectDisposedException){}
    }
    public void Resume()
    {
        TaskCompletionSource? signal;
        lock(gate){signal=resumed;resumed=null;}
        signal?.TrySetResult();
    }
    internal async Task WaitAsync(CancellationToken token)
    {
        while(true){Task? wait;lock(gate)wait=resumed?.Task;if(wait==null){token.ThrowIfCancellationRequested();return;}await wait.WaitAsync(token);}
    }
    internal async Task<CancellationTokenSource> BeginAsync(CancellationToken token)
    {
        while(true){
            await WaitAsync(token);
            lock(gate){if(resumed!=null)continue;if(segment!=null)throw new InvalidOperationException("Transfer already active.");return segment=CancellationTokenSource.CreateLinkedTokenSource(token);}
        }
    }
    internal void End(CancellationTokenSource current)
    {
        lock(gate){if(ReferenceEquals(segment,current))segment=null;}
        current.Dispose();
    }
}
