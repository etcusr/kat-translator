#!/usr/bin/env python3
"""Source-only creation of an isolated selected E11 revision. Never imports model/runtime code."""
from pathlib import Path
import ast, difflib, hashlib, json
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
OUT=BASE/"e11-selected-e09-prep"
HERE=ROOT/"scripts/research/mac-index-runtime"
OLD_PROFILE=BASE/"e11-profile-gates-prep/packaged_runtime_probe.py"

def require(ok,message):
    if not ok: raise RuntimeError(message)
def digest(data): return hashlib.sha256(data).hexdigest()
def pin(path):
    path=Path(path).resolve();data=path.read_bytes()
    return dict(path=str(path),bytes=len(data),sha256=digest(data))
def read(path):return json.loads(Path(path).read_text())
def save(path,data):
    if isinstance(data,str): data=data.encode()
    with Path(path).open("xb") as f:f.write(data)
def save_json(path,value):
    save(path,json.dumps(value,ensure_ascii=False,indent=2,sort_keys=True)+"\n")
def replace(text,old,new):
    require(text.count(old)==1,"Expected unique source block: "+old[:100])
    return text.replace(old,new,1)

sources=["e11_prepare_app_host.py","e11_fullchain_common.swift","e11_candidate_checks.swift",
         "e11_prepare_fixtures.py","e11_guard_support.swift","e11_closed_audio_cases.json"]
before=OUT/"before";before.mkdir(exist_ok=False)
original={}
for name in sources:
    data=(HERE/name).read_bytes();save(before/name,data);original[name]=pin(HERE/name)
save(before/"packaged_runtime_probe.py",OLD_PROFILE.read_bytes())
original["packaged_runtime_probe.py"]=pin(OLD_PROFILE)
require(original["e11_prepare_app_host.py"]["sha256"]=="227424f3a54763784edc219244bad0677a26e62e2e6c6afdfc502a844bc70658","Unexpected old helper")
app=BASE/"e09-app-gate-prep"
scalar=read(app/"scalar-oracles-bridge-r2.json")
ready=read(app/"ready-oracles-e05.json")
require(pin(app/"scalar-oracles-bridge-r2.json")["sha256"]=="9120c3cc46793f3720489c447e5b5a47e0e9e9abd92ef088ba6c65b69dd1f672","Scalar oracle changed")
require(pin(app/"ready-oracles-e05.json")["sha256"]=="4fe4e6c88ef2d5ea454c24db592b4a954ffdc6d42b60054b08b1f5d8c5e34252","Ready oracle changed")
prepared=read(scalar["prepared"]["path"]);require(pin(scalar["prepared"]["path"])==scalar["prepared"],"Bridge prepared changed")
model_root=Path(prepared["model_binding"]["model_root"])
models={str(Path(x["path"]).relative_to(model_root)):{k:x[k] for k in ("bytes","sha256")}
        for x in prepared["model_binding"]["files"]}
require(len(models)==18,"Expected eighteen model metadata pins")
worker=scalar["candidate_worker"]["sha256"]
require(worker=="db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8","Wrong admitted worker")
policy=dict(revision="E09-scalar-RUEN3-other5-ready5",scalarRUENBeam=3,scalarOtherBeam=5,readyBeam=5,
            maxNewTokens=512,doSample=False,workerSHA256=worker)
oracles=dict(schema="kat.e11.opus-selected-oracles.v1",policy=policy,scalar=scalar["records"],
             ready=dict(source="en",target="ru",inputs=ready["inputs"],outputs=ready["outputs"],
                        documentOutput=ready["documentOutput"],corpusStatus="known-E05-actual-batch8-beam5"),
             modelFiles=models,
             provenance=dict(scalarPreview=pin(app/"scalar-oracles-bridge-r2.json"),
                             readyPreview=pin(app/"ready-oracles-e05.json"),
                             bridgePrepared=scalar["prepared"],bridgeDecision=scalar["decision"],
                             actualBridgeOperations=scalar["operations"],retainedE05=ready["provenance"]),
             limits=["Known six routing cards and eight E05 blocks; separate from four fresh closed-audio fixtures",
                     "Do not derive batch2 or changed-shape oracles from batch8",
                     "Current M1 functional controls; not a new speed claim"])
save_json(OUT/"opus_selected_oracles.json",oracles)
oracle_sha=pin(OUT/"opus_selected_oracles.json")["sha256"]

# Common selected harness only: preserve the entire measured chain body.
common=(before/"e11_fullchain_common.swift").read_text()
types=r'''// Versioned selected-only E09 sampler/oracle inputs. Historical common harnesses are unchanged.
private struct E11SelectedOpusPolicy: Decodable {
    let revision: String
    let scalarRUENBeam: Int
    let scalarOtherBeam: Int
    let readyBeam: Int
    let maxNewTokens: Int
    let doSample: Bool
    let workerSHA256: String
}
private struct E11SelectedScalarOracle: Decodable {
    let id: String
    let source: String
    let target: String
    let text: String
    let expected: String
    let beam: Int
    let tokenIDs: [Int]
}
private struct E11SelectedReadyOracle: Decodable {
    let source: String
    let target: String
    let inputs: [String]
    let outputs: [String]
    let documentOutput: String
    let corpusStatus: String
}
private struct E11SelectedOpusOracles: Decodable {
    let schema: String
    let policy: E11SelectedOpusPolicy
    let scalar: [E11SelectedScalarOracle]
    let ready: E11SelectedReadyOracle
    let modelFiles: [String: E11Pin]
}
'''
common=replace(common,"private struct E11Inputs: Decodable {",types+"private struct E11Inputs: Decodable {")
common=replace(common,"    let ocrText: [String]\n}","    let ocrText: [String]\n    let opusOracles: E11SelectedOpusOracles\n}")
anchor='    let expectedVersion = inputs.variant == "b0-reconstruction" ? "0.32.2" : "0.32.5"\n'
extra=r'''    try e11Require(inputs.variant == "selected-combination", "Versioned E09 harness is selected-only")
    let opus = inputs.opusOracles
    try e11Require(opus.schema == "kat.e11.opus-selected-oracles.v1" &&
        opus.policy.revision == "E09-scalar-RUEN3-other5-ready5" &&
        opus.policy.scalarRUENBeam == 3 && opus.policy.scalarOtherBeam == 5 &&
        opus.policy.readyBeam == 5 && opus.policy.maxNewTokens == 512 && !opus.policy.doSample &&
        opus.policy.workerSHA256 == "db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8" &&
        inputs.resources["Resources/OpusPython/opus_gpu.py"] == opus.policy.workerSHA256,
        "Selected sampler policy/actual bundled worker differs from the accepted E09 input")
    let routeIDs = ["bridge-en-ru", "bridge-en-uk", "bridge-en-be", "bridge-ru-en", "bridge-uk-en", "bridge-be-en"]
    try e11Require(opus.scalar.map(\.id) == routeIDs && opus.scalar.allSatisfy {
        !$0.text.isEmpty && !$0.expected.isEmpty && !$0.tokenIDs.isEmpty &&
        $0.id == "bridge-" + $0.source + "-" + $0.target &&
        $0.beam == ((($0.source == "ru" && $0.target == "en") ||
                    ($0.source == "en" && $0.target == "ru")) ? 3 : 5)
    }, "Exact six scalar bridge oracles required")
    try e11Require(opus.ready.source == "en" && opus.ready.target == "ru" &&
        opus.ready.inputs.count == 8 && opus.ready.outputs.count == 8 &&
        opus.ready.inputs.allSatisfy { !$0.isEmpty } && opus.ready.outputs.allSatisfy { !$0.isEmpty } &&
        opus.ready.documentOutput == opus.ready.outputs.joined(separator: "\n\n") &&
        opus.ready.corpusStatus == "known-E05-actual-batch8-beam5", "Exact retained batch8/beam5 oracle required")
    let bigPrefix = try XCTUnwrap(inputs.paths["big"]) + "/"
    let stagedBig = inputs.files.filter { $0.key.hasPrefix(bigPrefix) }
    try e11Require(opus.modelFiles.count == 18 && stagedBig.count == 18 && opus.modelFiles.allSatisfy { name, pin in
        let actual = inputs.files[bigPrefix + name]
        return actual?.bytes == pin.bytes && actual?.sha256 == pin.sha256
    }, "Scalar/batch oracles must use the same eighteen pinned Big files")
'''
common=replace(common,anchor,extra+anchor)
common=replace(common,'"OPUSVoice": "scalar; pinned historical/selected beam5 worker and native",',
''' "OPUSBigVoice": "scalar RU-en/en-RU beam3; other scalar routes beam5; max512; no sampling",
                    "OPUSDirectionsVoice": "native scalar beam5; unchanged historical sampler",
                    "OPUSBigReady": "beam5, independent retained actual batch8 oracle",
                    "samplerEvidence": "pinned source and separate E09 actual generate observation; this fullchain does not instrument generate",''')
save(OUT/"e11_fullchain_common.swift",common)

candidate=(before/"e11_candidate_checks.swift").read_text()
candidate=replace(candidate,"// Candidate-only E05/E06 assertions. Keep out of historical B0/Bn common harness.",
"// Selected-only E05/E06/E09 assertions. Historical B0/Bn files and controls stay unchanged.")
candidate=replace(candidate,'    let image = NSImage(size: NSSize(width: 1800, height: 520))',
'''    // Eight known Big lines are kept wide and separate; native fresh two-block geometry stays unchanged.
    let width: CGFloat = paragraphs.count > 2 ? 3600 : 1800
    let height: CGFloat = paragraphs.count > 2 ? CGFloat(paragraphs.count * 160 + 120) : 520
    let fontSize: CGFloat = paragraphs.count > 2 ? 36 : 42
    let image = NSImage(size: NSSize(width: width, height: height))''')
candidate=replace(candidate,"NSRect(x: 0, y: 0, width: 1800, height: 520)","NSRect(x: 0, y: 0, width: width, height: height)")
candidate=replace(candidate,"NSFont.systemFont(ofSize: 42, weight: .regular)","NSFont.systemFont(ofSize: fontSize, weight: .regular)")
candidate=replace(candidate,'        (text as NSString).draw(in: NSRect(x: 70, y: CGFloat(335 - index * 205), width: 1640, height: 145), withAttributes: attributes)',
'''        let y: CGFloat = paragraphs.count > 2 ? height - 130 - CGFloat(index * 160) : CGFloat(335 - index * 205)
        (text as NSString).draw(in: NSRect(x: 70, y: y, width: width - 160, height: 110), withAttributes: attributes)''')
candidate=replace(candidate,'"ocr": "own rendered image through real HybridOCR Apple Vision"],',
'''"ocr": "own rendered image through real HybridOCR Apple Vision",
                "bigTextOCRCorpus": "known E05 exact eight inputs and actual batch8/beam5 outputs",
                "nativeTextOCRCorpus": "fresh unchanged native scalar5/ready2 parity cases",
                "opusSamplerPolicy": context.inputs.opusOracles.policy.revision],''')
old=r'''                var scalar: [String] = []
                for text in context.inputs.textSegments {
                    scalar.append(try await translation.backend.translate(text: text, source: .english, target: target).text)
                }
'''
new=r'''                let bigOracle = context.inputs.opusOracles
                let texts = model == .opusBig ? bigOracle.ready.inputs : context.inputs.textSegments
                var expectedReady: [String] = []
                if model == .opusBig {
                    // Scalar3/5 has its own actual bridge oracle; never infer ready5 output from scalar.
                    for oracle in bigOracle.scalar {
                        let value = try await translation.backend.translate(text: oracle.text,
                            source: try e11Language(oracle.source), target: try e11Language(oracle.target))
                        rows.append(["kind": "known-scalar-bridge", "id": oracle.id, "source": oracle.text,
                            "sourceLanguage": oracle.source, "targetLanguage": oracle.target,
                            "expectedBeamFromPinnedPolicy": oracle.beam, "translation": value.text,
                            "expectedTranslation": oracle.expected, "actualGenerateInstrumented": false])
                        try save("running")
                        try e11Require(value.text == oracle.expected, "Actual selected scalar output differs from bridge oracle")
                    }
                    expectedReady = bigOracle.ready.outputs
                } else {
                    // This explicit unchanged native domain retains the existing scalar5/ready2 contract.
                    for text in texts {
                        expectedReady.append(try await translation.backend.translate(text: text, source: .english, target: target).text)
                    }
                }
'''
candidate=replace(candidate,old,new)
candidate=replace(candidate,'await pipeline.run(audio: nil, text: context.inputs.textSegments.joined(separator: "\\n\\n"),',
'await pipeline.run(audio: nil, text: texts.joined(separator: "\\n\\n"),')
candidate=replace(candidate,'''"sources": context.inputs.textSegments,
                    "scalar": scalar, "textOutput": textResult,''',
'''"sources": texts,
                    "reference": expectedReady, "referenceKind": model == .opusBig ?
                        "known-retained-E05-batch8-beam5" : "fresh-unchanged-native-scalar5-ready2",
                    "textOutput": textResult,''')
candidate=replace(candidate,'textResult == scalar.joined(separator: "\\n\\n"), "Text ready path/parity failed")',
'textResult == expectedReady.joined(separator: "\\n\\n"), "Text ready path/exact reference failed")')
candidate=replace(candidate,'                    let cg = try e11OCRImage(context.inputs.ocrText)',
'''                    let ocrReference = model == .opusBig ? bigOracle.ready.inputs : context.inputs.ocrText
                    let cg = try e11OCRImage(ocrReference)''')
candidate=replace(candidate,'"reference": context.inputs.ocrText, "recognitionSeconds": observed.processingSeconds,',
'''"reference": ocrReference, "knownSource": model == .opusBig,
                        "recognitionSeconds": observed.processingSeconds,''')
anchor='''                    try e11Require(observed.engine == "Apple Vision" && observed.blocks.count >= 2,
                        "Real OCR did not produce both separately placed blocks")
'''
candidate=replace(candidate,anchor,anchor+'''                    if model == .opusBig {
                        // Fail on actual recognition differences; never substitute the known source blocks.
                        try e11Require(observed.blocks.map(\\.text) == bigOracle.ready.inputs,
                            "Actual Vision must recover the exact eight known inputs in order before using the retained batch8 oracle")
                    }
''')
old='''                    var expectedOCR: [String] = []
                    for block in observed.blocks {
                        expectedOCR.append(try await translation.backend.translate(text: block.text, source: .english, target: target).text)
                    }
'''
new='''                    var expectedOCR: [String] = []
                    if model == .opusBig {
                        expectedOCR = bigOracle.ready.outputs
                    } else {
                        for block in observed.blocks {
                            expectedOCR.append(try await translation.backend.translate(text: block.text, source: .english, target: target).text)
                        }
                    }
'''
candidate=replace(candidate,old,new)
candidate=replace(candidate,'"scalar": expectedOCR, "readyCalls": trace.state.readyCalls - beforeImage.readyCalls])',
'''"reference": expectedOCR, "referenceKind": model == .opusBig ?
                            "known-retained-E05-batch8-beam5" : "fresh-unchanged-native-scalar5-ready2",
                        "readyCalls": trace.state.readyCalls - beforeImage.readyCalls])''')
candidate=replace(candidate,'"Actual OCR ready order/box/parity failed"','"Actual OCR ready order/box/exact reference failed"')
save(OUT/"e11_candidate_checks.swift",candidate)

helper=(before/"e11_prepare_app_host.py").read_text()
helper=replace(helper,'HELPER_FILES = ("e11_fullchain_common.swift", "e11_candidate_checks.swift",',
'''SELECTED_ORACLES_SHA = "'''+oracle_sha+'''"
HELPER_FILES = ("opus_selected_oracles.json", "e11_fullchain_common.swift", "e11_candidate_checks.swift",''')
helper=replace(helper,'    path=HERE/"e05_prepare_app_host.py"','    path=REPO/"scripts/research/mac-index-runtime/e05_prepare_app_host.py"')
helper=replace(helper,'def freeze(a):\n',
'''def selected_oracles():
    path=HERE/"opus_selected_oracles.json"
    require(sha(path)==SELECTED_ORACLES_SHA,"Versioned selected oracle changed")
    value=read(path)
    require(value["schema"]=="kat.e11.opus-selected-oracles.v1" and
            value["policy"]["workerSHA256"]=="db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8",
            "Wrong selected oracle policy")
    return value
def freeze(a):
    require(a.variant=="selected-combination","This versioned adapter is selected-only; reuse old helpers for B0/Bn")
    oracle=selected_oracles()
''')
anchor='    originals={name:hashlib.sha256(b).hexdigest() for name,b in blobs.items()}\n'
helper=replace(helper,anchor,anchor+'''    require(originals["shared/native/OpusGPU/opus_gpu.py"]==oracle["policy"]["workerSHA256"],
            "Committed HEAD does not contain the exact admitted E09 worker; do not use a live overlay")
''')
helper=replace(helper,'      direction_capacity=spec["capacity"],tests=[COMMON_TEST]',
'      opus_policy=oracle["policy"],direction_capacity=spec["capacity"],tests=[COMMON_TEST]')
helper=replace(helper,'    f=read(a.freeze);require(f["schema"]=="kat.e11.host-freeze.v1","Wrong E11 freeze")',
'''    f=read(a.freeze);require(f["schema"]=="kat.e11.host-freeze.v1","Wrong E11 freeze")
    require(f["variant"]=="selected-combination" and f["opus_policy"]==selected_oracles()["policy"],
            "Only this selected revision can be prepared")''')
helper=replace(helper,'    p=read(a.prepared);require(p["schema"]=="kat.e11.host-prepared.v1","Wrong prepared host")',
'''    p=read(a.prepared);require(p["schema"]=="kat.e11.host-prepared.v1","Wrong prepared host")
    require(p["variant"]=="selected-combination","Do not reseal historical controls with the selected adapter")
    oracle=selected_oracles()''')
anchor='    staged=read(a.fixture_stage);require(staged["schema"]=="kat.e11.fixture-stage.v1" and staged["host_root"]==str(host),"Wrong fixture stage")\n'
helper=replace(helper,anchor,anchor+'''    require(f["opus_policy"]==oracle["policy"] and
            f["helper_inputs"]["opus_selected_oracles.json"]==rec(HERE/"opus_selected_oracles.json") and
            p["sources"]["shared/native/OpusGPU/opus_gpu.py"]["sha256"]==oracle["policy"]["workerSHA256"],
            "Frozen selected source/policy/oracle linkage differs")
    big_prefix=staged["paths"]["big"]+"/"
    actual_big={name[len(big_prefix):]:pin for name,pin in staged["files"].items() if name.startswith(big_prefix)}
    require(actual_big==oracle["modelFiles"] and len(actual_big)==18,"Oracle and actual staged Big weights differ")
''')
helper=replace(helper,'      fixtures=staged["fixtures"],textSegments=staged["textSegments"],ocrText=staged["ocrText"])',
'''      fixtures=staged["fixtures"],textSegments=staged["textSegments"],ocrText=staged["ocrText"],
      opusOracles=oracle) # Inline metadata only: shared audio/model file inventory remains byte-identical to B0/Bn.''')
helper=replace(helper,'choices=list(RUNTIME),required=True','choices=["selected-combination"],required=True')
ast.parse(helper)
save(OUT/"e11_prepare_app_host.py",helper)
for name in ["e11_prepare_fixtures.py","e11_guard_support.swift","e11_closed_audio_cases.json"]:
    save(OUT/name,(before/name).read_bytes())

# Product component probe uses the same oracle, independently of any scalar/ready equality.
probe=(before/"packaged_runtime_probe.py").read_text()
probe=replace(probe,'P=pathlib.Path\n','''P=pathlib.Path
OPUS_ORACLES=P(__file__).resolve().with_name("opus_selected_oracles.json")
OPUS_ORACLES_SHA="'''+oracle_sha+'''"
''')
anchor='def owned(path):\n'
probe=replace(probe,anchor,'''def selected_oracles():
 value=read(OPUS_ORACLES)
 require(sha(OPUS_ORACLES)==OPUS_ORACLES_SHA and value["schema"]=="kat.e11.opus-selected-oracles.v1",
         "Exact selected scalar/batch oracle required")
 return value
'''+anchor)
probe=replace(probe,' snapshot=verify_json(a.snapshot,a.snapshot_sha256)\n',' snapshot=verify_json(a.snapshot,a.snapshot_sha256)\n oracle=selected_oracles()\n')
anchor=' resources={}\n'
probe=replace(probe,anchor,''' require(snapshot["sources"]["shared/native/OpusGPU/opus_gpu.py"]["sha256"]==oracle["policy"]["workerSHA256"],
         "Selected shipping source does not match the admitted E09 worker")
'''+anchor)
probe=replace(probe,'  resources=resources,helper_sha256=sha(P(__file__)),scope=',
'  resources=resources,opus_oracles=oracle,helper_sha256=sha(P(__file__)),scope=')
anchor=' require(sha(P(__file__))==receipt["helper_sha256"],"Use the exact source helper that sealed the product")\n'
probe=replace(probe,anchor,anchor+''' oracle=selected_oracles()
 require(receipt["opus_oracles"]==oracle and
         receipt["resources"]["Resources/OpusPython/opus_gpu.py"]["sha256"]==oracle["policy"]["workerSHA256"],
         "Actual packaged worker/oracle policy changed")
''')
probe=replace(probe,'  mode="functional_component_smoke" if a.models else "model_free_imports",',
'''  mode="functional_component_smoke" if a.models else "model_free_imports",
  opus_policy=oracle["policy"],opus_generation_observation="source/byte pin plus exact outputs; generate is not instrumented here",''')
old='''   e=opus_gpu.Engine(str(model))
   for case in CASES:
    request=dict(source=case["source"],target=case["target"])
    scalar=[e.run(dict(request,text=text)) for text in case["texts"]]
    require(all(x.get("code")==0 and x.get("device")=="mps:0" and x.get("precision")=="float16" and x.get("text") for x in scalar),"Packaged scalar OPUS failed")
    batch=e.run_batch(dict(request,command="run_batch",id=1,texts=case["texts"]))
    require(batch.get("code")==0 and len(batch.get("items",[]))==2,"Packaged ready batch failed")
    require(all(x.get("code")==0 and x.get("text")==y["text"] for x,y in zip(batch["items"],scalar)),"Ready/scalar output differs")
    reuse=e.run(dict(request,text=case["texts"][0]))
    require(reuse.get("code")==0 and reuse.get("text")==scalar[0]["text"],"Scalar worker reuse failed")
    rows.append(dict(id=case["id"],inputs=case["texts"],scalar=scalar,batch=batch,reuse=reuse))
   e.models.clear();torch.mps.synchronize();torch.mps.empty_cache()
'''
new='''   relative=safe_relative(stage["paths"]["big"])
   stage_big={str(P(k).relative_to(relative)):v for k,v in stage["files"].items() if P(k).is_relative_to(relative)}
   require(stage_big==oracle["modelFiles"] and len(stage_big)==18,"Selected scalar/batch oracle model pins differ")
   e=opus_gpu.Engine(str(model))
   try:
    for case in oracle["scalar"]:
     response=e.run(dict(source=case["source"],target=case["target"],text=case["text"]))
     row=dict(kind="known-scalar-bridge",id=case["id"],input=case["text"],source=case["source"],
              target=case["target"],expected_beam=case["beam"],response=response,expected=case["expected"])
     rows.append(row);print("E11_PROFILE_OUTPUT "+json.dumps(row,ensure_ascii=False),file=sys.stderr)
     require(response.get("code")==0 and response.get("device")=="mps:0" and
             response.get("precision")=="float16" and response.get("text")==case["expected"],
             "Packaged selected scalar differs from its independent bridge oracle")
    ready=oracle["ready"]
    batch=e.run_batch(dict(source=ready["source"],target=ready["target"],command="run_batch",id=1,texts=ready["inputs"]))
    row=dict(kind="known-E05-batch8-beam5",inputs=ready["inputs"],response=batch,expected=ready["outputs"])
    rows.append(row);print("E11_PROFILE_OUTPUT "+json.dumps(row,ensure_ascii=False),file=sys.stderr)
    require(batch.get("code")==0 and len(batch.get("items",[]))==8 and
            all(x.get("code")==0 and x.get("text")==expected for x,expected in zip(batch["items"],ready["outputs"])),
            "Packaged ready batch differs from the retained actual batch8/beam5 oracle")
    case=oracle["scalar"][0]
    reuse=e.run(dict(source=case["source"],target=case["target"],text=case["text"]))
    row=dict(kind="scalar-reuse-after-ready",id=case["id"],response=reuse,expected=case["expected"])
    rows.append(row);print("E11_PROFILE_OUTPUT "+json.dumps(row,ensure_ascii=False),file=sys.stderr)
    require(reuse.get("code")==0 and reuse.get("text")==case["expected"],"Scalar reuse differs from its independent oracle")
   finally:
    e.models.clear();torch.mps.synchronize();torch.mps.empty_cache()
'''
probe=replace(probe,old,new)
ast.parse(probe)
save(OUT/"packaged_runtime_probe.py",probe)

changed=["e11_prepare_app_host.py","e11_fullchain_common.swift","e11_candidate_checks.swift","packaged_runtime_probe.py"]
for name in changed:
    a=(before/name).read_text();b=(OUT/name).read_text()
    save(OUT/(name+".diff"),"".join(difflib.unified_diff(a.splitlines(True),b.splitlines(True),fromfile="before/"+name,tofile=name)))
for name in ["e11_prepare_app_host.py","e11_prepare_fixtures.py","packaged_runtime_probe.py"]:
    ast.parse((OUT/name).read_text())
require((OUT/"e11_closed_audio_cases.json").read_bytes()==(HERE/"e11_closed_audio_cases.json").read_bytes(),"Audio corpus changed")
for name in sources:require(pin(HERE/name)==original[name],"Existing source changed during new preparation")
require(pin(OLD_PROFILE)==original["packaged_runtime_probe.py"],"Frozen old probe changed")
files=sources+[ "opus_selected_oracles.json","packaged_runtime_probe.py"]+[x+".diff" for x in changed]
save_json(OUT/"source-manifest-r1.json",dict(schema=1,status="source_only_not_typechecked_not_prepared_not_run",
    files={name:pin(OUT/name) for name in files},originals=original,knownOracleSHA256=oracle_sha,
    checks=dict(pythonAST=3,oldFilesUnchanged=True,audioCorpusByteIdentical=True,
                swiftFrontend=False,build=False,modelImports=False,modelHashes=False),
    scope="Selected committed HEAD only; historical helpers/hosts/receipts and registered file remain untouched"))
print(json.dumps(dict(manifest=pin(OUT/"source-manifest-r1.json"),oracleSHA256=oracle_sha,
                     files={name:pin(OUT/name) for name in changed}),ensure_ascii=False))
