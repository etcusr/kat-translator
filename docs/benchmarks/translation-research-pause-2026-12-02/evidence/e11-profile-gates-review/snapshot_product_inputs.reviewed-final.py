#!/usr/bin/env python3
"""Future owner-run source/metadata snapshot for ordinary E11 product builds.

No builds, imports of ML runtimes, model reads, signing operations or publication.
Run only after the root agent selects the final committed source revision.
"""
import argparse, datetime, hashlib, json, pathlib, runpy, subprocess
P=pathlib.Path
ROOT=P("<REPO>")
OWNER_INPUTS=[
 "apps/macos/KatTranslatorMac.xcodeproj/project.pbxproj",
 "apps/macos/KatTranslatorMac.xcodeproj/xcshareddata/xcschemes/KatTranslatorMac.xcscheme",
 ".build/macos-store-project/KatTranslatorMac.xcodeproj/project.pbxproj",
 ".build/macos-store-project/KatTranslatorMac.xcodeproj/xcshareddata/xcschemes/KatTranslatorMac.xcscheme",
 ".build/macos15-project/KatTranslatorMac.xcodeproj/project.pbxproj",
 ".build/macos15-project/KatTranslatorMac.xcodeproj/xcshareddata/xcschemes/KatTranslatorMac.xcscheme",
 ".build/macos-signing.xcconfig",
 "apps/macos/KatMac.entitlements","apps/macos/KatMacStore.entitlements","apps/macos/KatMacHelper.entitlements",
 ".build/macos15-config/Info.plist",".build/macos-appstore/1.1.0-79/Info.plist"]
RUNTIME_METADATA=[
 "Dependencies/index-mlx.lock.json",
 "Dependencies/build/index-mlx/runtime-files.json",
 "Dependencies/build/index-mlx-macos15/runtime-files.json",
 "Dependencies/build/macos-store-python/3.11.17-no-tls-v1/provenance.json",
 "Dependencies/build/mac-glossary/files.json"]
def require(value,message):
 if not value:raise RuntimeError(message)
def git(*args):
 return subprocess.check_output(["git",*args],cwd=ROOT)
def pin(relative):
 p=ROOT/relative;b=p.read_bytes()
 return {"path":relative,"bytes":len(b),"sha256":hashlib.sha256(b).hexdigest()}
def identity_path(name,ignored):
 p=P(name);parts=p.parts
 if any(x in ignored for x in parts) or p.suffix in {".pyc",".pyo"} or p.name.startswith("test_"):return False
 recursive=any(name.startswith(x+"/") for x in ["shared/apple","shared/native","assets","apps/macos"])
 packages=(len(parts)>=5 and parts[:2]==("shared","packages") and parts[3]=="Sources") or (
           len(parts)==4 and parts[:2]==("shared","packages") and parts[3].startswith("Package."))
 locks=len(parts)==2 and parts[0]=="Dependencies" and parts[1].endswith(".lock.json")
 scripts=len(parts)==2 and parts[0]=="scripts" and p.suffix in {".py",".sh"}
 return recursive or packages or locks or scripts
def main():
 ap=argparse.ArgumentParser(description=__doc__)
 ap.add_argument("--expected-head",required=True)
 ap.add_argument("--output",required=True,type=P)
 ap.add_argument("--compare",type=P,help="Prior successful input snapshot; no overwrites")
 a=ap.parse_args()
 require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
 expected=git("rev-parse",a.expected_head+"^{commit}").decode().strip()
 require(git("rev-parse","HEAD").decode().strip()==expected,"HEAD differs from selected committed source")
 require(git("rev-parse","--show-object-format").decode().strip()=="sha1","This source-object guard expects this repository's SHA1 object format")
 tree={}
 for row in git("ls-tree","-r","-z",expected).split(b"\0"):
  if not row:continue
  info,path=row.split(b"\t",1);mode,kind,oid=info.decode().split()
  if kind=="blob":tree[path.decode()]=oid
 # Verify this source module before evaluating its stdlib-only definitions.
 identity_source=ROOT/"scripts/build-identity.py";identity_bytes=identity_source.read_bytes()
 identity_blob=hashlib.sha1(b"blob "+str(len(identity_bytes)).encode()+b"\0"+identity_bytes).hexdigest()
 require(identity_blob==tree.get("scripts/build-identity.py"),"Build-identity helper differs from selected commit")
 namespace=runpy.run_path(str(identity_source))
 actual_paths=namespace["source_files"](ROOT,"macosx")
 expected_paths={name for name in tree if identity_path(name,namespace["IGNORED"])}
 current_paths={p.relative_to(ROOT).as_posix() for p in actual_paths}
 require(current_paths==expected_paths,"Shipping source path set differs; missing="+str(sorted(expected_paths-current_paths))+
         "; added="+str(sorted(current_paths-expected_paths)))
 sources={}
 for path in actual_paths:
  rel=path.relative_to(ROOT).as_posix()
  require(rel in tree,"Untracked shipping identity input: "+rel)
  b=path.read_bytes()
  blob=hashlib.sha1(b"blob "+str(len(b)).encode()+b"\0"+b).hexdigest()
  require(blob==tree[rel],"Shipping source differs from selected commit: "+rel)
  sources[rel]={"bytes":len(b),"sha256":hashlib.sha256(b).hexdigest(),"git_blob":blob}
 value={"schema":"kat.e11.product-profile-inputs.v1",
  "captured":datetime.datetime.now().astimezone().isoformat(),"selected_commit":expected,
  "host_id":"m1-max","sources":sources,
  "owner_inputs":{p:pin(p) for p in OWNER_INPUTS},
  "runtime_metadata":{p:pin(p) for p in RUNTIME_METADATA},
  "scope":"Actual selected shipping source plus existing profile/project/Info/entitlement metadata; no runtime-tree/model hashes or execution. Config contents are never printed.",
  "helper_sha256":hashlib.sha256(P(__file__).read_bytes()).hexdigest()}
 if a.compare:
  old=json.loads(a.compare.read_text())
  for key in ["schema","selected_commit","sources","owner_inputs","runtime_metadata","helper_sha256"]:
   require(value[key]==old[key],"Input changed during the product build: "+key)
  value["comparison"]="unchanged"
 require(not a.output.exists(),"Refusing to overwrite an input snapshot")
 a.output.parent.mkdir(parents=True,exist_ok=True)
 with a.output.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,sort_keys=True);f.write("\n")
 print(json.dumps({"output":str(a.output),"selected_commit":expected,"shipping_files":len(sources),"compared":a.compare is not None}))
if __name__=="__main__":main()
