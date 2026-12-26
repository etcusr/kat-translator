using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Kat.Core;

// Same existing Kat desktop delegated Plan endpoints; no API key/cookie
// extraction or copied client identity. Each installation registers explicitly.
internal sealed class PlanLogin
{
    internal const string Auth="https://auth.openai.com",Resource="https://api.openai.com/v1",Dynamic="dynamic_agent_client";
    internal string State {get;}=Random();
    internal string Nonce {get;}=Random();
    internal string Verifier {get;}=Random();
    internal string Redirect {get;}
    internal string? Registered {get;}
    internal Uri BrowserUrl {get;}
    internal PlanLogin(int port,string host,string? registered)
    {
        if(port is <=0 or >65535||string.IsNullOrEmpty(host)||registered==Dynamic)throw new PlanException(PlanProblem.Denied);
        Registered=registered;Redirect=$"http://127.0.0.1:{port}/auth/callback";
        var fields=new Dictionary<string,string>{
            ["client_id"]=registered??Dynamic,["ext_agent_host_id"]=host,["response_type"]="code",
            ["redirect_uri"]=Redirect,["scope"]="openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            ["resource"]=Resource,["state"]=State,["nonce"]=Nonce,["code_challenge_method"]="S256",
            ["code_challenge"]=Base64Url(SHA256.HashData(Encoding.UTF8.GetBytes(Verifier)))};
        if(registered==null)fields["agent_name_hint"]="Kat translator";
        BrowserUrl=new Uri(Auth+"/api/accounts/authorize?"+Form(fields));
    }
    private static string Random()=>Base64Url(RandomNumberGenerator.GetBytes(32));
    internal static string Base64Url(byte[] bytes)=>Convert.ToBase64String(bytes).TrimEnd('=').Replace('+','-').Replace('/','_');
    internal static byte[] Decode(string value)
    {
        if(value.Length>1_000_000||value.Any(x=>!char.IsAsciiLetterOrDigit(x)&&x!='-'&&x!='_'))throw new PlanException(PlanProblem.Invalid);
        try{return Convert.FromBase64String(value.Replace('-','+').Replace('_','/')+new string('=',(4-value.Length%4)%4));}
        catch(FormatException){throw new PlanException(PlanProblem.Invalid);}
    }
    internal static string Form(IEnumerable<KeyValuePair<string,string>> fields)=>string.Join("&",fields.OrderBy(x=>x.Key,StringComparer.Ordinal).Select(x=>Uri.EscapeDataString(x.Key)+"="+Uri.EscapeDataString(x.Value)));
    private Dictionary<string,string> Values(string callback)
    {
        if(callback.Length>16384||!callback.StartsWith(Redirect+"?",StringComparison.Ordinal)||
           !Uri.TryCreate(callback,UriKind.Absolute,out var url)||url.Fragment.Length!=0)throw new PlanException(PlanProblem.Denied);
        var values=new Dictionary<string,string>(StringComparer.Ordinal);
        foreach(var pair in url.Query.TrimStart('?').Split('&'))
        {
            var fields=pair.Split('=',2);
            if(fields.Length!=2||!values.TryAdd(Uri.UnescapeDataString(fields[0]),Uri.UnescapeDataString(fields[1])))throw new PlanException(PlanProblem.Denied);
        }
        if(!values.TryGetValue("state",out string? state)||!CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(State),Encoding.UTF8.GetBytes(state)))
            throw new PlanException(PlanProblem.Denied);
        return values;
    }
    internal bool DeniedCallback(string callback)
    {
        try{return Values(callback).ContainsKey("error");}catch(PlanException){return false;}
    }
    internal (string code,string client) Resolve(string callback)
    {
        var values=Values(callback);
        if(values.ContainsKey("error")||!values.TryGetValue("code",out string? code)||string.IsNullOrWhiteSpace(code)||code.Length>4096)
            throw new PlanException(PlanProblem.Denied);
        string? client=values.TryGetValue("client_id",out var returnedClient)?returnedClient:Registered;
        if(string.IsNullOrWhiteSpace(client)||client==Dynamic||client.Length>256||(Registered!=null&&Registered!=client))
            throw new PlanException(PlanProblem.Denied);
        return (code,client);
    }
    internal static string Identity(string jwt,string client,string? nonce,byte[] keys,DateTimeOffset now)
    {
        var parts=jwt.Split('.');
        if(parts.Length!=3)throw new PlanException(PlanProblem.Invalid);
        using var header=PlanWire.Parse(Decode(parts[0]));using var set=PlanWire.Parse(keys);
        string? kid=PlanWire.String(header.RootElement,"kid");
        if(kid==null||PlanWire.String(header.RootElement,"alg")!="RS256")throw new PlanException(PlanProblem.Invalid);
        var list=PlanWire.Property(set.RootElement,"keys");
        if(list.ValueKind!=JsonValueKind.Array)throw new PlanException(PlanProblem.Invalid);
        var found=list.EnumerateArray().Where(k=>PlanWire.String(k,"kid")==kid&&PlanWire.String(k,"kty")=="RSA"&&
            (PlanWire.String(k,"alg") is null or "RS256")&&(PlanWire.String(k,"use") is null or "sig")).ToArray();
        if(found.Length!=1)throw new PlanException(PlanProblem.Invalid);
        byte[] modulus=Decode(PlanWire.String(found[0],"n")??""),exponent=Decode(PlanWire.String(found[0],"e")??"");
        if(modulus.Length is <256 or >1024||exponent.Length is <1 or >8)throw new PlanException(PlanProblem.Invalid);
        try
        {
            using var rsa=RSA.Create();rsa.ImportParameters(new RSAParameters{Modulus=modulus,Exponent=exponent});
            if(!rsa.VerifyData(Encoding.ASCII.GetBytes(parts[0]+"."+parts[1]),Decode(parts[2]),HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1))
                throw new PlanException(PlanProblem.Invalid);
        }catch(CryptographicException){throw new PlanException(PlanProblem.Invalid);}
        using var claims=PlanWire.Parse(Decode(parts[1]));var root=claims.RootElement;
        string? sub=PlanWire.String(root,"sub"),azp=PlanWire.String(root,"azp");
        var exp=PlanWire.Property(root,"exp");var nbf=PlanWire.Property(root,"nbf");
        if(PlanWire.String(root,"iss")!=Auth||string.IsNullOrEmpty(sub)||exp.ValueKind!=JsonValueKind.Number||
           !exp.TryGetDouble(out double expires)||!double.IsFinite(expires)||expires<=now.ToUnixTimeSeconds()||
           (nbf.ValueKind!=JsonValueKind.Undefined&&(nbf.ValueKind!=JsonValueKind.Number||!nbf.TryGetDouble(out double from)||!double.IsFinite(from)||from>now.ToUnixTimeSeconds()+60))||
           (nonce!=null&&PlanWire.String(root,"nonce")!=nonce))
            throw new PlanException(PlanProblem.Invalid);
        var aud=PlanWire.Property(root,"aud");
        string[] audience=aud.ValueKind switch{JsonValueKind.String=>new[]{aud.GetString()!},JsonValueKind.Array=>aud.EnumerateArray().Select(v=>v.ValueKind==JsonValueKind.String?v.GetString()!:"").ToArray(),_=>[]};
        if(!audience.Contains(client)||(audience.Length!=1&&azp!=client)||(azp!=null&&azp!=client))throw new PlanException(PlanProblem.Invalid);
        return sub;
    }
}

internal static class PlanBrowser
{
    // Called only by the explicit UI Sign in action.
    internal static async Task<(PlanLogin login,string callback)> SignInAsync(string host,string? registered,CancellationToken token,Action<Uri>? present=null)
    {
        using var limit=CancellationTokenSource.CreateLinkedTokenSource(token);limit.CancelAfter(TimeSpan.FromMinutes(4));
        using var listener=new TcpListener(IPAddress.Loopback,0);
        listener.Start(4);
        var login=new PlanLogin(((IPEndPoint)listener.LocalEndpoint).Port,host,registered);
        try
        {
            if(present!=null)present(login.BrowserUrl);
            else Process.Start(new ProcessStartInfo(login.BrowserUrl.AbsoluteUri){UseShellExecute=true});
            while(true)
            {
                using TcpClient client=await listener.AcceptTcpClientAsync(limit.Token);
                using var shortLimit=CancellationTokenSource.CreateLinkedTokenSource(limit.Token);shortLimit.CancelAfter(TimeSpan.FromSeconds(5));
                var stream=client.GetStream();
                string? callback=null;bool denied=false;
                try
                {
                    var bytes=new byte[16384];int total=0;
                    while(total<bytes.Length)
                    {
                        int n=await stream.ReadAsync(bytes.AsMemory(total),shortLimit.Token);if(n==0)break;
                        total+=n;
                        string header=Encoding.ASCII.GetString(bytes,0,total);
                        if(!header.Contains("\r\n\r\n",StringComparison.Ordinal))continue;
                        var first=header.Split("\r\n",2)[0].Split(' ');
                        if(first.Length==3&&first[0]=="GET"&&first[1].StartsWith("/auth/callback?",StringComparison.Ordinal)&&first[2].StartsWith("HTTP/1.",StringComparison.Ordinal))
                        {
                            string candidate=$"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}"+first[1];
                            try{login.Resolve(candidate);callback=candidate;}catch(PlanException){denied=login.DeniedCallback(candidate);}
                        }
                        break;
                    }
                    string body=denied?"Sign-in was not completed. Return to Kat translator.":callback==null?"Invalid or expired Kat sign-in callback.":"Return to Kat translator to finish signing in.";
                    string status=callback==null?"400 Bad Request":"200 OK";
                    string response=$"HTTP/1.1 {status}\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'\r\nConnection: close\r\nContent-Length: {Encoding.UTF8.GetByteCount(body)}\r\n\r\n{body}";
                    await stream.WriteAsync(Encoding.UTF8.GetBytes(response),shortLimit.Token);
                    if(denied)throw new PlanException(PlanProblem.Denied);
                    if(callback!=null)return(login,callback);
                }catch(OperationCanceledException) when(!limit.IsCancellationRequested){}catch(IOException){}
            }
        }
        catch(OperationCanceledException) when(!token.IsCancellationRequested){throw new PlanException(PlanProblem.Denied);}
        catch(Exception e) when(e is IOException or SocketException or System.ComponentModel.Win32Exception){throw new PlanException(PlanProblem.Denied);}
        finally{listener.Stop();}
    }
}

internal sealed class PlanRecord
{
    public string Host{get;set;}="urn:uuid:"+Guid.NewGuid().ToString();
    public string? Client{get;set;}
    public string? Subject{get;set;}
    public PlanGrant? Grant{get;set;}
}
internal sealed class PlanGrant
{
    public string Access{get;set;}="";
    public string Refresh{get;set;}="";
    public string[] Scopes{get;set;}=[];
    public DateTimeOffset Expires{get;set;}
}
internal interface IPlanStore{PlanRecord Read();void Write(PlanRecord value);}

// Same-user DPAPI; no plaintext tokens on disk, no LocalMachine scope,
// no credential reuse/export. Corrupt records are errors, never silently replaced.
internal sealed class ProtectedPlanStore(string? testPath=null):IPlanStore
{
    private string PathName=>testPath??Path.Combine(VoxPackage.StorageRoot,"chatgpt-account.dpapi");
    [StructLayout(LayoutKind.Sequential)]private struct Blob{public int Length;public nint Data;}
    [DllImport("crypt32.dll",SetLastError=true,CharSet=CharSet.Unicode)]
    [return:MarshalAs(UnmanagedType.Bool)]private static extern bool CryptProtectData(ref Blob input,string? description,nint entropy,nint reserved,nint prompt,int flags,out Blob output);
    [DllImport("crypt32.dll",SetLastError=true,CharSet=CharSet.Unicode)]
    [return:MarshalAs(UnmanagedType.Bool)]private static extern bool CryptUnprotectData(ref Blob input,nint description,nint entropy,nint reserved,nint prompt,int flags,out Blob output);
    [DllImport("kernel32.dll")]private static extern nint LocalFree(nint memory);
    private static byte[] Transform(byte[] bytes,bool protect)
    {
        if(bytes.Length is <=0 or >262144)throw new PlanException(PlanProblem.CredentialStorage);
        Blob input=new(){Length=bytes.Length,Data=Marshal.AllocHGlobal(bytes.Length)};Blob output=default;
        try
        {
            Marshal.Copy(bytes,0,input.Data,bytes.Length);
            bool ok=protect?CryptProtectData(ref input,"Kat ChatGPT account",0,0,0,1,out output):
                CryptUnprotectData(ref input,0,0,0,0,1,out output);
            if(!ok||output.Length is <=0 or >262144||output.Data==0)throw new PlanException(PlanProblem.CredentialStorage);
            var result=new byte[output.Length];Marshal.Copy(output.Data,result,0,result.Length);return result;
        }
        finally
        {
            Marshal.Copy(new byte[input.Length],0,input.Data,input.Length);Marshal.FreeHGlobal(input.Data);
            if(output.Data!=0){if(output.Length is >0 and <=262144)Marshal.Copy(new byte[output.Length],0,output.Data,output.Length);LocalFree(output.Data);}
        }
    }
    public PlanRecord Read()
    {
        try
        {
            if(!File.Exists(PathName))return new PlanRecord();
            if(new FileInfo(PathName).Length>262144)throw new PlanException(PlanProblem.CredentialStorage);
            byte[] data=Transform(File.ReadAllBytes(PathName),false);
            try{return JsonSerializer.Deserialize<PlanRecord>(data)??throw new PlanException(PlanProblem.CredentialStorage);}
            finally{CryptographicOperations.ZeroMemory(data);}
        }
        catch(Exception e) when(e is IOException or UnauthorizedAccessException or JsonException){throw new PlanException(PlanProblem.CredentialStorage);}
    }
    public void Write(PlanRecord value)
    {
        string part=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        byte[] data=JsonSerializer.SerializeToUtf8Bytes(value);
        try
        {
            byte[] encrypted=Transform(data,true);Directory.CreateDirectory(Path.GetDirectoryName(PathName)!);
            using(var file=new FileStream(part,FileMode.CreateNew,FileAccess.Write,FileShare.None)){file.Write(encrypted);file.Flush(true);}
            File.Move(part,PathName,true);
        }
        catch(Exception e) when(e is IOException or UnauthorizedAccessException){throw new PlanException(PlanProblem.CredentialStorage);}
        finally{CryptographicOperations.ZeroMemory(data);try{if(File.Exists(part))File.Delete(part);}catch(IOException){}}
    }
}
