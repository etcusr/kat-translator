using Kat.Core;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

internal static class PlanProtocolAcceptance
{
    internal static void Fragments()
    {
        var source=VoxPackage.Languages.Single(l=>l.Code=="en");
        static string Event(object frame)=>"data: "+JsonSerializer.Serialize(frame);
        static string Delta(string text)=>Event(new{type="response.output_text.delta",delta=text});
        static string Done(string json)=>Event(new{type="response.completed",response=new{status="completed",
            output=new[]{new{type="message",role="assistant",content=new[]{new{type="output_text",text=json}}}}}});
        const string start="{\"language\":\"en\",\"blocks\":[{\"translation\":\"";
        const string end="\"}]}";
        const string slice="перевод ";
        const int count=2048;
        var body=string.Concat(Enumerable.Repeat(slice,count));
        string? preview=null;
        var stream=new PlanWire.StreamResult("Test",source,new("fixture",true),value=>preview=value);
        stream.Line(Delta(start));
        string frame=Delta(slice);
        long bytes=GC.GetAllocatedBytesForCurrentThread();
        var timer=System.Diagnostics.Stopwatch.StartNew();
        for(int i=0;i<count;i++)stream.Line(frame);
        Console.WriteLine($"STREAM frames={count} ms={timer.Elapsed.TotalMilliseconds:F1} allocated_bytes={GC.GetAllocatedBytesForCurrentThread()-bytes}");
        stream.Line(Delta(end));
        stream.Line(Done(start+body+end));
        if(preview!=body||stream.Finish().Translation!=body.TrimEnd())throw new Exception("Fragmented UTF-8 draft changed.");

        string blocks=start+"один\"},{\"translation\":\"два\"},{\"translation\":\"три"+end;
        var lines=new PlanWire.StreamResult("one\r\ntwo\n\n\nthree",source,new("fixture",false),x=>preview=x);
        lines.Line(Delta(blocks));
        lines.Line(Done(blocks));
        if(preview!="один\nдва\n\n\nтри"||preview!=lines.Finish().Translation)
            throw new Exception("Hard line spacing differs between preview and final.");
        string? prefix=null;
        var partial=new PlanWire.StreamResult("a\nb",source,new("fixture",false),x=>prefix=x);
        partial.Line(Delta(start+"раз\"},{\"translation\":\""));
        if(prefix!="раз")throw new Exception("An empty draft block erased the preceding line.");
        static string Response(params string[] values)=>JsonSerializer.Serialize(new{language="en",
            blocks=values.Select(value=>new{translation=value}).ToArray()});
        void Layout(string original,string json,string expected)
        {
            string? shown=null;
            var check=new PlanWire.StreamResult(original,source,new("fixture",false),x=>shown=x);
            check.Line(Delta(json));check.Line(Done(json));
            if(check.Finish().Translation!=expected||shown!=expected)
                throw new Exception("Online draft or result dropped structural whitespace.");
        }
        Layout("\r\n  one \t\r\n\t two\r\n\r\nthree \n",Response("один","два","три"),"\n  один \t\n\t два\n\nтри \n");
        Layout("one\u2028two\u2029three",Response("один","два","три"),"один\nдва\nтри");
        var many=Enumerable.Range(1,257).Select(x=>x.ToString()).ToArray();
        Layout(string.Join("\n\n  ",many),Response(string.Join("\n",many)),string.Join("\n\n  ",many));
        foreach(string malformed in new[]{Response("one"),Response("one\nextra","two"),Response("one"," ")}){
            var invalid=new PlanWire.StreamResult("a\nb",source,new("fixture",false),null);
            invalid.Line(Done(malformed));
            try{invalid.Finish();throw new Exception("Invalid per-line response admitted.");}
            catch(PlanException ex) when(ex.Problem==PlanProblem.Invalid){}
        }
        Console.WriteLine("STREAM_PASS fragmented text, indentation, 257 lines, malformed layout and final output.");
    }

    internal static async Task Run()
    {
        var from=VoxPackage.Languages.Single(l=>l.Code=="en");var to=VoxPackage.Languages.Single(l=>l.Code=="ru");
        const string input="The library opens.\n\nIt closes at six.";
        const string output="Библиотека открывается.\n\nОна закрывается в шесть.";
        var login=new PlanLogin(54321,"urn:uuid:synthetic",null);
        string callback=login.Redirect+"?state="+login.State+"&code=synthetic-code&client_id=synthetic-client";
        if(login.Resolve(callback)!=("synthetic-code","synthetic-client")||login.BrowserUrl.Host!="auth.openai.com"||
           !login.BrowserUrl.Query.Contains("code_challenge_method=S256"))throw new Exception("PKCE callback gate");
        void Reject(Action action){try{action();throw new Exception("Invalid protocol input accepted");}catch(PlanException){}}
        Reject(()=>login.Resolve(callback+"&state=duplicate"));
        Reject(()=>login.Resolve(callback.Replace(login.State,"wrong")));
        Reject(()=>login.Resolve(callback.Replace("synthetic-client",PlanLogin.Dynamic)));
        // Real ephemeral IPv4 loopback, not a provider request or browser.
        Task? browserFixture=null;
        using(var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(15)))
        {
            var attempt=await PlanBrowser.SignInAsync("urn:uuid:synthetic",null,timeout.Token,uri=>{
                browserFixture=Task.Run(async()=>{
                    var query=uri.Query.TrimStart('?').Split('&').Select(x=>x.Split('=',2)).ToDictionary(x=>x[0],x=>Uri.UnescapeDataString(x[1]));
                    var redirect=new Uri(query["redirect_uri"]);
                    if(redirect.Host!="127.0.0.1")throw new Exception("OAuth listener not IPv4 loopback");
                    using var local=new HttpClient(new HttpClientHandler{UseProxy=false,AllowAutoRedirect=false});
                    using var wrong=await local.GetAsync(redirect+"?state=wrong&code=synthetic-code&client_id=synthetic-client",timeout.Token);
                    if(wrong.StatusCode!=HttpStatusCode.BadRequest)throw new Exception("Wrong state accepted by callback listener");
                    using var right=await local.GetAsync(redirect+"?state="+query["state"]+"&code=synthetic-code&client_id=synthetic-client",timeout.Token);
                    if(right.StatusCode!=HttpStatusCode.OK)throw new Exception("Correct state rejected by callback listener");
                    string page=await right.Content.ReadAsStringAsync(timeout.Token);
                    if(page.Contains(query["state"])||page.Contains("synthetic-code"))throw new Exception("Callback leaked credential/state");
                },timeout.Token);
            });
            await (browserFixture??throw new Exception("Missing fixture"));
            if(attempt.login.Resolve(attempt.callback)!=("synthetic-code","synthetic-client"))throw new Exception("Loopback callback mismatch");
        }
        using var key=RSA.Create(2048);var pub=key.ExportParameters(false);
        byte[] jwks=JsonSerializer.SerializeToUtf8Bytes(new{keys=new[]{new{kty="RSA",kid="test",alg="RS256",use="sig",n=PlanLogin.Base64Url(pub.Modulus!),e=PlanLogin.Base64Url(pub.Exponent!)}}});
        string Jwt(string nonce,string aud)
        {
            string head=PlanLogin.Base64Url(JsonSerializer.SerializeToUtf8Bytes(new{alg="RS256",kid="test"}));
            string body=PlanLogin.Base64Url(JsonSerializer.SerializeToUtf8Bytes(new{iss=PlanLogin.Auth,sub="synthetic-subject",aud,nonce,exp=DateTimeOffset.UtcNow.AddMinutes(10).ToUnixTimeSeconds()}));
            return head+"."+body+"."+PlanLogin.Base64Url(key.SignData(Encoding.ASCII.GetBytes(head+"."+body),HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1));
        }
        string jwt=Jwt(login.Nonce,"synthetic-client");
        if(PlanLogin.Identity(jwt,"synthetic-client",login.Nonce,jwks,DateTimeOffset.UtcNow)!="synthetic-subject")throw new Exception("Signed identity verification failed");
        Reject(()=>PlanLogin.Identity(Jwt("wrong","synthetic-client"),"synthetic-client",login.Nonce,jwks,DateTimeOffset.UtcNow));
        Reject(()=>PlanLogin.Identity(Jwt(login.Nonce,"other-client"),"synthetic-client",login.Nonce,jwks,DateTimeOffset.UtcNow));
        Reject(()=>PlanLogin.Identity(jwt[..jwt.LastIndexOf('.')]+"."+PlanLogin.Base64Url(new byte[256]),"synthetic-client",login.Nonce,jwks,DateTimeOffset.UtcNow));
        var state=new MemoryStore();int exchanges=0,modelCalls=0,requests=0;
        var blocks=new{language="en",blocks=new[]{new{translation="Библиотека открывается."},new{translation="Она закрывается в шесть."}}};
        // Explicit UTF-8 output and split inside translation property for prefix gate.
        var opts=new JsonSerializerOptions{Encoder=System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping};
        string complete=JsonSerializer.Serialize(blocks,opts);
        string prefix=complete[..(complete.IndexOf("открывается",StringComparison.Ordinal)+6)];
        string Event(object e)=>"data: "+JsonSerializer.Serialize(e)+"\n\n";
        string success=Event(new{type="response.output_text.delta",item_id="synthetic",output_index=0,content_index=0,delta=prefix})+
            Event(new{type="response.output_text.delta",item_id="synthetic",output_index=0,content_index=0,delta=complete[prefix.Length..]})+
            Event(new{type="response.completed",response=new{status="completed",output=new[]{new{type="message",role="assistant",content=new[]{new{type="output_text",text=complete}}}}}})+"data: [DONE]\n\n";
        string payload=success;
        bool force401=false,force503=false,fragmented=false;
        using var connection=new PlanConnection(state,new Fake(async request=>{
            string url=request.RequestUri!.AbsoluteUri;
            if(url==PlanLogin.Auth+"/.well-known/jwks.json")return Response(jwks);
            if(url==PlanLogin.Auth+"/api/accounts/oauth/token")
            {
                if(request.Headers.Authorization!=null)throw new Exception("Unexpected bearer to auth host");
                string form=await request.Content!.ReadAsStringAsync();
                exchanges++;
                if(exchanges==1&&(!form.Contains("grant_type=authorization_code")||!form.Contains("code_verifier="+login.Verifier)))throw new Exception("Authorization code exchange shape");
                if(exchanges>1&&!form.Contains("grant_type=refresh_token"))throw new Exception("Refresh exchange shape");
                return Response(JsonSerializer.SerializeToUtf8Bytes(new{access_token="synthetic-access-"+exchanges,refresh_token="synthetic-refresh-"+exchanges,token_type="Bearer",expires_in=3600,scope="resource.invoke chatgpt.tokens.use.direct",id_token=jwt}));
            }
            if(url==PlanLogin.Resource+"/models")
            {
                modelCalls++;
                if(request.Headers.Authorization?.Scheme!="Bearer")throw new Exception("Missing model catalog bearer");
                return Response(Encoding.UTF8.GetBytes("""{"models":[{"slug":"gpt-standard","visibility":"list","input_modalities":["text"]},{"slug":"gpt-6-luna","visibility":"list","input_modalities":["text"],"supported_reasoning_levels":[{"effort":"low"}]}]}"""));
            }
            if(url==PlanLogin.Resource+"/responses")
            {
                requests++;
                if(request.Headers.Authorization?.Parameter!="synthetic-access-"+exchanges)throw new Exception("Unexpected response bearer");
                if(force401){force401=false;return new(HttpStatusCode.Unauthorized);}
                if(force503)return new(HttpStatusCode.ServiceUnavailable);
                using var body=JsonDocument.Parse(await request.Content!.ReadAsByteArrayAsync());
                var e=body.RootElement;
                if(e.GetProperty("model").GetString()!="gpt-6-luna"||e.GetProperty("store").GetBoolean()||!e.GetProperty("stream").GetBoolean()||
                   e.GetProperty("reasoning").GetProperty("effort").GetString()!="low"||
                   e.GetProperty("input")[0].GetProperty("content")[0].GetProperty("text").GetString()!=input)
                    throw new Exception("Fast translation request did not preserve source/stream/no-store");
                var encoded=Encoding.UTF8.GetBytes(payload);
                return fragmented?new HttpResponseMessage(HttpStatusCode.OK){Content=new StreamContent(new ByteStream(encoded))}:Response(encoded);
            }
            if(url==PlanLogin.Auth+"/api/accounts/oauth/revoke")return new(HttpStatusCode.OK);
            throw new Exception("Unapproved route used");
        }));
        await connection.Authorize(state.Read(),login,callback,CancellationToken.None);
        if(!connection.Connected||exchanges!=1)throw new Exception("Synthetic authorized session failed");
        string? preview=null;
        var actual=await connection.TranslateTextAsync(input,from,to,text=>preview??=text,CancellationToken.None);
        if(actual.Translation!=output||actual.Model!="gpt-6-luna"||!actual.Low||preview==null||!preview.StartsWith("Библиотека",StringComparison.Ordinal))
            throw new Exception("Streaming preview/final shape gate");
        // A UTF-8 code point, CRLF and the final event may all cross reads.
        fragmented=true;
        payload=success.Replace("\n","\r\n").TrimEnd('\r','\n').Replace("\\u0411","Б");
        actual=await connection.TranslateTextAsync(input,from,to,null,CancellationToken.None);
        if(actual.Translation!=output)throw new Exception("Byte-at-a-time SSE output changed.");
        fragmented=false;payload=success;
        force401=true;actual=await connection.TranslateTextAsync(input,from,to,_=>{},CancellationToken.None);
        if(actual.Translation!=output||exchanges!=2||modelCalls!=2)throw new Exception("Single 401 refresh gate");
        foreach(string bad in new[]{Event(new{type="response.output_text.delta",delta=prefix}),Event(new{type="response.refusal.done"}),success+Event(new{type="response.completed"}),success.Replace("response.completed","response.incomplete")})
        {
            payload=bad;
            try{await connection.TranslateTextAsync(input,from,to,_=>{},CancellationToken.None);throw new Exception("Partial/invalid/refused stream accepted");}
            catch(PlanException){}
        }
        payload=success;
        using(var cancel=new CancellationTokenSource())
        {
            try{await connection.TranslateTextAsync(input,from,to,_=>cancel.Cancel(),cancel.Token);throw new Exception("Stream cancellation accepted");}
            catch(OperationCanceledException){}
        }
        force503=true;
        var selected=await PlanRouting.TextAsync(TranslationAccess.Automatic,true,
            async t=>(await connection.TranslateTextAsync(input,from,to,null,t)).Translation,_=>Task.FromResult("verified offline reference"),null,CancellationToken.None);
        if(selected.online||selected.result!="verified offline reference")throw new Exception("Auto network fallback failed");
        try{await PlanRouting.TextAsync(TranslationAccess.Online,true,async t=>(await connection.TranslateTextAsync(input,from,to,null,t)).Translation,_=>Task.FromResult("wrong"),null,CancellationToken.None);throw new Exception("Online silently fell back");}catch(PlanException){}
        int count=requests;
        selected=await PlanRouting.TextAsync(TranslationAccess.Automatic,false,_=>throw new Exception("Unapproved network"),_=>Task.FromResult("offline"),null,CancellationToken.None);
        if(selected.online||requests!=count)throw new Exception("No-consent network gate");
        try{await PlanRouting.TextAsync(TranslationAccess.Automatic,true,_=>throw new PlanException(PlanProblem.Refused),_=>throw new Exception("Refusal fallback"),null,CancellationToken.None);throw new Exception("Refusal accepted");}catch(PlanException e) when(e.Problem==PlanProblem.Refused){}
        if(!await connection.SignOutAsync(CancellationToken.None)||connection.Connected)throw new Exception("Local revoke sign-out gate");
        var dir=Path.Combine(Path.GetTempPath(),"Kat-plan-test-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(dir);
        try
        {
            var path=Path.Combine(dir,"synthetic.dpapi");
            var protectedStore=new ProtectedPlanStore(path);var record=new PlanRecord{Client="synthetic-client",Subject="synthetic",Grant=new PlanGrant{Access="synthetic-access",Refresh="synthetic-refresh"}};
            protectedStore.Write(record);
            if(Encoding.UTF8.GetString(File.ReadAllBytes(path)).Contains("synthetic-access")||protectedStore.Read().Grant?.Access!="synthetic-access")throw new Exception("DPAPI store invalid");
            byte[] corrupt=[1,2,3];File.WriteAllBytes(path,corrupt);
            Reject(()=>protectedStore.Read());
            if(!File.ReadAllBytes(path).SequenceEqual(corrupt))throw new Exception("Corrupt protected record was replaced");
        }finally{Directory.Delete(dir,true);}
        Console.WriteLine("PASS: synthetic OAuth PKCE/state/RS256 nonce/audience/signature, same-user DPAPI, model catalog fast, strict SSE draft/final/EOF/refusal/cancel, single 401 refresh, consent/fallback and sign-out. Real IPv4 loopback callback tested with synthetic state; no browser, real account, or external network used.");
    }
    private static HttpResponseMessage Response(byte[] bytes)=>new(HttpStatusCode.OK){Content=new ByteArrayContent(bytes)};
    private sealed class ByteStream(byte[] data):MemoryStream(data)
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer,CancellationToken token=default)=>
            base.ReadAsync(buffer[..Math.Min(1,buffer.Length)],token);
    }
    private sealed class MemoryStore:IPlanStore
    {
        private PlanRecord record=new();public PlanRecord Read()=>record;public void Write(PlanRecord value)=>record=value;
    }
    private sealed class Fake(Func<HttpRequestMessage,Task<HttpResponseMessage>> send):HttpMessageHandler
    {protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage req,CancellationToken token)=>send(req);}
}
