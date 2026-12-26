namespace Kat.Core;

public static class IndexPackage
{
    public const string Filename="Index-Translate-9B.Q4_K_M.gguf";
    public const long Bytes=5780090304;
    public const string Sha256="9cc6758b0007f4cbf42ea3400768cbff91ae74ef8d640e467158348426d33713";
    public static string InstalledPath=>Path.Combine(VoxPackage.StorageRoot,"models",Filename);
    public static Task VerifyAsync(string path,CancellationToken token)=>VoxPackage.VerifyFileAsync(path,Bytes,Sha256,token);
    public static Task ImportAsync(string source,CancellationToken token)=>VoxPackage.ImportFileAsync(source,InstalledPath,Bytes,Sha256,token);
}
