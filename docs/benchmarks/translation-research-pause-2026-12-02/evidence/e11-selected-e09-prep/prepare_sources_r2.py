#!/usr/bin/env python3
"""Source-only narrow correction and separate future live-test patch."""
from pathlib import Path
import ast,difflib,hashlib,json
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
OUT=BASE/"e11-selected-e09-prep"
def pin(path):
 path=Path(path).resolve();data=path.read_bytes();return dict(path=str(path),bytes=len(data),sha256=hashlib.sha256(data).hexdigest())
def save(path,data):
 if isinstance(data,str):data=data.encode()
 with Path(path).open("xb") as f:f.write(data)
def js(path,value):save(path,json.dumps(value,ensure_ascii=False,indent=2,sort_keys=True)+"\n")
def replace(text,old,new):
 assert text.count(old)==1,old[:150]
 return text.replace(old,new,1)
manifest=json.loads((OUT/"source-manifest-r1.json").read_text())
for row in manifest["files"].values():assert pin(row["path"])==row
rev=OUT/"revisions";rev.mkdir()
candidate=OUT/"e11_candidate_checks.swift";old=candidate.read_text()
save(rev/"e11_candidate_checks.r1.swift",old)
save(rev/"e11_candidate_checks.r1.diff",(OUT/"e11_candidate_checks.swift.diff").read_bytes())
new=replace(old,"width: width - 160, height: 110)","width: width - 160, height: paragraphs.count > 2 ? 110 : 145)")
candidate.write_text(new)
original=(OUT/"before/e11_candidate_checks.swift").read_text()
(OUT/"e11_candidate_checks.swift.diff").write_text("".join(difflib.unified_diff(original.splitlines(True),new.splitlines(True),fromfile="before/e11_candidate_checks.swift",tofile="e11_candidate_checks.swift")))
live=ROOT/"apps/macos/tests/runtime/OpusGPUIntegrationTests.swift";raw=live.read_text()
save(OUT/"OpusGPUIntegrationTests.live-before.swift",raw)
oracle=json.loads((OUT/"opus_selected_oracles.json").read_text())
start=raw.index("    @MainActor func testRealReadyBatchesTextOCRAndScalarVoiceParity()")
end=raw.index("\n    func testRealDirectionsReadyBatchAndScalarParity()",start)
old_method=raw[start:end];method=old_method
method=replace(method,'        let worker = OpusGPUTranslationBackend()\n',
'''        // Selector retained; selected scalar3 and ready5 now have independent known oracles.
        let packedWorker = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/OpusPython/opus_gpu.py")
        let workerSHA = SHA256.hash(data: try Data(contentsOf: packedWorker)).map { String(format: "%02x", $0) }.joined()
        guard workerSHA == "db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8" else {
            XCTFail("This live selected-profile test requires the admitted E09 worker; historical E05 uses its frozen test source")
            throw PipelineError.inference
        }
        let worker = OpusGPUTranslationBackend()
''')
method=replace(method,'        await image.prepare(URL(fileURLWithPath: path), model: .opusBig)\n',
'''        do {
        await image.prepare(URL(fileURLWithPath: path), model: .opusBig)
''')
method=replace(method,"// Frozen E05 en-maintenance + en-travel sources, known corpus; this is integration parity.",
"// Known E05 batch8/beam5 sources and actual outputs; scalar uses separate bridge cards.")
scalar=[next(x for x in oracle["scalar"] if x["id"]==i) for i in ("bridge-en-ru","bridge-ru-en")]
def swift(s):return json.dumps(s,ensure_ascii=False)
expected='        // Retained actual E05 app-outputs SHA4af199ec…; no output is computed from scalar here.\n'
expected+='        let expectedReady = [\n'+",\n".join("            "+swift(x) for x in oracle["ready"]["outputs"])+'\n        ]\n'
expected+='        // Actual successful E09 bridge decision SHA2dd6ec16…; each scalar output is independent.\n'
expected+='        let scalarCases: [(SpeechLanguage, SpeechLanguage, String, String)] = [\n'
expected+=",\n".join("            ("+(".english, .russian" if x["source"]=="en" else ".russian, .english")+", "+swift(x["text"])+", "+swift(x["expected"])+")" for x in scalar)+'\n        ]\n'
expected+='''        var scalarOutputs: [String] = []
        for (source, target, text, expected) in scalarCases {
            let result = try await router.translate(text: text, source: source, target: target)
            scalarOutputs.append(result.text)
            XCTAssertEqual(result.text, expected, "Scalar must match its actual bridge oracle")
        }
        try recordE05("big-selected-scalar-oracles", sources: scalarCases.map { $0.2 }, outputs: scalarOutputs)
'''
old='''        var scalar: [String] = []
        for text in texts {
            let result = try await router.translate(text: text, source: .english, target: .russian)
            scalar.append(result.text)
        }
'''
method=replace(method,old,expected)
method=replace(method,'scalar.joined(separator: "\\n\\n")','expectedReady.joined(separator: "\\n\\n")')
method=replace(method,'XCTAssertEqual(image.translated.map(\\.translation), scalar)','XCTAssertEqual(image.translated.map(\\.translation), expectedReady)')
method=replace(method,'''        let voice = try await router.translate(text: texts[0], source: .english, target: .russian)
        XCTAssertEqual(voice.text, scalar[0], "Voice's scalar API must still work after ready work and cancellation")''',
'''        let voice = try await router.translate(text: scalarCases[0].2, source: scalarCases[0].0, target: scalarCases[0].1)
        XCTAssertEqual(voice.text, scalarCases[0].3, "Voice's scalar API must preserve its independent oracle after cancellation")''')
method=replace(method,'''        print("E05_APP_BIG_READY_OK text=true ocr=true scalar=true cancellation=request-level reuse=true")
    }
''','''        print("E05_APP_BIG_READY_OK text=true ocr=true scalar=true independentProfileOracles=true cancellation=request-level reuse=true")
        } catch {
            await image.close()
            throw error
        }
    }
''')
proposed=raw[:start]+method+raw[end:]
assert proposed[:start]==raw[:start] and proposed[proposed.index("\n    func testRealDirectionsReadyBatchAndScalarParity()",start):]==raw[end:]
save(OUT/"OpusGPUIntegrationTests.live-proposed.swift",proposed)
diff="".join(difflib.unified_diff(raw.splitlines(True),proposed.splitlines(True),
 fromfile="a/apps/macos/tests/runtime/OpusGPUIntegrationTests.swift",
 tofile="b/apps/macos/tests/runtime/OpusGPUIntegrationTests.swift"))
save(OUT/"OpusGPUIntegrationTests.live-contract-r1.patch",diff)
js(OUT/"live-contract-patch-r1.json",dict(status="proposal_only_not_applied_not_typechecked",
 before=pin(live),proposed=pin(OUT/"OpusGPUIntegrationTests.live-proposed.swift"),
 patch=pin(OUT/"OpusGPUIntegrationTests.live-contract-r1.patch"),
 exact_scope="One existing Big test method only; selector and original opt-in/resource guard retained; no arbitrary skip",
 scalar_cases=2,retained_ready_items=8,expected_worker_sha256=oracle["policy"]["workerSHA256"],
 source_oracles=pin(OUT/"opus_selected_oracles.json"),
 historical_frozen_sources_changed=False,current_E09_host_changed=False))
# The complete measured fullchain suffix is byte-identical to the old common harness.
a=(OUT/"before/e11_fullchain_common.swift").read_text();b=(OUT/"e11_fullchain_common.swift").read_text()
marker='        try report("running")\n        for profile in profiles {'
assert a[a.index(marker):]==b[b.index(marker):]
for name in ["e11_prepare_app_host.py","e11_prepare_fixtures.py","packaged_runtime_probe.py"]:
 ast.parse((OUT/name).read_text())
# Do not call Swift frontend while root owns the serial heavy window.
for name in ["e11_fullchain_common.swift","e11_candidate_checks.swift","OpusGPUIntegrationTests.live-proposed.swift"]:
 assert not any("XCTAssert" in line and "await " in line for line in (OUT/name).read_text().splitlines())
for name,row in manifest["originals"].items():
 assert pin(row["path"])==row
assert pin(live)==json.loads((OUT/"live-contract-patch-r1.json").read_text())["before"]
files=list(manifest["files"])+["OpusGPUIntegrationTests.live-before.swift","OpusGPUIntegrationTests.live-proposed.swift",
 "OpusGPUIntegrationTests.live-contract-r1.patch","live-contract-patch-r1.json"]
js(OUT/"source-manifest-r2.json",dict(schema=1,status="source_only_not_typechecked_not_prepared_not_run",
 files={name:pin(OUT/name) for name in files},previous_manifest=pin(OUT/"source-manifest-r1.json"),
 originals=manifest["originals"],checks=dict(pythonAST=3,originalFilesUnchanged=True,
 measuredFullchainSuffixByteIdentical=True,nativeTwoParagraphOCRGeometryUnchanged=True,
 noAwaitInXCTAssertLine=True,swiftFrontend=False,build=False,modelImports=False,modelHashes=False),
 scope="Selected committed HEAD adapter; separate live-contract patch proposal; no edits to registered or historical files"))
print(json.dumps(dict(manifest=pin(OUT/"source-manifest-r2.json"),livePatch=pin(OUT/"live-contract-patch-r1.json"),
 candidate=pin(candidate),probe=pin(OUT/"packaged_runtime_probe.py")),ensure_ascii=False))
