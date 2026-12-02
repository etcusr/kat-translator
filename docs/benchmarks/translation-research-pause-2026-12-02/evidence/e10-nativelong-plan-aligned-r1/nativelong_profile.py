#!/usr/bin/env python3
"""Pinned NativeLong RU/EN full-document prompt and bounded GGUF metadata probe.
No model loading, dependency installation, network access, or weight download.
"""
import argparse, hashlib, json, struct
from pathlib import Path

BASE_REPO="IndexTeam/Index-Nailong-9B"
BASE_REV="b1eb976718173316d254756d73d5eb1a7d87ab61"
GGUF_REPO="IndexTeam/Index-Nailong-9B-GGUF"
GGUF_REV="6a495efa273b70f41ac94ce649b1bdb2465dc520"
GGUF_FILE="Index-Nailong-9B.Q4_K_M.gguf"
GGUF_BYTES=5629108800
GGUF_SHA="8ae7b1b66f52a854a3bfb65fff30ffc6bbda6db071b3c4d98972c2a3e61525f7"
TOKENIZER_SHA="06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"
TOKENIZER_BYTES=19989325
CLIENT_REV="5bc437dffea3a7605604e70e6a459c44e6fea19f"
META_SHA={
 "config.json":"e673432d4090538b482fbce2701a61ddb15154d94253cfa1a7549978f58359b6",
 "tokenizer_config.json":"353c083805d863719e54973335a38e252a92e1ac64d32b83bb0b333cc1644ef2",
 "chat_template.jinja":"a4aee8afcf2e0711942cf848899be66016f8d14a889ff9ede07bca099c28f715"}
DIRECTION_SHA={
 "ru-en":"1f9c89bc87ae0d3fb7dbf8fbf8ac47a16ab66a5597128966ea46c80513413f60",
 "en-ru":"017a8d8238d8d768fa6a9c6fadb70829d43904fc4de490f78aeebb7844e4fda1"}
MARKERS={"ru-en":"（在这里放入需要翻译的完整俄文原文）","en-ru":"（在这里放入需要翻译的完整英文原文）"}
TOKEN_IDS={248044:"<|endoftext|>",248045:"<|im_start|>",248046:"<|im_end|>",
           248068:"<think>",248069:"</think>"}
EOS_IDS=[248044,248046]
BUDGET={"context":8192,"prompt_cap":4096,"output_cap":4096,"mtp_depth":0,
        "sampler":"greedy","temperature":0,"top_p":1,"top_k":-1,"min_p":0,
        "presence_penalty":0,"repetition_penalty":1,"enable_thinking":False}
CHAT_PREFIX="<|im_start|>user\n"
CHAT_SUFFIX="<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
def require(ok,message):
    if not ok: raise ValueError(message)
def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        while b:=f.read(1024*1024):h.update(b)
    return h.hexdigest()
def artifact(path):
    p=Path(path).resolve();return {"path":str(p),"bytes":p.stat().st_size,"sha256":sha(p)}
def verify(row):
    p=Path(row["path"])
    require(p.is_file() and p.stat().st_size==row["bytes"] and sha(p)==row["sha256"],"Changed input "+str(p))
def normalize_source(text):
    require(isinstance(text,str) and "\0" not in text,"UTF-8 source string without NUL required")
    text=text.replace("\r\n","\n").strip()
    require(bool(text),"Empty source")
    return text
def direction_template(folder,direction):
    require(direction in MARKERS,"NativeLong preparation supports only RU↔EN")
    p=Path(folder)/("nailong_"+direction+".txt")
    require(sha(p)==DIRECTION_SHA[direction],"Official direction template changed")
    text=p.read_text();require(text.count(MARKERS[direction])==1,"Exactly one official source marker required")
    return text
def prompt_parts(folder,direction,text):
    source=normalize_source(text)
    left,right=direction_template(folder,direction).split(MARKERS[direction])
    # Official doc client normalizes source; pinned Jinja trims the whole user content.
    return CHAT_PREFIX+left.lstrip(),source,right.rstrip()+CHAT_SUFFIX
def full_user_message(folder,direction,text):
    return direction_template(folder,direction).replace(MARKERS[direction],normalize_source(text)).strip()
def verify_inputs(metadata,templates,tokenizer):
    records=[]
    for name,digest in META_SHA.items():
        p=Path(metadata)/name;require(sha(p)==digest,"Official small metadata changed "+name);records.append(artifact(p))
    for direction in MARKERS:
        direction_template(templates,direction);records.append(artifact(Path(templates)/("nailong_"+direction+".txt")))
    p=Path(tokenizer);require(p.stat().st_size==TOKENIZER_BYTES and sha(p)==TOKENIZER_SHA,"Exact NativeLong tokenizer required")
    records.append(artifact(p))
    config=json.loads((Path(metadata)/"config.json").read_text())
    require(config["mtp_num_hidden_layers"]==0 and config["max_position_embeddings"]==262144 and config["vocab_size"]==248320,"Unexpected official model configuration")
    return records
def verify_weight(path,full=True):
    p=Path(path).resolve();require(p.is_file() and p.stat().st_size==GGUF_BYTES,"Pinned Q4_K_M size mismatch")
    r={"path":str(p),"bytes":GGUF_BYTES,"expected_sha256":GGUF_SHA,"full_sha_verified":False}
    if full:
        r["sha256"]=sha(p);require(r["sha256"]==GGUF_SHA,"Pinned Q4_K_M SHA mismatch");r["full_sha_verified"]=True
    return r
class GGUFReader:
    """Read metadata only. Bounds guard counts/strings before any allocation."""
    FORMATS={0:"B",1:"b",2:"H",3:"h",4:"I",5:"i",6:"f",7:"?",10:"Q",11:"q",12:"d"}
    def __init__(self,f):self.f=f
    def raw(self,n):
        b=self.f.read(n);require(len(b)==n,"Truncated GGUF metadata");return b
    def num(self,fmt):return struct.unpack("<"+fmt,self.raw(struct.calcsize("<"+fmt)))[0]
    def string(self):
        n=self.num("Q");require(n<=32*1024*1024,"Oversized metadata string");return self.raw(n).decode("utf-8","strict")
    def value(self,typ,key="",depth=0):
        require(depth<=2,"Nested GGUF arrays too deep")
        if typ in self.FORMATS:return self.num(self.FORMATS[typ])
        if typ==8:return self.string()
        require(typ==9,"Unknown GGUF metadata type")
        sub=self.num("I");n=self.num("Q");require(n<=2000000,"Oversized metadata array")
        if key=="tokenizer.ggml.tokens":
            require(sub==8,"Token array must contain strings")
            found={};digest=hashlib.sha256()
            for i in range(n):
                text=self.string();b=text.encode();digest.update(struct.pack("<Q",len(b))+b)
                if i in TOKEN_IDS:found[str(i)]=text
            return {"type":sub,"count":n,"required_tokens":found,"ordered_token_strings_sha256":digest.hexdigest()}
        if n>100:
            kept={}
            for i in range(n):
                v=self.value(sub,depth=depth+1)
                if i in TOKEN_IDS:kept[str(i)]=v
            return {"type":sub,"count":n,"required_indices":kept}
        return [self.value(sub,depth=depth+1) for _ in range(n)]
def gguf_metadata(path):
    with Path(path).open("rb") as f:
        r=GGUFReader(f);require(r.raw(4)==b"GGUF","GGUF magic missing")
        version=r.num("I");require(version==3,"Only pinned GGUFv3 supported")
        tensors=r.num("Q");count=r.num("Q");require(count<=100000,"Too many GGUF metadata entries")
        values={}
        for _ in range(count):
            key=r.string();require(key not in values,"Duplicate metadata key");values[key]=r.value(r.num("I"),key)
        boundary=f.tell()
    tokens=values.get("tokenizer.ggml.tokens",{})
    require(tokens.get("count")==248320,"GGUF vocabulary size differs from pinned HF config")
    require(tokens.get("required_tokens")=={str(k):v for k,v in TOKEN_IDS.items()},"Actual GGUF control token IDs differ")
    require(values.get("general.architecture")=="qwen35","Unexpected actual GGUF architecture")
    templates={k:{"sha256":hashlib.sha256(v.encode()).hexdigest(),"text":v} for k,v in values.items()
               if "chat_template" in k and isinstance(v,str)}
    return {"schema":1,"gguf_version":version,"tensor_count":tensors,"metadata_bytes_read":boundary,
            "metadata":values,"chat_templates":templates,
            "declared_stop_ids":EOS_IDS,
            "warning":"GGUF metadata alone does not establish native EOG behavior or runtime compatibility"}
def main():
    p=argparse.ArgumentParser(description=__doc__);sub=p.add_subparsers(dest="command",required=True)
    s=sub.add_parser("probe");s.add_argument("--model",type=Path,required=True);s.add_argument("--output",type=Path,required=True)
    a=p.parse_args();require(not a.output.exists(),"Fresh receipt required")
    answer={"weight":verify_weight(a.model),"gguf":gguf_metadata(a.model)}
    a.output.parent.mkdir(parents=True,exist_ok=True)
    with a.output.open("x") as f:json.dump(answer,f,ensure_ascii=False,indent=2);f.write("\n")
if __name__=="__main__":main()
