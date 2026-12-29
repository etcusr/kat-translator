using Kat.Core;
using System.Diagnostics;
using System.Security.Cryptography;

internal static class ModelImportAcceptance
{
    private static void Check(bool ok,string error){if(!ok)throw new Exception(error);}
    private static string Digest(byte[] bytes)=>Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    private sealed class Chunks(byte[] data,CancellationTokenSource? abort=null):MemoryStream(data,false)
    {
        public override int Read(byte[] buffer,int offset,int count)
        {
            int read=base.Read(buffer,offset,Math.Min(3571,count));
            if(Position>5000)abort?.Cancel();
            return read;
        }
    }

    private static void CopyPolicy(byte[] content,string hash)
    {
        using var output=new MemoryStream();
        using var input=new Chunks(content);
        VoxPackage.CheckContents(input,output,content.Length,hash,default);
        Check(input.Position==content.Length&&content.AsSpan().SequenceEqual(output.GetBuffer().AsSpan(0,(int)output.Length)),"Short reads changed copied data.");
        foreach(long size in new[]{content.Length-1L,content.Length+1L}){
            input.Position=0;
            try{VoxPackage.CheckContents(input,null,size,hash,default);throw new Exception("Accepted a wrong length.");}
            catch(InvalidDataException){}
        }
        using var cancel=new CancellationTokenSource();
        using var interrupted=new Chunks(content,cancel);
        try{VoxPackage.CheckContents(interrupted,null,content.Length,hash,cancel.Token);throw new Exception("Ignored cancellation.");}
        catch(OperationCanceledException) when(cancel.IsCancellationRequested){}
        Check(interrupted.Position<content.Length,"Cancellation only took effect after EOF.");
    }

    private static async Task Packages(string root,byte[] content,string hash)
    {
        string source=Directory.CreateDirectory(Path.Combine(root,"pack")).FullName;
        string dest=Directory.CreateDirectory(Path.Combine(root,"installed")).FullName;
        byte[] manifest="model"u8.ToArray();
        var pack=new NemoModelPack("synthetic","synthetic","","","",["en"],
            [new("weights","",content.Length,hash),new("info","",manifest.Length,Digest(manifest))]);
        File.WriteAllBytes(Path.Combine(source,"weights"),content);
        File.WriteAllBytes(Path.Combine(source,"info"),"wrong"u8.ToArray());
        var prior=Path.Combine(dest,"weights");
        File.WriteAllText(prior,"prior");
        async Task Reject(){
            try{await pack.ImportToAsync(source,dest,default);throw new Exception("Accepted a broken package.");}
            catch(InvalidDataException){}
            Check(File.ReadAllText(prior)=="prior"&&!Directory.EnumerateDirectories(root,".nemo-*").Any(),"Failed import changed the installed package.");
        }
        await Reject();
        File.WriteAllBytes(Path.Combine(source,"info"),manifest);
        File.WriteAllText(Path.Combine(dest,"unrelated"),"keep");
        await Reject();
        Check(File.ReadAllText(Path.Combine(dest,"unrelated"))=="keep","Removed a foreign file.");
        File.Delete(Path.Combine(dest,"unrelated"));
        var attributes=File.GetAttributes(prior);
        File.SetAttributes(prior,attributes|FileAttributes.ReadOnly);
        try{await Reject();}
        finally{File.SetAttributes(prior,attributes);}
        await pack.ImportToAsync(source,dest,default);
        await pack.ImportToAsync(dest,dest,default);
        Check(File.ReadAllBytes(prior).SequenceEqual(content)&&Directory.GetFiles(dest).Length==2,"Package replacement incomplete.");
        Check(!Directory.EnumerateDirectories(root,".nemo-*").Any(),"Leaked a staged package.");
    }

    internal static async Task RunAsync()
    {
        var root=Directory.CreateTempSubdirectory("kat-import-");
        try{
            byte[] content=new byte[512*1024+57];new Random(703).NextBytes(content);
            string hash=Digest(content);
            CopyPolicy(content,hash);
            string source=Path.Combine(root.FullName,"source"),dest=Path.Combine(root.FullName,"target");
            File.WriteAllBytes(source,content);File.WriteAllText(dest,"keep");
            async Task Reject(string expected,long size){
                try{await VoxPackage.ImportFileAsync(source,dest,size,expected,default);throw new Exception("Accepted invalid input.");}
                catch(InvalidDataException){}
                Check(File.ReadAllText(dest)=="keep"&&!root.EnumerateFiles("*.part").Any(),"Import lost the previous model.");
            }
            await Reject(new string('f',64),content.Length);
            await Reject(hash,content.Length+1);
            using(var locked=File.Open(dest,FileMode.Open,FileAccess.Read,FileShare.Read)){
                try{await VoxPackage.ImportFileAsync(source,dest,content.Length,hash,default);throw new Exception("Replaced a locked file.");}
                catch(Exception e) when(e is IOException or UnauthorizedAccessException){}
            }
            Check(File.ReadAllText(dest)=="keep"&&!root.EnumerateFiles("*.part").Any(),"Locked destination changed.");
            await VoxPackage.ImportFileAsync(source,dest,content.Length,hash,default);
            await VoxPackage.ImportFileAsync(dest,dest,content.Length,hash,default);
            Check(File.ReadAllBytes(dest).SequenceEqual(content)&&File.ReadAllBytes(source).SequenceEqual(content),"Import changed bytes.");
            await Packages(root.FullName,content,hash);
            Console.WriteLine("MODEL_IMPORT_PASS partial reads, bounds, cancellation, locked destination, digest, manifest and rollback.");
        }finally{root.Delete(true);}
    }

    internal static async Task Timing()
    {
        var root=Directory.CreateTempSubdirectory("kat-copy-time-");
        try{
            const int size=32*1024*1024;
            string source=Path.Combine(root.FullName,"input"),destination=Path.Combine(root.FullName,"model");
            byte[] data=new byte[size];new Random(707).NextBytes(data);
            File.WriteAllBytes(source,data);string hash=Digest(data);
            var results=new List<double>();
            for(int i=0;i<6;i++){
                var clock=Stopwatch.StartNew();
                await VoxPackage.ImportFileAsync(source,destination,size,hash,default);
                if(i!=0)results.Add(clock.Elapsed.TotalMilliseconds);
            }
            Check(SHA256.HashData(File.ReadAllBytes(destination)).SequenceEqual(SHA256.HashData(data)),"Timed import mismatch.");
            Console.WriteLine($"MODEL_TIMING bytes={size} median_ms={results.Order().ElementAt(2):F2}");
        }finally{root.Delete(true);}
    }
}
