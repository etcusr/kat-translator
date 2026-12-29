using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace Kat.Core;

public enum TranslationAccess { Offline,Automatic,Online }

/// <summary>One local account, explicit browser authentication and explicit
/// online translation. No account export, browser credential access or startup requests.</summary>
public sealed class PlanConnection : IDisposable
{
    private readonly IPlanStore store;
    private readonly HttpClient client;
    private readonly SemaphoreSlim operations=new(1,1);
    private byte[]? catalog;
    private DateTimeOffset catalogTime;
    public PlanConnection():this(new ProtectedPlanStore(),new HttpClientHandler{
        AllowAutoRedirect=false,UseCookies=false,UseDefaultCredentials=false,AutomaticDecompression=DecompressionMethods.None}){}
    internal PlanConnection(IPlanStore store,HttpMessageHandler transport)
    {this.store=store;client=new HttpClient(transport){Timeout=TimeSpan.FromMinutes(5)};}
    public bool Connected=>store.Read().Grant!=null;
    public async Task SignInAsync(CancellationToken token)
    {
        await operations.WaitAsync(token);
        try
        {
            var record=store.Read();
            if(record.Grant!=null)throw new PlanException(PlanProblem.Denied);
            store.Write(record);
            var (login,callback)=await PlanBrowser.SignInAsync(record.Host,record.Client,token);
            await Authorize(record,login,callback,token);
        }finally{operations.Release();}
    }
    internal async Task Authorize(PlanRecord record,PlanLogin login,string callback,CancellationToken token)
    {
        var pair=login.Resolve(callback);
        if(record.Client!=login.Registered||record.Grant!=null)throw new PlanException(PlanProblem.Denied);
        record.Client=pair.client;store.Write(record);
        await Exchange(record,login,pair.code,token);catalog=null;
    }
    public async Task<bool> SignOutAsync(CancellationToken token)
    {
        await operations.WaitAsync(token);
        try
        {
            var record=store.Read();string? refresh=record.Grant?.Refresh;record.Grant=null;
            store.Write(record);catalog=null;
            if(string.IsNullOrEmpty(refresh)||string.IsNullOrEmpty(record.Client))return true;
            try
            {
                _=await Request(PlanLogin.Auth+"/api/accounts/oauth/revoke",null,new(){
                    ["token"]=refresh,["token_type_hint"]="refresh_token",["client_id"]=record.Client},token);
                return true;
            }
            catch(PlanException){return false;}
        }finally{operations.Release();}
    }
    private static PlanException RefreshError(HttpStatusCode code,byte[] bytes)
    {
        if(code is not (HttpStatusCode.BadRequest or HttpStatusCode.Unauthorized))return PlanException.Status(code);
        try
        {
            using var doc=PlanWire.Parse(bytes);var e=PlanWire.Property(doc.RootElement,"error");
            string? value=PlanWire.String(e,"code")??PlanWire.String(doc.RootElement,"error")??PlanWire.String(doc.RootElement,"code");
            if(value is "invalid_grant" or "invalid_refresh_token" or "token_expired" or "refresh_token_expired" or "refresh_token_invalidated" or "refresh_token_reused")return new(PlanProblem.SignedOut);
            if(value=="invalid_client")return new(PlanProblem.NoPermission);
        }catch(PlanException){}
        return new(PlanProblem.Network);
    }
    private async Task<PlanGrant> Exchange(PlanRecord old,PlanLogin? login,string? code,CancellationToken token)
    {
        if(string.IsNullOrEmpty(old.Client))throw new PlanException(PlanProblem.SignedOut);
        var form=new Dictionary<string,string>{{"client_id",old.Client},{"resource",PlanLogin.Resource}};
        if(login!=null&&code!=null){form["grant_type"]="authorization_code";form["code"]=code;form["redirect_uri"]=login.Redirect;form["code_verifier"]=login.Verifier;}
        else if(old.Grant!=null){form["grant_type"]="refresh_token";form["refresh_token"]=old.Grant.Refresh;}
        else throw new PlanException(PlanProblem.SignedOut);
        byte[] keys=await Request(PlanLogin.Auth+"/.well-known/jwks.json",null,null,token);
        byte[] data=await Request(PlanLogin.Auth+"/api/accounts/oauth/token",null,form,token);
        using var doc=PlanWire.Parse(data);var root=doc.RootElement;
        string? access=PlanWire.String(root,"access_token"),refresh=PlanWire.String(root,"refresh_token")??old.Grant?.Refresh;
        var expires=PlanWire.Property(root,"expires_in");
        if(!string.Equals(PlanWire.String(root,"token_type"),"bearer",StringComparison.OrdinalIgnoreCase)||
           string.IsNullOrWhiteSpace(access)||access.Length>65536||string.IsNullOrWhiteSpace(refresh)||refresh.Length>65536||
           expires.ValueKind!=JsonValueKind.Number||!expires.TryGetDouble(out double seconds)||!double.IsFinite(seconds)||seconds<=0||seconds>31_536_000)
            throw new PlanException(PlanProblem.Invalid);
        var scopes=PlanWire.String(root,"scope")?.Split(' ',StringSplitOptions.RemoveEmptyEntries)??old.Grant?.Scopes??[];
        if(!scopes.Contains("chatgpt.tokens.use.direct")||!scopes.Contains("resource.invoke"))throw new PlanException(PlanProblem.NoPermission);
        if(PlanWire.String(root,"id_token") is string jwt)
        {
            string sub=PlanLogin.Identity(jwt,old.Client,login?.Nonce,keys,DateTimeOffset.UtcNow);
            if(old.Subject!=null&&old.Subject!=sub)throw new PlanException(PlanProblem.Denied);
            old.Subject=sub;
        }
        else if(login!=null||old.Subject==null)throw new PlanException(PlanProblem.Denied);
        token.ThrowIfCancellationRequested();
        old.Grant=new PlanGrant{Access=access,Refresh=refresh,Scopes=scopes,Expires=DateTimeOffset.UtcNow.AddSeconds(seconds)};
        store.Write(old);return old.Grant;
    }
    private async Task<PlanGrant> Current(string? rejected,CancellationToken token)
    {
        var record=store.Read();
        if(record.Grant==null)throw new PlanException(PlanProblem.SignedOut);
        if(record.Grant.Expires>DateTimeOffset.UtcNow.AddSeconds(60)&&record.Grant.Access!=rejected)return record.Grant;
        try{return await Exchange(record,null,null,token);}
        catch(PlanException e) when(e.Problem==PlanProblem.SignedOut){record.Grant=null;store.Write(record);throw;}
    }
    // Only fixed routes defined by Kat's existing Plan implementation. No
    // arbitrary destinations; authorization never follows an HTTP redirect.
    private static HttpRequestMessage MakeRequest(string route,string? bearer,Dictionary<string,string>? form,byte[]? body=null)
    {
        if(route is not (PlanLogin.Auth+"/.well-known/jwks.json" or PlanLogin.Auth+"/api/accounts/oauth/token" or
           PlanLogin.Auth+"/api/accounts/oauth/revoke" or PlanLogin.Resource+"/models" or PlanLogin.Resource+"/responses"))
            throw new PlanException(PlanProblem.Invalid);
        var request=new HttpRequestMessage(form!=null||body!=null?HttpMethod.Post:HttpMethod.Get,route);
        if(bearer!=null)
        {
            if(!route.StartsWith(PlanLogin.Resource+"/",StringComparison.Ordinal))throw new PlanException(PlanProblem.Invalid);
            request.Headers.Authorization=new AuthenticationHeaderValue("Bearer",bearer);
        }
        if(form!=null)request.Content=new FormUrlEncodedContent(form);
        if(body!=null){request.Content=new ByteArrayContent(body);request.Content.Headers.ContentType=new MediaTypeHeaderValue("application/json");request.Headers.Accept.ParseAdd("text/event-stream");}
        return request;
    }
    private async Task<HttpResponseMessage> Send(HttpRequestMessage req,CancellationToken token)
    {
        try{return await client.SendAsync(req,HttpCompletionOption.ResponseHeadersRead,token);}
        catch(OperationCanceledException) when(!token.IsCancellationRequested){throw new PlanException(PlanProblem.Network);}
        catch(HttpRequestException){throw new PlanException(PlanProblem.Network);}
    }
    private static async Task<int> Read(Stream stream,Memory<byte> data,CancellationToken token)
    {
        using var idle=CancellationTokenSource.CreateLinkedTokenSource(token);idle.CancelAfter(TimeSpan.FromSeconds(60));
        try{return await stream.ReadAsync(data,idle.Token);}
        catch(OperationCanceledException) when(!token.IsCancellationRequested){throw new PlanException(PlanProblem.Network);}
        catch(IOException){throw new PlanException(PlanProblem.Network);}
    }
    private static async Task<byte[]> AllBytes(HttpContent content,CancellationToken token)
    {
        if(content.Headers.ContentLength>PlanWire.MaximumResponse)throw new PlanException(PlanProblem.TooLarge);
        await using Stream stream=await content.ReadAsStreamAsync(token);
        using var buffer=new MemoryStream();var chunk=new byte[32768];
        while(true){int n=await Read(stream,chunk,token);if(n==0)break;if(buffer.Length+n>PlanWire.MaximumResponse)throw new PlanException(PlanProblem.TooLarge);buffer.Write(chunk,0,n);}
        return buffer.ToArray();
    }
    private async Task<byte[]> Request(string route,string? bearer,Dictionary<string,string>? form,CancellationToken token)
    {
        using var req=MakeRequest(route,bearer,form);using var response=await Send(req,token);
        byte[] bytes=await AllBytes(response.Content,token);
        if(response.StatusCode!=HttpStatusCode.OK)
        {
            if(form?.GetValueOrDefault("grant_type")=="refresh_token")throw RefreshError(response.StatusCode,bytes);
            if(response.StatusCode==HttpStatusCode.BadRequest&&form!=null)throw new PlanException(PlanProblem.Denied);
            throw PlanException.Status(response.StatusCode);
        }
        return bytes;
    }
    public async Task<PlanTextResult> TranslateTextAsync(string input,Language source,Language target,Action<string?>? draft,CancellationToken token)
    {
        await operations.WaitAsync(token);
        try
        {
            var grant=await Current(null,token);
            try{return await Perform(input,source,target,grant,draft,token);}
            catch(PlanException e) when(e.Problem==PlanProblem.SignedOut)
            {
                token.ThrowIfCancellationRequested();catalog=null;
                var renewed=await Current(grant.Access,token);
                try{return await Perform(input,source,target,renewed,draft,token);}
                catch(PlanException second) when(second.Problem==PlanProblem.SignedOut){throw new PlanException(PlanProblem.NoPermission);}
            }
        }
        finally{operations.Release();}
    }
    private async Task<PlanTextResult> Perform(string input,Language source,Language target,PlanGrant grant,Action<string?>? draft,CancellationToken token)
    {
        if(catalog==null||catalogTime<DateTimeOffset.UtcNow.AddMinutes(-5))
        {catalog=await Request(PlanLogin.Resource+"/models",grant.Access,null,token);catalogTime=DateTimeOffset.UtcNow;}
        var choose=PlanWire.Choose(catalog);
        var body=PlanWire.Request(input,source,target,choose);
        using var req=MakeRequest(PlanLogin.Resource+"/responses",grant.Access,null,body);
        using var response=await Send(req,token);
        if(response.StatusCode!=HttpStatusCode.OK)throw PlanException.Status(response.StatusCode);
        if(response.Content.Headers.ContentLength>PlanWire.MaximumResponse)throw new PlanException(PlanProblem.TooLarge);
        var result=new PlanWire.StreamResult(input,source,choose,draft);
        await using var stream=await response.Content.ReadAsStreamAsync(token);
        var chunk=new byte[16384];using var line=new MemoryStream();int total=0;var utf8=new UTF8Encoding(false,true);var deadline=System.Diagnostics.Stopwatch.StartNew();
        try
        {
            while(true)
            {
                if(deadline.Elapsed>TimeSpan.FromMinutes(5))throw new PlanException(PlanProblem.Network);
                int n=await Read(stream,chunk,token);if(n==0)break;
                total+=n;if(total>PlanWire.MaximumResponse)throw new PlanException(PlanProblem.TooLarge);
                int offset=0;
                while(offset<n)
                {
                    token.ThrowIfCancellationRequested();
                    int end=Array.IndexOf(chunk,(byte)'\n',offset,n-offset);
                    if(end<0){line.Write(chunk,offset,n-offset);break;}
                    if(line.Length==0)result.Line(utf8.GetString(chunk,offset,end-offset).TrimEnd('\r'));
                    else{
                        line.Write(chunk,offset,end-offset);
                        result.Line(utf8.GetString(line.GetBuffer(),0,(int)line.Length).TrimEnd('\r'));
                        line.SetLength(0);
                    }
                    offset=end+1;
                }
            }
            if(line.Length!=0)result.Line(utf8.GetString(line.GetBuffer(),0,(int)line.Length).TrimEnd('\r'));
        }catch(DecoderFallbackException){throw new PlanException(PlanProblem.Invalid);}
        token.ThrowIfCancellationRequested();return result.Finish();
    }
    public void Dispose(){client.Dispose();operations.Dispose();}
}

public static class PlanRouting
{
    public static async Task<(string result,bool online)> TextAsync(TranslationAccess access,bool approved,
        Func<CancellationToken,Task<string>> network,Func<CancellationToken,Task<string>> offline,
        Action? fallback,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(access==TranslationAccess.Offline)return(await offline(token),false);
        if(!approved)
        {
            if(access==TranslationAccess.Automatic){fallback?.Invoke();return(await offline(token),false);}
            throw new PlanException(PlanProblem.Denied);
        }
        try{return(await network(token),true);}
        catch(PlanException e) when(access==TranslationAccess.Automatic&&e.CanFallback)
        {token.ThrowIfCancellationRequested();fallback?.Invoke();return(await offline(token),false);}
    }
}

/// Only recognized text and explicit language identifiers cross this route.
/// The caller owns the OCR bitmap locally; no image object/path/metadata accepted.
public static class ImageTextRoute
{
    public static Task<(string result,bool online)> TranslateAsync(TranslationAccess access,bool approved,string recognized,Language source,Language target,
        Func<string,Language,Language,CancellationToken,Task<string>> network,Func<CancellationToken,Task<string>> offline,Action? fallback,CancellationToken token)
    {
        if(string.IsNullOrWhiteSpace(recognized))throw new ArgumentException("Recognized text required.");
        return PlanRouting.TextAsync(access,approved,t=>{
            if(!PlanLanguages.Supports(source.Code)||!PlanLanguages.Supports(target.Code))throw new PlanException(PlanProblem.Unavailable);
            return network(recognized,source,target,t);
        },offline,fallback,token);
    }
}
