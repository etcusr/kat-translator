#!/usr/bin/env python3
"""Source-only E11 update-fixture checks; never imports a runtime or runs a helper."""
import ast, datetime, hashlib, json, pathlib, re, subprocess
P=pathlib.Path
root=P("<REPO>")
out=root/".build/translation-continuation-2026-12-01/e11-update-prep-r1"
receipt=out/"source-checks-r2.json"
preview=out/"source-preview-r2"
assert not receipt.exists() and not preview.exists()
preview.mkdir()
def digest(data): return hashlib.sha256(data).hexdigest()
def pin(path):
    data=path.read_bytes()
    return dict(path=str(path.relative_to(root)),bytes=len(data),sha256=digest(data))
py=root/"scripts/research/mac-index-runtime/e11_update_fixture.py"
swift=root/"scripts/research/mac-index-runtime/e11_update_preservation.swift"
tree=ast.parse(py.read_text(),filename=str(py))
hook_node=next(n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name=="startup_hook")
hook=ast.literal_eval(next(n for n in hook_node.body if isinstance(n,ast.Return)).value)
freeze_path=root/".build/translation-continuation-2026-12-01/e11-bn-freeze-r3/freeze.json"
f=json.loads(freeze_path.read_text())
source=P(f["source_tree"])
registered=(source/"apps/macos/tests/runtime/MacMLXIntegrationTests.swift").read_text()
combined=registered+"\n// BEGIN OWNED E11 UPDATE FIXTURE\n"+swift.read_text()+"\n// END OWNED E11 UPDATE FIXTURE\n"
(preview/"MacMLXIntegrationTests.swift").write_text(combined)
main=(source/"apps/macos/KatMacApp.swift").read_text()
base=P(f["base_source_root"])
base_prep=json.loads(P(f["base_prepared"]["path"]).read_text())
old=str(P(base_prep["host_root"])/"test-data")
target="<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Update-20261201-r1/test-data"
assert main.count(old)==1
main=main.replace(old,target)
marker="        // The embedded Index runtime must stay offline."
assert main.count(marker)==1
main=main.replace(marker,hook+marker)
task=".task { await model.prepare() }"
assert main.count(task)==1
main=main.replace(task,'.task { if ProcessInfo.processInfo.environment["KAT_E11_UPDATE_ACCEPTANCE"] != "1" { await model.prepare() } }')
(preview/"KatMacApp.swift").write_text(main)
commands=[]
for name in ("MacMLXIntegrationTests.swift","KatMacApp.swift"):
    argv=["xcrun","swiftc","-frontend","-parse",str(preview/name)]
    p=subprocess.run(argv,cwd=root,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    commands.append(dict(argv=argv,exit_code=p.returncode,output=p.stdout))
text=swift.read_text()
bad=[]
for m in re.finditer(r"\b(?:XCT\w+|mlxAcceptanceRequire)\s*\(",text):
    at=m.end();depth=1;start=at
    in_string=False;escaped=False
    while at<len(text) and depth:
        c=text[at]
        if in_string:
            if escaped: escaped=False
            elif c=="\\": escaped=True
            elif c=='"': in_string=False
        else:
            if c=='"': in_string=True
            elif c=="(": depth+=1
            elif c==")": depth-=1
        at+=1
    if re.search(r"\bawait\b",text[start:at-1]):
        bad.append(dict(line=text[:m.start()].count("\n")+1,call=m.group()))
old_checks=json.loads((out/"source-checks-r1.json").read_text())
api=[]
for row in old_checks["api_catalog_Bn_comparison"]:
    name=row["path"]
    bn=subprocess.run(["git","show","7539b10:"+name],cwd=root,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True).stdout
    current=(root/name).read_bytes()
    api.append(dict(path=name,bn_sha256=digest(bn),current_sha256=digest(current),equal=bn==current))
core_path=root/".build/translation-continuation-2026-12-01/e11-combined-prep-r1/source-manifest-r4.json"
core=json.loads(core_path.read_text())
core_checks=[]
for row in core["files"]:
    actual=pin(root/row["path"])
    core_checks.append(dict(path=row["path"],unchanged=actual["bytes"]==row["bytes"] and actual["sha256"]==row["sha256"]))
methods=re.findall(r"func (testE11OwnedUpdate\w+)\(",text)
assert sorted(methods)==sorted(["testE11OwnedUpdateSeed","testE11OwnedUpdateVerify","testE11OwnedUpdateRollback","testE11OwnedUpdateRestorePreferences"])
result=dict(schema="kat.e11.update-source-checks.v2",created=datetime.datetime.now().astimezone().isoformat(),
    sources=[pin(py),pin(swift)],python_ast="passed",
    preview_source=pin(freeze_path),preview_files=[pin(preview/"MacMLXIntegrationTests.swift"),pin(preview/"KatMacApp.swift")],
    commands=commands,async_in_autoclosure=bad,exact_update_methods=methods,
    api_catalog_Bn_comparison=api,core_manifest=pin(core_path),r4_file_checks=core_checks,
    targeted_self_review=[
       "Original mlxAcceptanceModel guard retained before every phase",
       "Original disposable preferences captured before AppModel init",
       "Cleanup restores all declared keys, including unfinishedAutomaticModelLoad removed by actual AppModel.load",
       "Existing target and base E05/E06/E11 environment keys cleared before setting the exact new phase",
       "Seed/verify/rollback/cleanup are separate exact methods with one successful test and zero skipped required",
       "Shared owned data root and existing bundle/signing bytes; fresh immutable build/results per phase",
       "No broad package restore, retirement cleanup, actual production install, live microphone or audible claim"],
    scope="Source/parser checks only. No helpers imported/executed; no prepare/stage/build/seal/activation, runtime copies, fixture reads or model inference. Swift parse is not typecheck/build.",
    passed=all(x["exit_code"]==0 for x in commands) and not bad and all(x["equal"] for x in api) and all(x["unchanged"] for x in core_checks))
with receipt.open("x") as stream:json.dump(result,stream,ensure_ascii=False,indent=2);stream.write("\n")
print(json.dumps(dict(receipt=pin(receipt),passed=result["passed"],sources=result["sources"],core_files_unchanged=len(core_checks),methods=methods),ensure_ascii=False,indent=2))
if not result["passed"]:raise SystemExit(1)
