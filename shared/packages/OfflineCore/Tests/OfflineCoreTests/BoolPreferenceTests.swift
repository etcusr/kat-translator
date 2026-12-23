import Foundation
import XCTest
@testable import OfflineCore

final class BoolPreferenceTests: XCTestCase {
    func testFastTextApplicationDefaultAndExplicitOverrideReachRequestSelection() throws {
        let suite = "KatFastTextPreferenceTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = PlanInput.text("First paragraph.\n\nSecond paragraph.")
        let catalog = Data(#"{"models":[{"slug":"normal","visibility":"list","input_modalities":["text","image"]},{"slug":"gpt-6-luna","visibility":"list","input_modalities":["text"],"supported_reasoning_levels":[{"effort":"low"}]}]}"#.utf8)
        let unsupported = Data(#"{"models":[{"slug":"normal","visibility":"list"}]}"#.utf8)
        for (saved, expected) in [(nil as Bool?, true), (false as Bool?, false), (true as Bool?, true)] {
            if let saved { defaults.set(saved, forKey: PlanFastTextPreference.key) }
            else { defaults.removeObject(forKey: PlanFastTextPreference.key) }
            let enabled = PlanFastTextPreference.enabled(in: defaults)
            XCTAssertEqual(enabled, expected)
            let choice = try PlanWire.select(input, source: .english, target: .russian, catalog: catalog, fastText: enabled)
            let body = try PlanWire.request(choice.input, source: .english, target: .russian, model: choice.model, reasoningEffort: choice.reasoningEffort)
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(request["model"] as? String, expected ? "gpt-6-luna" : "normal")
            XCTAssertEqual((request["reasoning"] as? [String: String])?["effort"], expected ? "low" : nil)
            XCTAssertEqual(try PlanWire.select(input, source: .english, target: .russian, catalog: unsupported, fastText: enabled).model, "normal")
            XCTAssertNil(try PlanWire.select(input, source: .english, target: .russian, catalog: unsupported, fastText: enabled).reasoningEffort)
            XCTAssertNil(try PlanWire.select(.jpeg(Data([1])), source: .english, target: .russian, catalog: catalog, fastText: enabled).reasoningEffort)
            XCTAssertNil(defaults.object(forKey: "chatGPTTranslationMode"))
        }
    }

    func testNativeAndStringValuesDoNotFallBackToOppositeDefaults() throws {
        let suite = "KatBoolPreferenceTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "test.switch"
        XCTAssertTrue(defaults.boolPreference(key, fallback: true))
        XCTAssertFalse(defaults.boolPreference(key, fallback: false))
        for value in [false, true] {
            for representation: Any in [value, value ? "YES" : "NO", value ? "true" : "false", value ? "1" : "0"] {
                defaults.set(representation, forKey: key)
                XCTAssertEqual(defaults.boolPreference(key, fallback: !value), value, String(describing: representation))
            }
        }
        // An existing but unrecognized preference uses Foundation's false
        // interpretation, not a true fallback that could enable recording.
        defaults.set("unknown", forKey: key)
        XCTAssertFalse(defaults.boolPreference(key, fallback: true))
        defaults.removeObject(forKey: key)
        XCTAssertTrue(defaults.boolPreference(key, fallback: true))
    }
}
