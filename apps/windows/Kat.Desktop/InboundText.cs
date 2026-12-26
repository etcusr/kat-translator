using System.Buffers.Binary;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Windows.Threading;

namespace Kat.Desktop;

// Explicit foreground open-text delivery. Never translate, read clipboard,
// persist content, send text to a provider, or open a remote listener.
internal enum InboundKind { Activate, OpenText, ReverseLanguages, SpeakCurrentResult, QuickInput, QuickText }
internal record InboundRequest(InboundKind Kind,string? Text=null);

internal static class InboundText
{
    internal const int MaximumBytes=1024*1024, MaximumChars=100000;
    private static readonly UTF8Encoding Utf8=new(false,true);
    internal static string InstanceName
    {
        get{
            using var process=Process.GetCurrentProcess();
            using var identity=WindowsIdentity.GetCurrent();
            string sid=identity.User?.Value??throw new InvalidOperationException("Windows user unavailable.");
            return (Kat.Core.VoxPackage.DirectUpdateFixture?"KatTranslator-DirectIsolatedTest-":Kat.Core.VoxPackage.IsolatedPackageFixture?"KatTranslator-IsolatedPackageFixture-":"KatTranslator-")+Convert.ToHexString(SHA256.HashData(Utf8.GetBytes(sid+":"+process.SessionId)))[..24];
        }
    }
    internal static string Decode(byte[] bytes)
    {
        if(bytes.Length==0||bytes.Length>MaximumBytes)throw new InvalidDataException("Text bounds.");
        int offset=bytes.AsSpan().StartsWith(new byte[]{0xEF,0xBB,0xBF})?3:0;
        string text=Utf8.GetString(bytes,offset,bytes.Length-offset);
        if(string.IsNullOrWhiteSpace(text)||text.Length>MaximumChars||text.Contains('\0'))throw new InvalidDataException("Text bounds.");
        return text;
    }
    internal static byte[] Encode(string text)
    {
        byte[] bytes=Utf8.GetBytes(text);
        if(Decode(bytes)!=text)throw new InvalidDataException("Text encoding.");
        return bytes;
    }
    internal static string ReadFile(string supplied)
    {
        if(supplied.Length<3||!char.IsAsciiLetter(supplied[0])||supplied[1]!=':'||
           supplied[2] is not ('/' or '\\')||!Path.IsPathFullyQualified(supplied))
            throw new InvalidDataException("Choose a local text file.");
        string path=Path.GetFullPath(supplied),root=Path.GetPathRoot(path)!;
        if(!Path.GetExtension(path).Equals(".txt",StringComparison.OrdinalIgnoreCase)||
           new DriveInfo(root).DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.CDRom))
            throw new InvalidDataException("Choose a local text file.");
        for(string? item=path;item!=null&&item!=root;item=Path.GetDirectoryName(item))
            if((File.GetAttributes(item)&FileAttributes.ReparsePoint)!=0)throw new InvalidDataException("Choose a local text file.");
        using var file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);
        if(file.Length is <1 or >MaximumBytes)throw new InvalidDataException("Text bounds.");
        byte[] bytes=new byte[checked((int)file.Length)];file.ReadExactly(bytes);
        return Decode(bytes);
    }
    internal static InboundRequest Arguments(string[] args)
    {
        if(args.Length==0)return new(InboundKind.Activate);
        if(args.Length==1&&args[0]=="--swap-languages")return new(InboundKind.ReverseLanguages);
        if(args.Length==1&&args[0]=="--speak-result")return new(InboundKind.SpeakCurrentResult);
        if(args.Length==2&&args[0]=="--open-text-file")return new(InboundKind.OpenText,ReadFile(args[1]));
        if(args.Length==1&&args[0]=="--quick-input")return new(InboundKind.QuickInput);
        if(args.Length==2&&args[0]=="--quick-text-file")return new(InboundKind.QuickText,ReadFile(args[1]));
        throw new InvalidDataException("Unsupported Kat launch arguments.");
    }
    internal static async Task<bool> SendAsync(string name,InboundRequest request)
    {
        byte[] bytes=request.Kind is InboundKind.OpenText or InboundKind.QuickText?Encode(request.Text??throw new InvalidDataException("Text bounds.")):Array.Empty<byte>();
        int frame=request.Kind switch{
            InboundKind.Activate=>0,
            InboundKind.OpenText=>bytes.Length,
            InboundKind.ReverseLanguages=>-1,
            InboundKind.SpeakCurrentResult=>-2,
            InboundKind.QuickInput=>-3,
            InboundKind.QuickText=>-4,
            _=>throw new InvalidDataException("Invalid action.")
        };
        using var client=new NamedPipeClientStream(".",name,PipeDirection.InOut,PipeOptions.Asynchronous|PipeOptions.CurrentUserOnly);
        using var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await client.ConnectAsync(timeout.Token);
        byte[] head=new byte[4];BinaryPrimitives.WriteInt32LittleEndian(head,frame);
        await client.WriteAsync(head,timeout.Token);
        if(request.Kind==InboundKind.QuickText){
            // Preserve the established positive open-text frame and negative
            // action codes. Quick text uses a separate bounded length header.
            BinaryPrimitives.WriteInt32LittleEndian(head,bytes.Length);await client.WriteAsync(head,timeout.Token);
        }
        await client.WriteAsync(bytes,timeout.Token);await client.FlushAsync(timeout.Token);
        byte[] ack=new byte[1];await client.ReadExactlyAsync(ack,timeout.Token);return ack[0]==1;
    }
}
internal sealed class KatTextInbox:IDisposable
{
    private readonly CancellationTokenSource stop=new();
    private readonly Task worker;
    internal KatTextInbox(string name,Dispatcher dispatcher,Func<InboundRequest,bool> deliver)=>worker=Task.Run(()=>Listen(name,dispatcher,deliver));
    private async Task Listen(string name,Dispatcher dispatcher,Func<InboundRequest,bool> deliver)
    {
        while(!stop.IsCancellationRequested)
        {
            try{
                using var server=new NamedPipeServerStream(name,PipeDirection.InOut,1,PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous|PipeOptions.CurrentUserOnly);
                await server.WaitForConnectionAsync(stop.Token);
                using var request=CancellationTokenSource.CreateLinkedTokenSource(stop.Token);request.CancelAfter(TimeSpan.FromSeconds(3));
                byte[] head=new byte[4];await server.ReadExactlyAsync(head,request.Token);
                int n=BinaryPrimitives.ReadInt32LittleEndian(head);
                if(n is <-4 or >InboundText.MaximumBytes)throw new InvalidDataException("Invalid inbound length.");
                int length=Math.Max(n,0);
                if(n==-4){
                    await server.ReadExactlyAsync(head,request.Token);length=BinaryPrimitives.ReadInt32LittleEndian(head);
                    if(length is <1 or >InboundText.MaximumBytes)throw new InvalidDataException("Invalid quick text length.");
                }
                byte[] data=new byte[length];await server.ReadExactlyAsync(data,request.Token);
                InboundRequest action=n switch{
                    0=>new(InboundKind.Activate), -1=>new(InboundKind.ReverseLanguages),
                    -2=>new(InboundKind.SpeakCurrentResult), -3=>new(InboundKind.QuickInput),
                    -4=>new(InboundKind.QuickText,InboundText.Decode(data)), _=>new(InboundKind.OpenText,InboundText.Decode(data))
                };
                bool accepted=await dispatcher.InvokeAsync(()=>deliver(action),DispatcherPriority.Normal,request.Token);
                await server.WriteAsync(new byte[]{accepted?(byte)1:(byte)0},request.Token);
                await server.FlushAsync(request.Token);
            }
            catch(OperationCanceledException){if(stop.IsCancellationRequested)break;}
            catch(Exception e) when(e is IOException || e is InvalidDataException || e is UnauthorizedAccessException || e is DecoderFallbackException || e is InvalidOperationException)
            {if(stop.IsCancellationRequested)break;try{await Task.Delay(100,stop.Token);}catch(OperationCanceledException){break;}}
        }
    }
    public void Dispose(){stop.Cancel();}
}
