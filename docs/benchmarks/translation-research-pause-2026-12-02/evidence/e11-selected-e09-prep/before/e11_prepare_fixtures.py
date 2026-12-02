#!/usr/bin/env python3
"""Explicit future E11 fixture operations. Never runs at import or downloads anything.

audio: render four own scripted utterances with already installed system voices,
       writing files only; this is synthetic closed audio, not microphone capture.
stage: verify and APFS-clone existing public research models into a prepared E11 host.
Both modes require the owner's reserved E11 window. Preparation does not execute them.
"""
import argparse, hashlib, json, pathlib, platform, re, shutil, subprocess, tarfile, wave
P=pathlib.Path
REPO=P(__file__).resolve().parents[3]
HERE=P(__file__).resolve().parent
PARENT=P.home()/"Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3"
CORPUS=HERE/"e11_closed_audio_cases.json"
WEIGHTS=REPO/".build/e10-omni-prep/baseline-inputs.json"
WEIGHTS_SHA="0f6d06ce0bffa7081e0005ab741624668a6599d3c8a7503ad725c6d382a64efe"
VOICE=REPO/".build/e10-omni-prep/baseline-voice-manifests.json"
VOICE_SHA="8cea5e9fe58e18e16f68830b8858f358c8e6325dc6832a2d5fd75e8e186e686e"
BIG=PARENT/"e05-20261201-r1/public-fixtures/manifest.json"
BIG_SHA="6c05c434299e77498befc6e134e9bf33e8394d545c7f965a2ca857ae0b183436"
DIRECTIONS=PARENT/"e05-e06-20261201-r1/public-fixtures/manifest.json"
DIRECTIONS_SHA="0721adaf21e2c5a253fa65e3c9e2f2f204632384da5ab8a65f2ddafa40acc3b5"
CATALOG=REPO/"assets/catalogs/opus-direction-packages.json"
CATALOG_SHA="72190e6d32507aee7a1a50465497f63ba72cd581fa2026a18ee19876ee221214"

def require(ok,message):
    if not ok:raise RuntimeError(message)
def read(p):return json.loads(P(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with P(p).open("rb") as f:
        while b:=f.read(8*1024*1024):h.update(b)
    return h.hexdigest()
def rec(p):p=P(p);return dict(path=str(p.resolve()),bytes=p.stat().st_size,sha256=sha(p))
def save(p,value):
    p=P(p);p.parent.mkdir(parents=True,exist_ok=True)
    with p.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,sort_keys=True);f.write("\n")
def rel(s):
    p=P(s);require(not p.is_absolute() and ".." not in p.parts and str(p)!=".","Unsafe relative fixture path");return p
def verify(p,pin):
    p=P(p);require(p.is_file() and p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],"Changed pinned file: "+str(p))
def host_path(path):
    original=P(path);p=original.resolve()
    require(not original.is_symlink() and p.parent==PARENT and p.name.startswith("KatMLXAcceptance-E11-"),"Use an owned prepared E11 host")
    return p
def guard():
    require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
def audio(a):
    guard();out=P(a.output).resolve()
    require(out.is_relative_to(REPO/".build") and not out.exists(),"Fresh .build shared-audio directory required")
    corpus=read(CORPUS);require(corpus["schema"]=="kat.e11.closed-audio-cases.v1" and len(corpus["cases"])==4,"Wrong corpus")
    # Listing installed voices is explicit; never let a missing fixture choose a download/fallback.
    available=subprocess.run(["/usr/bin/say","-v","?"],capture_output=True,text=True,check=True)
    for row in corpus["cases"]:
        require(re.search(r"^"+re.escape(row["voice"])+r"\s+"+re.escape(row["locale"])+r"\s",available.stdout,re.M),
                "Required local voice unavailable: "+row["voice"]+"; no automatic download")
    out.mkdir();(out/"installed-voices.txt").write_text(available.stdout);(out/"corpus.json").write_bytes(CORPUS.read_bytes())
    rows=[];commands=[]
    for row in corpus["cases"]:
        require(re.fullmatch(r"e11-[a-z0-9-]+",row["id"]) is not None,"Invalid fixture ID")
        text=out/(row["id"]+".txt");text.write_text(row["text"]+"\n")
        original=out/(row["id"]+".aiff");wav=out/(row["id"]+".wav")
        say=["/usr/bin/say","-v",row["voice"],"-r",str(row["rate"]),"-f",str(text),"-o",str(original)]
        convert=["/usr/bin/afconvert","-f","WAVE","-d","LEI16@16000","-c","1",str(original),str(wav)]
        subprocess.run(say,check=True);subprocess.run(convert,check=True)
        with wave.open(str(wav),"rb") as f:
            require(f.getnchannels()==1 and f.getsampwidth()==2 and f.getframerate()==16000 and
                    16000<=f.getnframes()<=16000*60,"Unexpected rendered audio shape/duration")
            frames=f.getnframes()
        rows.append(dict(row,wav=rec(wav),text_file=rec(text),origin=corpus["origin"],frames=frames,
                         sample_rate=16000,pcm_bits=16,channels=1))
        commands.append(dict(id=row["id"],say=say,convert=convert))
    save(out/"audio-manifest.json",dict(schema="kat.e11.shared-audio.v1",corpus=rec(out/"corpus.json"),
      corpus_source=rec(CORPUS),voices=rec(out/"installed-voices.txt"),cases=rows,commands=commands,
      os=platform.platform(),live_microphone=False,speaker_playback=False,source_texts_owned=True,
      quality_scope="Functional synthetic file corpus; not a benchmark of human speech, accents or microphone endpointing"))
    print(str(out/"audio-manifest.json"))
def clone(src,dst,pin):
    src=P(src).resolve();dst=P(dst)
    allowed=(src.is_relative_to(REPO/"model-store") or src.is_relative_to(PARENT))
    require(allowed and not dst.exists(),"Only pinned public research input -> fresh destination")
    verify(src,pin);dst.parent.mkdir(parents=True,exist_ok=True)
    subprocess.run(["/bin/cp","-c",str(src),str(dst)],check=True);verify(dst,pin)
def stage(a):
    guard();prepared=read(a.prepared);require(prepared["schema"]=="kat.e11.host-prepared.v1","Wrong prepared receipt")
    host=host_path(prepared["host_root"]);inputs=host/"e11-inputs"
    require(not inputs.exists() and not (host/"model").exists(),"Fresh input/model directories required")
    for p,digest in ((WEIGHTS,WEIGHTS_SHA),(VOICE,VOICE_SHA),(BIG,BIG_SHA),(DIRECTIONS,DIRECTIONS_SHA),(CATALOG,CATALOG_SHA)):
        require(sha(p)==digest,"Fixture metadata pin differs: "+str(p))
    audio_manifest=read(a.audio_manifest);require(audio_manifest["schema"]=="kat.e11.shared-audio.v1","Wrong audio manifest")
    verify(audio_manifest["corpus"]["path"],audio_manifest["corpus"])
    corpus=read(audio_manifest["corpus"]["path"]);require(sha(CORPUS)==audio_manifest["corpus_source"]["sha256"],"Source corpus changed")
    inputs.mkdir();(inputs/"models").mkdir();index=host/"model";index.mkdir()
    files={};index_copies=[];provenance=[]
    def add(source,destination,pin):
        clone(source,destination,pin)
        name=str(destination.relative_to(host));files[name]=dict(bytes=pin["bytes"],sha256=pin["sha256"])
        provenance.append(dict(destination=name,source=str(P(source).resolve())))
    for name,pin in prepared["index_model_files"].items():
        require(len(P(name).parts)==1,"Invalid Index file name")
        src=P(prepared["index_model_source"])/name;dst=index/name;clone(src,dst,pin)
        index_copies.append(dict(relative=name,**pin))
    model_rows={x["id"]:x for x in read(WEIGHTS)["weights"]}
    whisper=model_rows["whisper-large-v3-turbo-f16"]
    asr=inputs/"models/whisper-large-v3-turbo-f16.bin"
    add(whisper["path"],asr,dict(bytes=whisper["expected_bytes"],sha256=whisper["expected_sha256"]))
    lessac=inputs/"models/vits-piper-en_US-lessac-medium"
    voice=next(x for x in read(VOICE) if x["id"]=="vits-piper-en_US-lessac-medium")
    archive=model_rows[voice["id"]]
    verify(archive["path"],dict(bytes=archive["expected_bytes"],sha256=archive["expected_sha256"]))
    with tarfile.open(archive["path"],"r:bz2") as tar:
        for part in voice["files"]:
            name=rel(part["path"]);member=tar.getmember(voice["archiveRoot"]+"/"+str(name))
            require(member.isfile() and member.size==part["byteCount"],"Archive member is not the pinned regular file")
            dst=lessac/name;dst.parent.mkdir(parents=True,exist_ok=True)
            with tar.extractfile(member) as src,dst.open("xb") as target:shutil.copyfileobj(src,target)
            pin=dict(bytes=part["byteCount"],sha256=part["sha256"]);verify(dst,pin)
            files[str(dst.relative_to(host))]=pin
    big=inputs/"models/opus-big";big_manifest=read(BIG)
    require(big_manifest["status"]=="completed","Big source preparation incomplete")
    big_root=BIG.parent/"opus-big"
    big_rows=[x for x in big_manifest["files"] if P(x["destination"]).is_relative_to(big_root)]
    require(len(big_rows)==18,"Expected 18 pinned Big files")
    for row in big_rows:
        add(row["destination"],big/P(row["destination"]).relative_to(big_root),
            dict(bytes=row["bytes"],sha256=row["sha256"]))
    direction_root=inputs/"models/TranslationPackages";old=read(DIRECTIONS)
    require(old["status"]=="completed","Direction source preparation incomplete")
    catalog=read(CATALOG);selected=[x for x in catalog if x["direction"] in ("en-es","cat_oci_spa-en")]
    require(len(selected)==2,"Exact EN/ES pair metadata required")
    old_root=P(old["directions_root"]);old_files={str(P(x["path"])):x for x in old["files"]}
    old_receipts={str(P(x["path"])):x for x in old["receipts"]}
    for package in selected:
        package_dir=direction_root/package["id"]
        for part in package["parts"]:
            src=old_root/package["id"]/rel(part["path"]);known=old_files[str(src)]
            pin=dict(bytes=part["byteCount"],sha256=part["sha256"])
            require(known["bytes"]==pin["bytes"] and known["sha256"]==pin["sha256"],"Catalog/source receipt disagreement")
            add(src,package_dir/part["path"],pin)
        receipt=old_root/package["id"]/"receipt.json"
        add(receipt,package_dir/"receipt.json",old_receipts[str(receipt)])
    fixtures=[]
    for row in audio_manifest["cases"]:
        src=P(row["wav"]["path"]);verify(src,row["wav"])
        dst=inputs/"audio"/(row["id"]+".wav");dst.parent.mkdir(parents=True,exist_ok=True)
        # Shared audio lies under .build rather than the public-model roots; copy only its pinned bytes.
        require(src.is_relative_to(REPO/".build"),"Use the shared owned audio recipe output")
        shutil.copy2(src,dst);verify(dst,row["wav"])
        wav=str(dst.relative_to(host));files[wav]=dict(bytes=row["wav"]["bytes"],sha256=row["wav"]["sha256"])
        fixtures.append({key:row[key] for key in ("id","source","target","text","origin")} | {"wav":wav})
    corpus_copy=inputs/"corpus.json";corpus_copy.write_bytes(P(audio_manifest["corpus"]["path"]).read_bytes())
    files[str(corpus_copy.relative_to(host))]=dict(bytes=corpus_copy.stat().st_size,sha256=sha(corpus_copy))
    paths=dict(asr=str(asr.relative_to(host)),lessac=str(lessac.relative_to(host)),
               big=str(big.relative_to(host)),directions=str(direction_root.relative_to(host)))
    save(inputs/"stage.json",dict(schema="kat.e11.fixture-stage.v1",host_root=str(host),prepared=rec(a.prepared),
       audio_manifest=rec(a.audio_manifest),metadata=[rec(p) for p in (WEIGHTS,VOICE,BIG,DIRECTIONS,CATALOG)],
       index_copies=index_copies,files=files,paths=paths,fixtures=fixtures,
       textSegments=corpus["textSegments"],ocrText=corpus["ocrText"],copy_provenance=provenance,
       scope="Exact public model clones + own synthetic closed audio; no user ModelStore or installation migration claim"))
    print(str(inputs/"stage.json"))
def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest="mode",required=True)
    q=sub.add_parser("audio");q.add_argument("--output",type=P,required=True)
    q=sub.add_parser("stage");q.add_argument("--prepared",type=P,required=True);q.add_argument("--audio-manifest",type=P,required=True)
    a=parser.parse_args();globals()[a.mode](a)
if __name__=="__main__":main()
