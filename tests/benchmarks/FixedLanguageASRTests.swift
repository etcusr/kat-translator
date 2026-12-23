import XCTest
import OfflineCore
@testable import OfflineTranslator

/// Opt-in synthetic file test, deliberately unavailable on physical devices.
final class FixedLanguageASRTests: XCTestCase {
    func testTinyFixedLanguageAndNoise() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Dedicated simulator only")
        #else
        guard ProcessInfo.processInfo.environment["KAT_FIXED_ASR"] == "1" else { throw XCTSkip("Opt-in synthetic corpus") }
        let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("asr-noise-1222")
        let rows = try String(contentsOf: root.appendingPathComponent("cases.tsv"), encoding: .utf8).split(separator:"\n")
        XCTAssertEqual(rows.count, 35)
        let model = root.appendingPathComponent("asr-tinyasr-en-ru-uk-v8")
        let tiny = TinySpeechBackend()
        let start = ProcessInfo.processInfo.systemUptime
        try await tiny.load(modelURL:model)
        var lines = [[String:Any]]()
        lines.append(["model":"tiny","prepare":ProcessInfo.processInfo.systemUptime-start])
        var missing = [String](), invented = [String]()
        func words(_ text:String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        for row in rows {
            let item=row.split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
            XCTAssertEqual(item.count,4)
            let (name, language, gold, condition)=(item[0],item[1],item[2],item[3])
            XCTAssertTrue(name.hasSuffix(".wav") && !name.contains("/"))
            let audio=try AudioFileImport.read(root.appendingPathComponent(name))
            let languages: [SpeechLanguage] = language=="none" ? [.english,.russian] : [try XCTUnwrap(SpeechLanguage(rawValue:language))]
            for lang in languages {
                let t=ProcessInfo.processInfo.systemUptime
                var report:[String:Any]=["model":"tiny","file":name,"language":lang.rawValue,"gold":gold,"condition":condition]
                do {
                    let result=try await tiny.transcribe(audio,language:lang)
                    report["text"]=result.text
                    if gold.isEmpty {
                        if !words(result.text).isEmpty { invented.append(name+":"+lang.rawValue) }
                    } else if words(result.text) != words(gold) { missing.append(name+":"+lang.rawValue) }
                } catch {
                    report["error"]=error.localizedDescription
                    missing.append(name+":"+lang.rawValue)
                }
                report["wall"]=ProcessInfo.processInfo.systemUptime-t
                lines.append(report)
            }
        }
        await tiny.unload()
        let result=try lines.map { row in
            String(decoding:try JSONSerialization.data(withJSONObject:row,options:.sortedKeys),as:UTF8.self)
        }.joined(separator:"\n")+"\n"
        try result.write(to:root.appendingPathComponent("ios-results.jsonl"),atomically:true,encoding:.utf8)
        XCTAssertTrue(missing.isEmpty,missing.joined(separator:", "))
        XCTAssertTrue(invented.isEmpty,invented.joined(separator:", "))
        print("IOS_TINY_FIXED_ASR_PASS")
        #endif
    }
}

/// The same long synthetic numbered text used by the native Mac probe.
final class NumberedParagraphRuntimeTests: XCTestCase {
    func testRealVoxNumberedParagraphs() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Dedicated simulator only")
        #else
        guard ProcessInfo.processInfo.environment["KAT_NUMBERED_PARAGRAPH"] == "1" else { throw XCTSkip("Opt-in synthetic corpus") }
        let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let source = try String(contentsOf: root.appendingPathComponent("numbered-zh.txt"), encoding: .utf8)
        XCTAssertGreaterThan(source.count,1000)
        let backend=RoutedTranslationBackend()
        try await backend.load(modelURL:Bundle.main.bundleURL.appendingPathComponent(VoxNexus.filename),model:.voxNexus)
        let whole=try await backend.translate(text:source,source:.chinese,target:.russian)
        let formatted=try await backend.translateParagraphs(text:source,source:.chinese,target:.russian,progress:{_ in},partial:{_ in})
        await backend.unload()
        let blocks=formatted.text.components(separatedBy:"\n\n")
        XCTAssertEqual(blocks.count,12,formatted.text)
        let regex=try NSRegularExpression(pattern:#"(?<![0-9])52[0-9]{2}(?![0-9])"#)
        for (i,block) in blocks.enumerated() {
            let ids=regex.matches(in:block,range:NSRange(block.startIndex...,in:block)).compactMap { Range($0.range,in:block).map { String(block[$0]) } }
            XCTAssertEqual(ids,[String(5201+i)])
        }
        XCTAssertEqual(whole.text.split(whereSeparator: \.isWhitespace),formatted.text.split(whereSeparator: \.isWhitespace))
        XCTAssertEqual(whole.fragments,formatted.fragments)
        try formatted.text.write(to:root.appendingPathComponent("numbered-zh-result.txt"),atomically:true,encoding:.utf8)
        print("IOS_LONG_NUMBERED_PARAGRAPHS_PASS no repeated inference, 12 paragraphs")
        #endif
    }
}


/// Real local model on the isolated simulator, using frozen long decimal inputs.
final class DecimalBoundaryRuntimeTests: XCTestCase {
    func testRealVoxLongDecimals() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Dedicated simulator only")
        #else
        guard ProcessInfo.processInfo.environment["KAT_LONG_DECIMAL"] == "1" else { throw XCTSkip("Opt-in synthetic corpus") }
        let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let backend=RoutedTranslationBackend()
        try await backend.load(modelURL:Bundle.main.bundleURL.appendingPathComponent(VoxNexus.filename),model:.voxNexus)
        let cases: [(String,SpeechLanguage,SpeechLanguage)] = [("en",.english,.russian),("ru",.russian,.english)]
        for (lang,from,to) in cases {
            let input=root.appendingPathComponent("\(lang)-decimal.txt")
            let source=try String(contentsOf:input,encoding:.utf8)
            XCTAssertGreaterThan(source.count,3000)
            let whole=try await backend.translate(text:source,source:from,target:to)
            let formatted=try await backend.translateParagraphs(text:source,source:from,target:to,progress:{_ in},partial:{_ in})
            XCTAssertEqual(whole.text,formatted.text)
            XCTAssertEqual(whole.fragments,formatted.fragments)
            XCTAssertGreaterThan(whole.fragments,1)
            let result=formatted.text
            if lang=="en" {
                XCTAssertNotNil(result.range(of:#"123[,.]45\s*(?:евро|EUR)"#,options:[.regularExpression,.caseInsensitive]),result)
                let regex=try NSRegularExpression(pattern:#"(?<!\d)780(?!\d)"#)
                XCTAssertEqual(regex.numberOfMatches(in:result,range:NSRange(result.startIndex...,in:result)),2,result)
                for marker in ["748","120","WH-4837","RT-9462","07:10","07:30"] { XCTAssertTrue(result.contains(marker),marker) }
            } else {
                XCTAssertNotNil(result.range(of:#"98[.,]76\s*mm"#,options:[.regularExpression,.caseInsensitive]),result)
                for marker in ["LAB-2764","NOTE-6318","86,500","83,700","15,000"] { XCTAssertTrue(result.contains(marker),marker) }
            }
            XCTAssertEqual(source,try String(contentsOf:input,encoding:.utf8))
            try result.write(to:root.appendingPathComponent("\(lang)-decimal-result.txt"),atomically:true,encoding:.utf8)
            print("IOS_LONG_DECIMAL_PASS \(lang), exact input and both translation paths")
        }
        await backend.unload()
        #endif
    }
}
