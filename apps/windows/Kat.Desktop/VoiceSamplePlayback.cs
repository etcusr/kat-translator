using Kat.Core;
using System.IO;
using System.Security.Cryptography;

namespace Kat.Desktop;

/// Existing, pinned per-language Supertonic speech samples from the shared app.
/// No model initialization, user input, network, download or history creation.
internal sealed class VoiceSamplePlayback
{
    private static readonly Dictionary<string,(int bytes,string sha)> Samples=new(StringComparer.Ordinal)
    {
        ["ar"]=(97294,"d7dc31ead72a1b8f4c544504c1213cac1b28d68092778f551c1c3b3bb70735a6"),
        ["bg"]=(76129,"78c054de099df2f1b74c7cd865ab8b3caa0e81edaf59eaf6fabb27dcb8965318"),
        ["cs"]=(72133,"f7847709c9ceca3c9353040aa069ce6da9a7ddaca9dd3dad53acfa522773acc0"),
        ["da"]=(69948,"29fa04c8cd8b557db7caa6cfdf6602f74a6696dbaba101bef25a54685cb20c3a"),
        ["de"]=(91438,"7e08e8827e3e30bef87df21bd539716a29ee015c4263b48dd35bbce83b85ae82"),
        ["el"]=(72238,"b1dda1add1de57fd685ed3630d9adae44c17b09d91ec64915e6532af54276b36"),
        ["en"]=(92027,"106c28b299e8c6921d2f0072f3a10bbe9036de862186cb46950a4e3e6340035e"),
        ["es"]=(84981,"01e18661f9415417b63a2fa3f1d352ba32cf8253a7fdbb7af9a0def78642efe2"),
        ["et"]=(70726,"bb13ec240dbd25f3639b272e81b0cc44af287635d43c39927dda28e002411954"),
        ["fi"]=(73670,"46efb76bc2218793f53165a0189905acf071f2db41e4fb561b3aa223eb71f65d"),
        ["fr"]=(86543,"3361c2c079c7c55c57547af7360c530378d54f00bfc8973fcb435e016de658d0"),
        ["hi"]=(92409,"5e1a1159e7e649253e2c214d4ce4d30fc2daf0e381cf90235ef9c51151436e2b"),
        ["hr"]=(73865,"0f0335477c689ef9dbcd3b1ac38e45aed6a356b42db43baa039d56b72b36b608"),
        ["hu"]=(69892,"492cefac5c7ebd422917e870256b9224d75dc1e0553fa242d4bbaeabbd41f109"),
        ["id"]=(70749,"3fd83704de02a4e6c7c3f0aa29648ee0726829f2c82968916fc81d6b7b5508d2"),
        ["it"]=(94875,"edc1f85e2f5c709d38208e43a027605f2c3fa921b1e093c0ebdb15976640b6aa"),
        ["ja"]=(93480,"280bf7197693ef5f97c2b0082dc84d28fe64bad43ff8744ed9612b074621c62e"),
        ["ko"]=(94891,"ea64a67a2acadeaab8dfdb3cf3b76d5e4b04831bfb61c9d0386993e7cb942950"),
        ["lt"]=(76247,"37e633cdf3d8f1b7e38c57ec0bce202fa6a4f7671af6e7d8fe4264abae9d73c0"),
        ["lv"]=(73744,"1f89d55be9f7bae8f4eb5edafe537486f86e778e7d2a42284169df350da8134f"),
        ["nl"]=(75517,"f73e570a5e181013f61a8bc009477ee9a95b5fb412026e1185ba9abce559b4ea"),
        ["pl"]=(73325,"d2cf95ebc11974af48eef706327b85e7eb072d97472134d9763486902afccaf1"),
        ["pt"]=(90182,"487f31bc4d8dba24f9169052a785d1ca1c34ff5c8c1ef5793a220af08f588e84"),
        ["ro"]=(74109,"3b5cc8f26560b257d677f239a85191ee3d0daa63ab96f5c9c700e3e43f57544a"),
        ["ru"]=(104551,"c70bcdd9d58eefea182692c86609680b75b9f6b817cf007d00d94177f9be7479"),
        ["sk"]=(73548,"07a29c07ac0d996626d9e1b5093543cf5643fe6d245f052d7eab3edff3716273"),
        ["sl"]=(75126,"ad8aca04659f56dd6cd3af9ff96dce44cf3ebe5fee1b2733b8b10d6ed3708d81"),
        ["sv"]=(72963,"b46ff2ff7e5913a40c8bfede10b25815b50de89e7c27e8b99df74e2d8c9592c1"),
        ["tr"]=(89254,"bc67d0380e563a7307e5b001b7da3f5ed6726b26f05cbe960da584bd5d75e264"),
        ["uk"]=(73246,"eb2bcf199972d24ed5d1d8a91a8cf65f25d5dcdd1755fdd91a5d201762cf2a34"),
        ["vi"]=(75712,"019aa0edec489ecc1268eca02ba5a96e464e1b4e76e716893793cffacb0f5e3c"),
    };
    internal static IReadOnlyCollection<string> Languages=>Samples.Keys;
    private static string Resource(string code)=>"Kat.Windows.VoicePreview."+SpeechVoicePackage.Id+"-"+code+".m4a";
    private static readonly HashSet<string> Resources=typeof(VoiceSamplePlayback).Assembly.GetManifestResourceNames().ToHashSet(StringComparer.Ordinal);
    internal static bool Available(string code)=>SpeechVoicePackage.Supports(code)&&Samples.ContainsKey(code)&&Resources.Contains(Resource(code))&&
        File.Exists(Path.Combine(AppContext.BaseDirectory,"KatWhisperRuntime.dll"));
    private readonly Func<byte[],CancellationToken,Task> sink;
    private CancellationTokenSource? active;
    internal string? Playing{get;private set;}
    internal event Action? Changed;
    internal VoiceSamplePlayback(Func<byte[],CancellationToken,Task>? sink=null)=>this.sink=sink??HistoryAudioPlayback.PlayLocal;
    internal static async Task<byte[]> ReadAsync(string code,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(!Available(code)||!Samples.TryGetValue(code,out var desc))throw new InvalidDataException("Voice sample unavailable.");
        using var resource=typeof(VoiceSamplePlayback).Assembly.GetManifestResourceStream(Resource(code))??throw new InvalidDataException("Voice sample unavailable.");
        if(resource.Length!=desc.bytes||desc.bytes>1048576)throw new InvalidDataException("Unexpected voice sample size.");
        byte[] bytes=new byte[desc.bytes];await resource.ReadExactlyAsync(bytes,token);
        if(!Convert.ToHexString(SHA256.HashData(bytes)).Equals(desc.sha,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Voice sample integrity failed.");
        var pcm=await AudioFileInput.DecodeBundledM4aAsync(bytes,token);
        if(pcm.Length is <1 or >30*16000)throw new InvalidDataException("Voice sample duration bounds.");
        token.ThrowIfCancellationRequested();
        byte[] wave=HistoryMedia.Audio(pcm);HistoryAudioPlayback.Validate(wave);return wave;
    }
    internal async Task ToggleAsync(string code,Func<Task> prepare)
    {
        if(active!=null){Stop();return;}
        if(!Available(code))return;
        using var token=new CancellationTokenSource();active=token;Playing=code;Changed?.Invoke();
        try{await prepare();token.Token.ThrowIfCancellationRequested();var wav=await ReadAsync(code,token.Token);
            token.Token.ThrowIfCancellationRequested();await sink(wav,token.Token);token.Token.ThrowIfCancellationRequested();}
        catch(OperationCanceledException) when(token.IsCancellationRequested){}
        finally{active=null;Playing=null;Changed?.Invoke();}
    }
    internal void Stop()=>active?.Cancel();
}
