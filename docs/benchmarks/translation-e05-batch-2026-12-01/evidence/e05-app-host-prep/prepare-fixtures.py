from pathlib import Path
import hashlib,json,subprocess,time
root=Path("<REPO>")
host=Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1")
out=host/"public-fixtures"
assert not out.exists()
assert subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
build=json.loads((root/".build/translation-continuation-2026-12-01/e05-app-build-r1/state.json").read_text())
assert build["status"]=="completed", "Wait for exclusive build window to finish"
out.mkdir()
state={"status":"preparing","started":time.time(),"method":"APFS copy-on-write copies from public research artifacts; no user data or downloads","files":[],"receipts":[]}
def save():(out/"manifest.json").write_text(json.dumps(state,ensure_ascii=False,indent=2)+"\n")
def sha(p):
    h=hashlib.sha256()
    with Path(p).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def clone(source,destination,row):
    source=root/source
    assert source.stat().st_size==row["bytes"] and sha(source)==row["sha256"],source
    destination.parent.mkdir(parents=True,exist_ok=True)
    subprocess.run(["/bin/cp","-c",str(source),str(destination)],check=True)
    assert destination.stat().st_size==row["bytes"] and sha(destination)==row["sha256"],destination
    state["files"].append({"source":str(source),"destination":str(destination),"bytes":row["bytes"],"sha256":row["sha256"]})
    save()
save()
try:
    big=json.loads((root/".build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json").read_text())
    prefix=Path("model-store/research/opus-gpu-pinned")
    for row in big["artifacts"]:
        rel=Path(row["path"]).relative_to(prefix)
        clone(row["path"],out/"opus-big"/rel,row)
    native=json.loads((root/".build/translation-continuation-2026-12-01/e04a-cpu/model-pins.json").read_text())
    by={x["path"]:x for x in native["artifacts"]}
    catalog=json.loads((root/"assets/catalogs/opus-direction-packages.json").read_text())
    for package in catalog:
        if package["direction"] not in ("zle-de","de-zle"):continue
        package_root=out/"TranslationPackages"/package["id"]
        for part in package["parts"]:
            source="model-store/research/opus-pairs/"+part["path"]
            row=by[source]
            assert row["bytes"]==part["byteCount"] and row["sha256"]==part["sha256"]
            clone(source,package_root/part["path"],row)
        receipt={"schema":1,"packageID":package["id"],"research_fixture":True,
                 "scope":"Public fixture with externally rehashed exact catalog parts; not an installation/download acceptance",
                 "parts":[{"path":p["path"],"bytes":p["byteCount"],"sha256":p["sha256"]} for p in package["parts"]]}
        target=package_root/"receipt.json";target.write_text(json.dumps(receipt,indent=2)+"\n")
        state["receipts"].append({"path":str(target),"sha256":sha(target)})
    assert len(state["files"])==28 and len(state["receipts"])==2
    state["status"]="completed"
except BaseException as e:
    state.update(status="failed",error=str(e),error_type=type(e).__name__)
    raise
finally:
    state["finished"]=time.time();save()
print(json.dumps({"status":state["status"],"files":len(state["files"]),"bytes":sum(x["bytes"] for x in state["files"]),"root":str(out)}))
