#!/usr/bin/env python3
"""Future isolated NativeLong native wrapper. Importing does not load a library/model."""
import base64, ctypes as c, hashlib, threading, time
from pathlib import Path
import nativelong_profile as p

def _observed_partial_cancel_evidence(reason, watchdog, observed_seconds, request_seconds):
    """Only a fresh partial observed before the cancel request proves this phase."""
    return (reason == "observed_partial" and watchdog is False
        and observed_seconds is not None and request_seconds is not None
        and 0 <= observed_seconds <= request_seconds)

class Engine:
    def __init__(self,library,model):
        self.handle=None;self.unresponsive=False;self.lib=L=c.CDLL(str(Path(library).resolve()))
        ptr,txt,integer=c.c_void_p,c.c_char_p,c.c_int
        for name,(args,result) in {
            "load_config":([txt,integer,integer,integer],ptr),"free":([ptr],None),
            "flag_create":([],ptr),"flag_cancel":([ptr],None),"flag_free":([ptr],None),
            "count":([ptr,txt,txt,txt],integer),"tokens":([ptr,txt,txt,txt,c.POINTER(integer),c.c_size_t],integer),
            "run":([ptr,txt,txt,txt,ptr,txt,c.c_size_t,c.POINTER(c.c_double)],integer),
            "partial":([ptr,txt,c.c_size_t],integer),
            "nativelong_probe":([ptr,c.POINTER(integer),c.c_size_t],integer),
            "nativelong_diagnostics":([ptr,c.POINTER(integer),c.c_size_t],integer),
            "nativelong_stop_profile":([ptr,integer],integer),
            "nativelong_eog_tokens":([ptr,c.POINTER(integer),c.c_size_t],integer),
            "nativelong_token_text":([ptr,integer,txt,c.c_size_t],integer),
            "nativelong_chat_template":([ptr,txt,c.c_size_t],integer)}.items():
            f=getattr(L,"ot_mt_"+name);f.argtypes=args;f.restype=result
        self.handle=L.ot_mt_load_config(str(Path(model).resolve()).encode(),4,99,1)
        p.require(self.handle,"NativeLong model/context allocation failed")
        try:
            self.probe=self.ints("nativelong_probe",9)
            p.require(self.probe==[8192,4096,4096,0,248320,262144,4,99,1],"Actual native limits/profile differ: "+str(self.probe))
            for token,text in p.TOKEN_IDS.items():
                p.require(self.token_text(token)==text,"Actual native token differs: "+str(token))
            self.native_eog=self.ints("nativelong_eog_tokens")
            p.require(all(x in self.native_eog for x in p.EOS_IDS),"Native vocabulary lacks official EOG IDs")
            self.stop_profile(1)
        except BaseException:
            self.close();raise
    def ints(self,name,count=None):
        fn=getattr(self.lib,"ot_mt_"+name);n=fn(self.handle,None,0)
        p.require(n>=0 and (count is None or n==count),"Native query failed: "+name)
        out=(c.c_int*n)();p.require(fn(self.handle,out,n)==n,"Native query changed: "+name);return list(out)
    def token_text(self,token):
        fn=self.lib.ot_mt_nativelong_token_text;n=fn(self.handle,token,None,0);p.require(n>=0,"Bad token")
        out=c.create_string_buffer(n+1);p.require(fn(self.handle,token,out,n+1)==n,"Token query changed");return out.value.decode("utf-8","strict")
    def chat_template(self):
        fn=self.lib.ot_mt_nativelong_chat_template;n=fn(self.handle,None,0)
        if n<0:return None
        out=c.create_string_buffer(n+1);p.require(fn(self.handle,out,n+1)==n,"Chat template changed");return out.value.decode("utf-8","strict")
    def stop_profile(self,value):p.require(self.lib.ot_mt_nativelong_stop_profile(self.handle,value)==0,"Stop profile rejected or busy")
    def count(self,parts):
        n=self.lib.ot_mt_count(self.handle,*[x.encode() for x in parts]);p.require(n>=0,"Native token count failed");return n
    def tokens(self,parts):
        n=self.count(parts);out=(c.c_int*n)()
        p.require(self.lib.ot_mt_tokens(self.handle,*[x.encode() for x in parts],out,n)==n,"Native token count changed")
        return list(out)
    def run(self,parts,timeout=600,pre_cancel=False,cancel_after_partial=False,capacity=1024*1024,metrics=None):
        p.require(not self.unresponsive and timeout>0 and capacity>0,"Invalid/unresponsive native run")
        partial_before_start=None
        if cancel_after_partial:
            initial=c.create_string_buffer(1024*1024)
            partial_before_start=self.lib.ot_mt_partial(self.handle,initial,len(initial))
            p.require(partial_before_start==0,"Observed-partial cancellation requires an empty initial partial")
        flag=self.lib.ot_mt_flag_create();p.require(flag,"Flag allocation failed")
        out=c.create_string_buffer(capacity);first=c.c_double(-1);answer={};start=time.perf_counter()
        cancelled_at=None
        if pre_cancel:
            cancelled_at=time.perf_counter()-start
            self.lib.ot_mt_flag_cancel(flag)
        def work():
            try:answer["code"]=self.lib.ot_mt_run(self.handle,*[x.encode() for x in parts],flag,out,capacity,c.byref(first))
            except BaseException as ex:answer["error"]=repr(ex)
        thread=threading.Thread(target=work,daemon=True);last="";events=[];samples=[];cancelled=pre_cancel
        cancel_reason="pre_cancel" if pre_cancel else None;watchdog_fired=False
        first_observed_partial=None;next_sample=0.0;peak={}
        thread.start()
        try:
            while thread.is_alive():
                elapsed=time.perf_counter()-start
                buf=c.create_string_buffer(1024*1024);n=self.lib.ot_mt_partial(self.handle,buf,len(buf))
                p.require(0<=n<len(buf),"Partial output query failed/overflow")
                # A UTF-8 token piece can end within a codepoint. Preserve valid prefix, record raw byte count.
                text=buf.value.decode("utf-8","ignore")
                if text and first_observed_partial is None:first_observed_partial=time.perf_counter()-start
                if text!=last:
                    events.append({"seconds":elapsed,"bytes":n,"chars":len(text),"sha256":hashlib.sha256(buf.value).hexdigest()});last=text
                if metrics is not None and elapsed>=next_sample:
                    sample=metrics.snapshot();samples.append({"seconds":elapsed,**sample})
                    for key,value in sample.items():peak[key]=max(peak.get(key,0),value)
                    next_sample=elapsed+.05
                if not cancelled:
                    # A deadline cancellation is never phase evidence, even if a partial
                    # becomes visible in the same poll or while cancellation drains.
                    if time.perf_counter()-start>=timeout:
                        cancel_reason="watchdog";watchdog_fired=True
                    elif cancel_after_partial and bool(text):
                        cancel_reason="observed_partial"
                    if cancel_reason is not None:
                        cancelled_at=time.perf_counter()-start
                        self.lib.ot_mt_flag_cancel(flag);cancelled=True
                if cancelled_at is not None and elapsed>cancelled_at+30:
                    self.unresponsive=True
                    raise RuntimeError("Native cancellation did not return within30s; skip free, terminate this isolated process")
                thread.join(.005)
            if "error" in answer:raise RuntimeError(answer["error"])
            final_partial=c.create_string_buffer(1024*1024)
            n=self.lib.ot_mt_partial(self.handle,final_partial,len(final_partial));p.require(0<=n<len(final_partial),"Partial overflow")
            raw=out.value.decode("utf-8","strict") if answer["code"]==0 else ""
            partial=final_partial.value.decode("utf-8","ignore")
            diagnostic=self.ints("nativelong_diagnostics",8)
            return {"code":answer["code"],"output":raw,"partial_output":partial,
                "partial_utf8_bytes":n,"partial_raw_base64":base64.b64encode(final_partial.value).decode(),
                "first_token_seconds_native":first.value if first.value>=0 else None,
                "first_useful_seconds":next((x["seconds"] for x in events if x["chars"]),None),
                "seconds":time.perf_counter()-start,"diagnostics":diagnostic,"cancel_requested":cancelled,
                "cancel_seconds":cancelled_at,"cancel_request_seconds":cancelled_at,
                "cancel_reason":cancel_reason,"watchdog_fired":watchdog_fired,
                "first_observed_partial_seconds":first_observed_partial,"partial_bytes_before_start":partial_before_start,
                "cancel_after_observed_partial":_observed_partial_cancel_evidence(
                    cancel_reason,watchdog_fired,first_observed_partial,cancelled_at),
                "partial_events":events,"sampled_process_peaks":peak,"metric_samples":samples,
                "timing_origin":"Native TTFT starts after reset/setup; first-useful polling includes wrapper/tokenization"}
        finally:
            if not thread.is_alive():self.lib.ot_mt_flag_free(flag)
            else:
                self.unresponsive=True
                self.lib.ot_mt_flag_cancel(flag)
    def close(self):
        # Caller must not free a handle while native work is still in flight.
        if self.handle and not self.unresponsive:self.lib.ot_mt_free(self.handle);self.handle=None
