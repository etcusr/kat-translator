namespace Kat.Core;

public static class WhisperPackage
{
    public const string Filename = "whisper-large-v3-turbo-q8_0.bin";
    public const long Bytes = 874188075;
    public const string Sha256 = "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1";
    public static string InstalledPath => Path.Combine(VoxPackage.StorageRoot, "models", Filename);
    public static Task VerifyAsync(string path, CancellationToken token) =>
        VoxPackage.VerifyFileAsync(path, Bytes, Sha256, token);
    public static Task ImportAsync(string source, CancellationToken token) =>
        VoxPackage.ImportFileAsync(source, InstalledPath, Bytes, Sha256, token);
}
