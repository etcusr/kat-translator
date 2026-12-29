using System.Globalization;
using System.Security.Cryptography;

namespace Kat.Core;

// Keep these values equal to shared OfflineCore/VoxNexus.swift.
// The build script checks the shared descriptor before packaging.
public static class VoxPackage
{
    public const string Filename = "VoxNexus-MT-0.6B-Q4_0.gguf";
    public const long Bytes = 362850848;
    public const string Sha256 = "8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97";
    public const string Codes = "ar bn cs de en es fa fr gu he hi id it ja km ko mr ms my nl pl pt ru ta te th tl tr ur vi zh";
    // Compile-time only. The dedicated signed-test package never opens the
    // normal user's store or shares its instance identity.
#if KAT_DIRECT_UPDATE_FIXTURE
    public const bool DirectUpdateFixture=true;
    public const bool IsolatedPackageFixture=false;
    public const string StorageFolder="Kat translator - direct isolated test 20261226";
#elif KAT_ISOLATED_PACKAGE_FIXTURE
    public const bool DirectUpdateFixture=false;
    public const bool IsolatedPackageFixture=true;
    public const string StorageFolder="Kat translator - isolated package test 20261225";
#else
    public const bool DirectUpdateFixture=false;
    public const bool IsolatedPackageFixture=false;
    public const string StorageFolder="Kat translator";
#endif
#if KAT_DIRECT_PREVIEW
    public const bool DirectPreview=true;
#else
    public const bool DirectPreview=false;
#endif
    public static string StorageRoot => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), StorageFolder);
    public static string InstalledPath => Path.Combine(StorageRoot, "models", Filename);

    private static readonly HashSet<string> SupportedCodes=new(Codes.Split(' '),StringComparer.Ordinal);
    public static bool Supports(string code) => SupportedCodes.Contains(code);
    public static IReadOnlyList<Language> Languages { get; } = Codes.Split(' ').Select(c =>
        new Language(c, CultureInfo.GetCultureInfo(c).EnglishName, CultureInfo.GetCultureInfo(c).NativeName))
        .OrderBy(x => x.Name, StringComparer.Ordinal).ToArray();

    public static Task VerifyAsync(string path, CancellationToken token) => VerifyFileAsync(path, Bytes, Sha256, token);

    internal static async Task VerifyFileAsync(string path, long bytes, string sha256, CancellationToken token)
    {
        if (!File.Exists(path) || new FileInfo(path).Length != bytes)
            throw new InvalidDataException("Model is missing or has an unexpected size.");
        await using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.Asynchronous | FileOptions.SequentialScan);
        var hash = Convert.ToHexString(await SHA256.HashDataAsync(file, token)).ToLowerInvariant();
        if (!StringComparer.Ordinal.Equals(hash, sha256))
            throw new InvalidDataException("Model integrity check failed.");
    }

    // Stage as a sibling and commit only after hash/size validation. Existing
    // models remain usable on failure. Never delete or overwrite the user's input.
    public static Task ImportAsync(string source, string destination, CancellationToken token) => ImportFileAsync(source, destination, Bytes, Sha256, token);

    internal static async Task ImportFileAsync(string source, string destination, long bytes, string sha256, CancellationToken token)
    {
        if (StringComparer.OrdinalIgnoreCase.Equals(Path.GetFullPath(source), Path.GetFullPath(destination)))
        {
            await VerifyFileAsync(destination, bytes, sha256, token);
            return;
        }
        await VerifyFileAsync(source, bytes, sha256, token);
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        string temporary = destination + "." + Guid.NewGuid().ToString("N") + ".part";
        try
        {
            await using (var input = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, true))
            await using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1 << 20, true))
                await input.CopyToAsync(output, token);
            await VerifyFileAsync(temporary, bytes, sha256, token);
            token.ThrowIfCancellationRequested();
            File.Move(temporary, destination, overwrite: true);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }
}

public record Language(string Code, string Name, string NativeName)
{
    public override string ToString() => $"{Name} · {NativeName} ({Code})";
}
