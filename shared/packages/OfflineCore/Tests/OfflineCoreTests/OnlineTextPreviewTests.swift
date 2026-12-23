import XCTest
@testable import OfflineCore

final class OnlineTextPreviewTests: XCTestCase {
    func testLocalWorkSizeUsesUnicodeScalarsNotUtf16OrGraphemes() {
        XCTAssertFalse(LocalTextPreviewPolicy.accepts(String(repeating:"a",count:249)))
        XCTAssertTrue(LocalTextPreviewPolicy.accepts(String(repeating:"a",count:250)))
        XCTAssertFalse(LocalTextPreviewPolicy.accepts(String(repeating:"a",count:120)+String(repeating:"😀",count:65)))
        XCTAssertTrue(LocalTextPreviewPolicy.accepts(String(repeating:"a",count:185)+String(repeating:"😀",count:65)))
        XCTAssertTrue(LocalTextPreviewPolicy.accepts(String(repeating:"e\u{301}",count:125)))
    }
    func testEveryPrefixProducesOnlyTranslationContent() {
        let wire = #"{"language":"en","other":{"blocks":[{"translation":"DO NOT SHOW"}]},"blocks":[{"original":"SECRET","translation":"Привет \"мир\"\n\uD83D\uDE00"},{"translation":"第二段"}]}"#
        let expected = "Привет \"мир\"\n😀\n\n第二段"
        var shown = [String]()
        for length in 0...wire.count {
            if let text = OnlineTextPreview.translationPrefix(String(wire.prefix(length))) {
                XCTAssertTrue(expected.hasPrefix(text), text)
                shown.append(text)
            }
        }
        XCTAssertEqual(shown.last, expected)
        XCTAssertTrue(shown.contains("Привет"))
        XCTAssertTrue(shown.count > 10)
    }
    func testStreamPublishesOnlyTextAndFlushesThrottledTail() throws {
        func line(_ value:String,item:String="a",type:String="response.output_text.delta") throws -> String {
            "data: " + String(decoding: try JSONSerialization.data(withJSONObject:[
                "type":type,"delta":value,"item_id":item,"output_index":0,"content_index":0
            ]), as: UTF8.self)
        }
        var stream=OnlineTextPreviewStream()
        XCTAssertEqual(stream.receive(try line("secret",type:"response.reasoning_text.delta"),elapsed:0),.unchanged)
        XCTAssertEqual(stream.receive(try line(#"{"blocks":[{"translation":"Пер"#),elapsed:0.01),.show("Пер"))
        XCTAssertEqual(stream.receive(try line("евод"),elapsed:0.02),.unchanged)
        XCTAssertEqual(stream.flush(elapsed:0.03),.show("Перевод"))
        XCTAssertEqual(stream.receive(try line("wrong",item:"b"),elapsed:0.2),.show(nil))
        XCTAssertEqual(stream.receive(try line("late"),elapsed:0.3),.unchanged)
        var bounded=OnlineTextPreviewStream()
        XCTAssertEqual(bounded.receive(try line(#"{"blocks":[{"translation":"ok"#),elapsed:0),.show("ok"))
        XCTAssertEqual(bounded.receive(try line(String(repeating:"x",count:OnlineTextPreview.byteLimit)),elapsed:1),.unchanged)
        XCTAssertEqual(bounded.flush(elapsed:2),.unchanged)
    }
    func testMalformedAndUnrelatedContentRemainHidden() {
        XCTAssertNil(OnlineTextPreview.translationPrefix(#"{"translation":"never"}"#))
        XCTAssertNil(OnlineTextPreview.translationPrefix(#"{"blocks":[{"original":"never"#))
        XCTAssertNil(OnlineTextPreview.translationPrefix(#"{"blocks":[{"translation":"bad\q"#))
        XCTAssertNil(OnlineTextPreview.translationPrefix(#"{"blocks":[{"translation":"bad\uDE00"#))
        XCTAssertNil(OnlineTextPreview.translationPrefix(#"{"blocks":[{"translation":"one","translation":"two"#))
        XCTAssertNil(OnlineTextPreview.translationPrefix(String(repeating: "a", count: OnlineTextPreview.byteLimit+1)))
        XCTAssertEqual(OnlineTextPreview.translationPrefix(#"{"blocks":[{"translation":"safe\uD83D\uDE"#),"safe")
        XCTAssertEqual(OnlineTextPreview.translationPrefix(#"{"blocks":[{"translation":"safe\uD83D\uDE00"#),"safe😀")
    }
}
