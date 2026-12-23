import XCTest
import Security
@testable import OfflineCore

final class PlanTranslationTests: XCTestCase {
    private func stream(_ body: String, status: String = "completed") throws -> Data {
        let output: [String:Any] = ["role":"assistant","type":"message","content":[["type":"output_text","text":body]]]
        let payload: [String:Any] = ["status":status,"output":[output]]
        let json = try JSONSerialization.data(withJSONObject:["type":"response.completed","response":payload])
        return Data("event: response.completed\r\ndata: ".utf8) + json + Data("\r\n\r\ndata: [DONE]\n".utf8)
    }

    func testEveryOnlineLanguageCanBeRequestedWithoutLocalModels() throws {
        for item in TranslationLanguage.online {
            let language = try XCTUnwrap(SpeechLanguage(rawValue: item.id))
            let peer: SpeechLanguage = language == .russian ? .english : .russian
            for (source, target) in [(language, peer), (peer, language)] {
                let wire = try PlanWire.request(.text("Hello"), source: source, target: target, model: "test")
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
                let instructions = try XCTUnwrap(body["instructions"] as? String)
                XCTAssertTrue(instructions.contains("from \(source.rawValue) to "))
                XCTAssertTrue(instructions.contains(TranslationLanguage.details(target).englishName))
                if item.id.count > 2 { XCTAssertTrue(instructions.contains(item.englishName)) }
            }
        }
    }

    func testQuickChoiceAndConsentTransitions() {
        for mode in TranslationAccess.allCases {
            XCTAssertTrue(mode.quickChoices.contains(mode))
            XCTAssertEqual(mode.quickChoices.first, .offline)
            XCTAssertEqual(mode.quickChoices.last, .online)
        }
        var consent = TranslationConsent()
        XCTAssertFalse(consent.requiresApproval(for: .offline, sendsTranscript: false))
        XCTAssertTrue(consent.requiresApproval(for: .automatic, sendsTranscript: false))
        XCTAssertTrue(consent.requiresApproval(for: .online, sendsTranscript: true))
        consent.approve(includingTranscript: false)
        XCTAssertFalse(consent.requiresApproval(for: .automatic, sendsTranscript: false))
        XCTAssertTrue(consent.requiresApproval(for: .online, sendsTranscript: true))
        XCTAssertFalse(consent.requiresApproval(for: .online, sendsTranscript: false))
        consent.approve(includingTranscript: true)
        consent.approve(includingTranscript: false)
        XCTAssertFalse(consent.requiresApproval(for: .online, sendsTranscript: true))
    }

    func testRememberedApprovalSurvivesOfflineAndResetsExplicitly() throws {
        let suite = "KatConsentTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var restored = TranslationConsent(restoring: defaults, previousMode: .automatic)
        XCTAssertTrue(restored.content)
        XCTAssertFalse(restored.transcripts)
        restored.save(in: defaults)
        XCTAssertEqual(TranslationConsent(restoring: defaults, previousMode: .offline), restored)
        defaults.set(true, forKey: "chatGPTMicrophoneTranscriptApproved")
        restored = TranslationConsent(restoring: defaults, previousMode: .online)
        XCTAssertTrue(restored.transcripts)
        restored.save(in: defaults)
        let again = TranslationConsent(restoring: defaults, previousMode: .offline)
        XCTAssertFalse(again.requiresApproval(for: .online, sendsTranscript: true))
        TranslationConsent().save(in: defaults)
        XCTAssertEqual(TranslationConsent(restoring: defaults, previousMode: .offline), TranslationConsent())
    }

    @MainActor func testCredentialStoreFailuresAreDistinctAndNeverSilentlyReplay() async throws {
        XCTAssertEqual(PlanFailure.credentialStoreFailure(errSecMissingEntitlement), .credentialConfiguration)
        XCTAssertEqual(PlanFailure.credentialStoreFailure(errSecInteractionNotAllowed), .credentialStorage)
        XCTAssertEqual(PlanFailure.credentialStoreFailure(errSecDecode), .credentialStorage)
        for issue in [PlanFailure.credentialStorage, .credentialConfiguration] {
            XCTAssertFalse(issue.canFallback)
            XCTAssertNotEqual(issue.localizedDescription, PlanFailure.denied.localizedDescription)
            let router = PlanRouter(access: .automatic) { _,_,_ in throw issue }
            do {
                _ = try await router.run(.text("Hello"), source: .english, target: .russian)
                XCTFail("Local protected store failure must remain visible")
            } catch { XCTAssertEqual(error as? PlanFailure, issue) }
            XCTAssertEqual(router.notice, issue.localizedDescription)
        }
    }

    func testRefreshFailurePreservesTemporarySessions() {
        let rejected = Data(#"{"error":{"code":"refresh_token_invalidated"}}"#.utf8)
        XCTAssertEqual(PlanLogin.refreshError(status: 400, data: rejected), .signedOut)
        XCTAssertEqual(PlanLogin.refreshError(status: 503, data: rejected), .network)
        XCTAssertEqual(PlanLogin.refreshError(status: 400, data: Data(#"{"error":"invalid_client"}"#.utf8)), .noPermission)
        XCTAssertEqual(PlanLogin.refreshError(status: 401, data: Data()), .network)
        XCTAssertEqual(PlanLogin.refreshError(status: 400, data: Data(#"{"error":"temporarily_unavailable"}"#.utf8)), .network)
    }

    func testRegistrationAndReauthorization() throws {
        let request = try PlanLogin(port: 40000,hostID:"test",registered:nil)
        let next = try PlanLogin(port: 40001,hostID:"test",registered:"issued")
        XCTAssertNotEqual(request.verifier, next.verifier)
        XCTAssertNotEqual(request.state, next.state)
        XCTAssertNotEqual(request.nonce, next.nonce)
        XCTAssertFalse(request.url.absoluteString.contains(request.verifier))
        XCTAssertTrue(request.url.absoluteString.contains("agent_name_hint"))
        XCTAssertFalse(next.url.absoluteString.contains("agent_name_hint"))
        let a = "?state=\(request.state)&code=code"
        let b = "?state=\(next.state)&code=code"
        XCTAssertEqual(try request.resolve(URL(string:request.redirect+a+"&client_id=issued")!).client,"issued")
        XCTAssertEqual(try next.resolve(URL(string:next.redirect+b)!).client,"issued")
        for value in [request.redirect+a, request.redirect+a+"&client_id=dynamic_agent_client",
                      request.redirect+b+"&client_id=issued",next.redirect+a+"&client_id=issued",
                      request.redirect+a+"&state=extra&client_id=issued", request.redirect+a+"&client_id=issued&error=access_denied"] {
            XCTAssertThrowsError(try request.resolve(URL(string:value)!))
        }
        XCTAssertThrowsError(try next.resolve(URL(string:next.redirect+b+"&client_id=other")!))
        XCTAssertThrowsError(try PlanLogin.identity(token:"bad.token.value",client:"test",nonce:nil,keys:Data()))
    }

    func testHintIsOnlyOnTheReturningDynamicAccountBrowserURL() throws {
        let fresh = try PlanLogin(port: 40000, hostID: "device", registered: nil)
        let returning = try PlanLogin(port: 40001, hostID: "device", registered: "issued")
        let mobile = try XCTUnwrap(PlanHTTPSClient.configured(mobileInfo))
        let migration = try PlanLogin(https: mobile, hostID: "device", registered: "issued")
        let hint = "synthetic.id.hint&client_id=other#fragment"
        XCTAssertEqual(fresh.authorizationURL(idTokenHint: hint), fresh.url)
        XCTAssertEqual(migration.authorizationURL(idTokenHint: hint), migration.url)
        XCTAssertEqual(returning.authorizationURL(idTokenHint: nil), returning.url)
        XCTAssertEqual(returning.authorizationURL(idTokenHint: ""), returning.url)

        let browser = returning.authorizationURL(idTokenHint: hint)
        let parts = try XCTUnwrap(URLComponents(url: browser, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "https")
        XCTAssertEqual(parts.host, "auth.openai.com")
        XCTAssertEqual(parts.path, "/api/accounts/authorize")
        XCTAssertNil(parts.fragment)
        let items = try XCTUnwrap(parts.queryItems)
        XCTAssertEqual(items.filter { $0.name == "id_token_hint" }.map(\.value), [hint])
        XCTAssertEqual(items.filter { $0.name == "client_id" }.map(\.value), ["issued"])
        XCTAssertEqual(items.filter { $0.name == "redirect_uri" }.map(\.value), [returning.redirect])
        XCTAssertFalse(items.contains { ["agent_name_hint","access_token","refresh_token","login_hint"].contains($0.name) })
        XCTAssertFalse(returning.url.absoluteString.contains("id_token_hint"))
        XCTAssertFalse(returning.redirect.contains("hint"))
        XCTAssertFalse(browser.absoluteString.contains(returning.verifier))
        let callback = URL(string: returning.redirect + "?code=fixture&state=" + returning.state)!
        XCTAssertEqual(try returning.resolve(callback).client, "issued")
        XCTAssertThrowsError(try fresh.resolve(callback))
    }

    private let mobileInfo = [
        "ClientID": "kat-public-test", "RedirectURI": "https://login.example.org/kat/auth/callback"
    ]

    func testPlanHTTPSConfigurationNeverFallsBackWhenPresent() throws {
        XCTAssertNil(try PlanHTTPSClient.configured(nil))
        for bad: Any in ["", [:] as [String:String], ["ClientID":"kat"], ["RedirectURI":"https://login.example.org/return"],
                         mobileInfo.merging(["Extra":"unrecognized"]) { _, b in b }] {
            XCTAssertThrowsError(try PlanHTTPSClient.configured(bad)) { XCTAssertEqual($0 as? PlanFailure, .denied) }
        }
        for id in ["", "one two", PlanLogin.dynamic, "$(UNSET)", "a\nb"] {
            var info = mobileInfo
            info["ClientID"] = id
            XCTAssertThrowsError(try PlanHTTPSClient.configured(info))
        }
        for uri in [
            "http://login.example.org/return", "https://127.0.0.1/return", "https://localhost/return",
            "https://user@login.example.org/return", "https://login.example.org:443/return",
            "https://login.example.org/return?q=x", "https://login.example.org/return#foo",
            "https://login.example.org/", "https://login.example.org/a/../return",
            "https://login.example.org//return", "https://login.example.org/a%2Fb",
            "https://[::1]/return", "kat://login.example.org/return"
        ] {
            var info = mobileInfo
            info["RedirectURI"] = uri
            XCTAssertThrowsError(try PlanHTTPSClient.configured(info), uri)
        }
    }

    func testHTTPSRegistrationBindsPlanAndCallback() throws {
        let client = try XCTUnwrap(PlanHTTPSClient.configured(mobileInfo))
        XCTAssertEqual(client.host, "login.example.org")
        XCTAssertEqual(client.path, "/kat/auth/callback")
        let login = try PlanLogin(https: client, hostID: "device", registered: nil)
        let fields = try XCTUnwrap(URLComponents(url: login.url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(login.url.scheme, "https")
        XCTAssertEqual(login.url.host, "auth.openai.com")
        XCTAssertEqual(query["client_id"], mobileInfo["ClientID"])
        XCTAssertNil(query["agent_name_hint"])
        XCTAssertEqual(query["redirect_uri"], mobileInfo["RedirectURI"])
        XCTAssertEqual(query["redirect_uri"], login.redirect)
        XCTAssertEqual(query["state"], login.state)
        XCTAssertEqual(query["nonce"], login.nonce)
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertFalse(login.url.absoluteString.contains(login.verifier))
        XCTAssertEqual(query["resource"], PlanLogin.resource)
        XCTAssertTrue(try XCTUnwrap(query["scope"]).split(separator: " ").contains("chatgpt.tokens.use.direct"))
        let response = "?state=\(login.state)&code=fixture"
        XCTAssertEqual(try login.resolve(URL(string: login.redirect + response)!).client, mobileInfo["ClientID"])
        for wrong in ["http://login.example.org/kat/auth/callback", "http://127.0.0.1:51860/auth/callback",
                      "https://example.org/kat/auth/callback",
                      login.redirect + "/", login.redirect + "more", login.redirect + "?x=1"] {
            XCTAssertThrowsError(try login.resolve(URL(string: wrong + response)!))
        }
        for extra in ["&client_id=unrelated", "&error=access_denied", "#fragment", "&code=second", "&state=extra"] {
            XCTAssertThrowsError(try login.resolve(URL(string: login.redirect + response + extra)!))
        }
    }

    func testNewHTTPSLoginDoesNotReuseDynamicClientOrPreviousResponse() throws {
        let client = try XCTUnwrap(PlanHTTPSClient.configured(mobileInfo))
        let first = try PlanLogin(https: client, hostID: "device", registered: "legacy")
        let second = try PlanLogin(https: client, hostID: "device", registered: client.id)
        XCTAssertEqual(first.registered, "legacy")
        XCTAssertFalse(first.url.absoluteString.contains("legacy"))
        let reply = URL(string: first.redirect + "?code=fixture&state=" + first.state)!
        XCTAssertEqual(try first.resolve(reply).client, client.id)
        XCTAssertThrowsError(try second.resolve(reply))
        XCTAssertNotEqual(first.verifier, second.verifier)
        XCTAssertNotEqual(first.nonce, second.nonce)
        XCTAssertThrowsError(try PlanLogin(port: 0, hostID: "device", registered: nil))
        XCTAssertEqual(try PlanLogin(port: 12345, hostID: "device", registered: nil).redirect,
                       "http://127.0.0.1:12345/auth/callback")
    }

    func testModelSelectionAndImageInput() throws {
        let catalog = Data(#"{"models":[{"slug":"hidden","visibility":"hide"},{"slug":"text","visibility":"list","input_modalities":["text"]},{"slug":"both","visibility":"list","input_modalities":["text","image"]}]}"#.utf8)
        XCTAssertEqual(try PlanWire.chooseModel(catalog, image:false),"text")
        XCTAssertEqual(try PlanWire.chooseModel(catalog, image:true),"both")
        XCTAssertThrowsError(try PlanWire.chooseModel(Data(#"{"models":[]}"#.utf8), image:true))
        let wire = try PlanWire.request(.jpeg(Data([1,2,3])),source:nil,target:.english,model:"both")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with:wire) as? [String:Any])
        XCTAssertEqual(json["store"] as? Bool,false)
        XCTAssertEqual(json["stream"] as? Bool,true)
        XCTAssertEqual(Set(json.keys), ["input","instructions","stream","model","store"])
        let user = try XCTUnwrap((json["input"] as? [[String:Any]])?.first)
        let parts = try XCTUnwrap(user["content"] as? [[String:String]])
        XCTAssertEqual(parts.count,1)
        let prompt = try XCTUnwrap(json["instructions"] as? String)
        XCTAssertTrue(prompt.contains("each block independently"))
        XCTAssertTrue(prompt.contains("every block into English (en)"))
        XCTAssertEqual(parts.first?["type"],"input_image")
        XCTAssertEqual(parts.first?["image_url"],"data:image/jpeg;base64,AQID")
    }

    func testOnlineParagraphResponseRestoresSourceSeparators() throws {
        let input = PlanInput.text("甲\n\n乙\r\n丙")
        let data = try PlanWire.request(input, source: nil, target: .russian, model: "test")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertTrue((json["instructions"] as? String)?.contains("all 3 nonempty source paragraphs") == true)
        let body = #"{"language":"zh","blocks":[{"translation":"Первый"},{"translation":"Второй"},{"translation":"Третий"}]}"#
        let result = try PlanWire.result(stream(body), input: input, source: nil)
        XCTAssertEqual(result.blocks.count, 1)
        XCTAssertEqual(result.translated, "Первый\n\nВторой\nТретий")
        let flattened = #"{"language":"zh","blocks":[{"translation":"Первый Второй Третий"}]}"#
        XCTAssertThrowsError(try PlanWire.result(stream(flattened), input: input, source: nil))
        let formatted = #"{"language":"zh","blocks":[{"translation":"Первый\nВторой\nТретий"}]}"#
        XCTAssertEqual(try PlanWire.result(stream(formatted), input: input, source: nil).translated, result.translated)
    }

    func testChineseOnlineParagraphAliasesAndUnambiguousStructure() throws {
        let source = ["公共图书馆开放通知", "2026年12月22日", "周一开放。", "请携带证件。", "儿童免费。", "谢谢。"].joined(separator: "\n\n")
        let expected = ["Уведомление библиотеки", "22 декабря 2026 года", "Открыто в понедельник.", "Возьмите документы.", "Для детей бесплатно.", "Спасибо."].joined(separator: "\n\n")
        let input = PlanInput.text(source)
        for effort: String? in [nil, "low"] {
            let wire = try PlanWire.request(input, source: nil, target: .russian, model: "test", reasoningEffort: effort)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String:Any])
            let prompt = try XCTUnwrap(json["instructions"] as? String)
            XCTAssertTrue(prompt.contains("Return exactly 6 translation blocks"))
            XCTAssertFalse(prompt.contains("exactly one block"))
            XCTAssertTrue(prompt.contains("Use zh as the source language code"))
            let messages = try XCTUnwrap(json["input"] as? [[String:Any]])
            let content = try XCTUnwrap(messages.first?["content"] as? [[String:String]])
            XCTAssertEqual(content.first?["text"], source)
        }
        func response(_ code: String, _ parts: [String]) throws -> Data {
            let body = try JSONSerialization.data(withJSONObject: ["language":code, "blocks":parts.map { ["translation":$0] }])
            return try stream(String(decoding:body,as:UTF8.self))
        }
        let parts = try XCTUnwrap(ParagraphTranslation(expected)).parts
        for code in ["zh", "zh-CN", "zh-Hans", "zh-Hant", "zh-TW", "ZH-SG"] {
            let result = try PlanWire.result(response(code, parts), input: input, source: nil)
            XCTAssertEqual(result.language,.chinese)
            XCTAssertEqual(result.translated,expected)
        }
        XCTAssertThrowsError(try PlanWire.result(response("zh-unknown", parts),input:input,source:nil))
        XCTAssertThrowsError(try PlanWire.result(response("zh-CN", Array(parts.dropLast())),input:input,source:nil))
        let long = (1...257).map { "第\($0)行" }.joined(separator:"\n")
        let big = try XCTUnwrap(JSONSerialization.jsonObject(with:PlanWire.request(.text(long),source:nil,target:.russian,model:"test")) as? [String:Any])
        let bigPrompt = try XCTUnwrap(big["instructions"] as? String)
        XCTAssertTrue(bigPrompt.contains("Return exactly one block containing 257"))
        XCTAssertFalse(bigPrompt.contains("Return exactly 257 translation blocks"))
    }

    func testCompleteOnly() throws {
        let body = #"{"language":"en","blocks":[{"translation":"Привет"}]}"#
        let input = PlanInput.text("Hi")
        let value = try PlanWire.result(stream(body), input:input, source:nil)
        XCTAssertEqual(value.original, "Hi")
        XCTAssertEqual(value.translated,"Привет")
        XCTAssertEqual(value.language,.english)
        XCTAssertThrowsError(try PlanWire.result(stream(body,status:"incomplete"),input:input,source:nil))
        XCTAssertThrowsError(try PlanWire.result(Data(#"data: {"type":"response.output_text.delta","delta":"Hi"}"#.utf8), input:input,source:nil))
        XCTAssertThrowsError(try PlanWire.result(stream(body),input:.jpeg(Data()),source:nil))
        XCTAssertThrowsError(try PlanWire.result(stream(body) + stream(body),input:input,source:nil))
    }

    func testVoiceModelMustBeVisibleAndSupportLowEffortAndText() throws {
        func catalog(visible: Bool = true, text: Bool = true, low: Bool = true) throws -> Data {
            let first: [String:Any] = ["slug":"normal", "input_modalities":["text","image"], "visibility":"list"]
            let voice: [String:Any] = ["slug":"gpt-6-luna", "visibility":visible ? "list" : "hide",
                                       "input_modalities":text ? ["text"] : ["image"],
                                       "supported_reasoning_levels":[["effort": low ? "low" : "medium"]]]
            return try JSONSerialization.data(withJSONObject: ["models":[first,voice]])
        }
        let source = PlanInput.transcript("Please stand here.")
        let allowed = try catalog()
        let fast = try PlanWire.select(source, source: .english, target: .russian, catalog: allowed)
        XCTAssertEqual(fast.model, "gpt-6-luna")
        guard case .transcript = fast.input else { return XCTFail("Expected spoken translation") }
        let request = try PlanWire.request(fast.input, source: .english, target: .russian, model: fast.model)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: request) as? [String:Any])
        XCTAssertEqual((object["reasoning"] as? [String:String])?["effort"], "low")
        for data in [try catalog(visible:false), try catalog(text:false), try catalog(low:false)] {
            let selection = try PlanWire.select(source, source:.english, target:.russian, catalog:data)
            XCTAssertEqual(selection.model, "normal")
            guard case .text = selection.input else { return XCTFail("Missing structured response fallback") }
        }
        for item: PlanInput in [.text("Hi"), .transcript(String(repeating:"a", count:161)), .jpeg(Data([1]))] {
            XCTAssertEqual(try PlanWire.select(item, source:.english, target:.russian, catalog:allowed).model, "normal")
        }
        XCTAssertEqual(try PlanWire.select(source, source:.english, target:.japanese, catalog:allowed).model, "normal")
        XCTAssertEqual(try PlanWire.select(.transcript(String(repeating:"я", count:160)), source:.russian,
                                           target:.english, catalog:allowed).model, "gpt-6-luna")
        let old = Data(#"{"models":[{"slug":"normal","visibility":"list"},{"slug":"gpt-6-luna","visibility":"list","input_modalities":["text"],"supported_reasoning_levels":["low"]}]}"#.utf8)
        XCTAssertEqual(try PlanWire.select(source, source:.english, target:.russian, catalog:old).model, "normal")
    }

    func testOptInFastLongTextAndFirstTextTimingEvents() throws {
        let catalog = Data(#"{"models":[{"slug":"normal","visibility":"list","input_modalities":["text","image"]},{"slug":"gpt-6-luna","visibility":"list","input_modalities":["text"],"supported_reasoning_levels":[{"effort":"low"}]}]}"#.utf8)
        let input = PlanInput.text("甲\n\n乙")
        let normal = try PlanWire.select(input, source: .chinese, target: .russian, catalog: catalog)
        XCTAssertEqual(normal.model,"normal"); XCTAssertNil(normal.reasoningEffort)
        let faster = try PlanWire.select(input, source: .chinese, target: .russian, catalog: catalog, fastText:true)
        XCTAssertEqual(faster.model,"gpt-6-luna"); XCTAssertEqual(faster.reasoningEffort,"low")
        let body = try PlanWire.request(faster.input, source:.chinese,target:.russian,model:faster.model,reasoningEffort:faster.reasoningEffort)
        let request = try XCTUnwrap(try JSONSerialization.jsonObject(with:body) as? [String:Any])
        XCTAssertEqual((request["reasoning"] as? [String:String])?["effort"],"low")
        XCTAssertTrue((request["instructions"] as? String)?.contains("all 2 nonempty source paragraphs") == true)
        let image = try PlanWire.select(.jpeg(Data([1])),source:.english,target:.russian,catalog:catalog,fastText:true)
        XCTAssertEqual(image.model,"normal"); XCTAssertNil(image.reasoningEffort)
        let onlyDefault = Data(#"{"models":[{"slug":"normal","visibility":"list","supported_reasoning_levels":[{"effort":"low"}]}]}"#.utf8)
        let same = try PlanWire.select(input,source:.chinese,target:.russian,catalog:onlyDefault,fastText:true)
        XCTAssertEqual(same.model,"normal"); XCTAssertEqual(same.reasoningEffort,"low")
        let unsupported = Data(#"{"models":[{"slug":"normal","visibility":"list"}]}"#.utf8)
        XCTAssertNil(try PlanWire.select(input,source:.chinese,target:.russian,catalog:unsupported,fastText:true).reasoningEffort)
        XCTAssertTrue(PlanWire.isTextDelta(#"data: {"type":"response.output_text.delta","delta":"a"}"#))
        XCTAssertFalse(PlanWire.isTextDelta(#"data: {"type":"response.reasoning_text.delta","delta":"a"}"#))
        XCTAssertFalse(PlanWire.isTextDelta(#"data: {"type":"response.output_text.delta","delta":""}"#))
        XCTAssertFalse(PlanWire.isTextDelta("data: [DONE]"))
    }

    func testCompletionLineIsOnlyDiagnosticAndLateErrorStillFails() throws {
        let good = try stream(#"{"language":"en","blocks":[{"translation":"Привет"}]}"#)
        let lines = String(decoding: good, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        let marker = try XCTUnwrap(lines.first(where: PlanWire.isCompletionLine))
        XCTAssertFalse(PlanWire.isCompletionLine("event: response.completed"))
        XCTAssertFalse(PlanWire.isCompletionLine(#"data: {"type":"response.completed","response":{"status":"incomplete","output":[]}}"#))
        XCTAssertFalse(PlanWire.isCompletionLine(#"data: {"type":"response.output_text.delta","delta":"response.completed"}"#))
        XCTAssertFalse(PlanWire.isCompletionLine(#"data: {"type":"response.completed","response":{"status":"completed"}}"#))
        XCTAssertFalse(PlanWire.isCompletionLine("data: response.completed"))
        XCTAssertEqual(try PlanWire.result(good,input:.text("Hello"),source:.english).translated,"Привет")
        let tail = marker + "\n" + #"data: {"type":"response.failed"}"# + "\n"
        XCTAssertThrowsError(try PlanWire.result(Data(tail.utf8),input:.text("Hello"),source:.english))
        let duplicate = marker + "\n" + marker + "\n"
        XCTAssertThrowsError(try PlanWire.result(Data(duplicate.utf8),input:.text("Hello"),source:.english))
    }

    func testSpokenTextNeedsOnlyTheTranslation() throws {
        let original = "Please bring two clean towels to room 407."
        let input = PlanInput.transcript(original)
        let request = try PlanWire.request(input, source: .english, target: .russian, model: "test")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: request) as? [String:Any])
        let instructions = try XCTUnwrap(json["instructions"] as? String)
        XCTAssertTrue(instructions.contains("Russian"))
        XCTAssertFalse(instructions.contains("JSON"))
        XCTAssertFalse(instructions.contains(original))
        XCTAssertEqual(json["store"] as? Bool, false)
        XCTAssertEqual(json["stream"] as? Bool, true)
        let messages = try XCTUnwrap(json["input"] as? [[String:Any]])
        XCTAssertEqual(messages.count, 1)
        let parts = try XCTUnwrap(messages.first?["content"] as? [[String:String]])
        XCTAssertEqual(parts, [["type": "input_text", "text": original]])
        let answer = "Принесите два чистых полотенца в номер 407."
        let result = try PlanWire.result(stream(answer), input: input, source: .english)
        XCTAssertEqual(result.language, .english)
        XCTAssertEqual(result.original, original)
        XCTAssertEqual(result.translated, answer)
        XCTAssertThrowsError(try PlanWire.request(input, source: nil, target: .russian, model: "test"))
        XCTAssertThrowsError(try PlanWire.request(.transcript("  "), source: .english, target: .russian, model: "test"))
        XCTAssertThrowsError(try PlanWire.result(stream(answer), input: .text(original), source: .english))
        XCTAssertThrowsError(try PlanWire.result(stream(answer), input: input, source: nil))
    }

    func testTranscriptStillRequiresACompleteResponse() throws {
        let input = PlanInput.transcript("One ticket")
        let done = try stream("Один билет")
        let partial = Data(#"data: {"type":"response.output_text.delta","delta":"Один"}"#.utf8)
        let refused = Data(#"data: {"type":"response.refusal.done"}"#.utf8)
        let limit = Data(#"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#.utf8)
        for data in [partial, try stream("Один", status:"incomplete"), try stream(" "), done + done] {
            XCTAssertThrowsError(try PlanWire.result(data, input: input, source: .english))
        }
        XCTAssertThrowsError(try PlanWire.result(refused, input: input, source: .english)) {
            XCTAssertEqual($0 as? PlanFailure, .refused)
        }
        XCTAssertThrowsError(try PlanWire.result(partial + Data([10]) + limit, input: input, source: .english)) {
            XCTAssertEqual($0 as? PlanFailure, .limit)
        }
    }

    func testPairedTextAsksOnceAndChecksSourceAndTarget() throws {
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        for (text, from, to) in [("Где вокзал?", "ru", "en"), ("Where is the station?", "en", "ru")] {
            let input = PlanInput.pairedText(text, pair)
            XCTAssertFalse(input.image)
            let data = try PlanWire.request(input, source: nil, target: .english, model: "test")
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
            let prompt = try XCTUnwrap(request["instructions"] as? String)
            XCTAssertTrue(prompt.contains("from ru to en or from en to ru"))
            XCTAssertFalse(prompt.contains(text))
            XCTAssertEqual((request["input"] as? [Any])?.count, 1)
            XCTAssertEqual(request["store"] as? Bool, false)
            let body = #"{"language":"\#(from)","target":"\#(to)","blocks":[{"translation":"OK"}]}"#
            let answer = try PlanWire.result(stream(body), input: input, source: nil)
            XCTAssertEqual(answer.language.rawValue, from)
            XCTAssertEqual(answer.blocks.first?.original, text)
            for invalid in [body.replacingOccurrences(of: to, with: from), body.replacingOccurrences(of: from, with: "fr"),
                            #"{"language":"und","target":"und","blocks":[]}"#] {
                XCTAssertThrowsError(try PlanWire.result(stream(invalid), input: input, source: nil)) { error in
                    guard case PipelineError.textNeedsLanguage = error else { return XCTFail("\(error)") }
                }
            }
        }
    }

    func testPairImageValidatesBothLanguages() throws {
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        let input = PlanInput.pairedJPEG(Data([1, 2]), pair)
        XCTAssertTrue(input.image)
        let wire = try PlanWire.request(input, source: nil, target: .english, model: "test")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String:Any])
        let instructions = try XCTUnwrap(object["instructions"] as? String)
        XCTAssertTrue(instructions.contains("from ru to en or from en to ru"))
        XCTAssertFalse(instructions.contains("already in the target"))
        let body = #"{"language":"en","target":"ru","blocks":[{"original":"Sign","translation":"Знак","box":[0.05,0.2,0.7,0.4]}]}"#
        XCTAssertEqual(try PlanWire.result(stream(body), input: input, source: nil).language, .english)
        for invalid in [body.replacingOccurrences(of: "ru", with: "en"), body.replacingOccurrences(of: "en", with: "fr"),
                        body.replacingOccurrences(of: "target", with: "other")] {
            XCTAssertThrowsError(try PlanWire.result(stream(invalid), input: input, source: nil))
        }
    }

    func testBoxBounds() throws {
        let body = #"{"language":"en","blocks":[{"original":"Sign","translation":"Знак","box":[0.05,0.2,0.7,0.4]}]}"#
        let input = PlanInput.jpeg(Data([0]))
        let value = try PlanWire.result(stream(body),input:input,source:nil)
        XCTAssertEqual(try XCTUnwrap(value.blocks.first).box.height,0.4,accuracy:0.000001)
        XCTAssertThrowsError(try PlanWire.result(stream(body.replacingOccurrences(of:"0.7",with:"0.99")),input:input,source:nil))
    }

    @MainActor func testOfflineAndFallback() async throws {
        let local = PlanRouter { _,_,_ in XCTFail("offline request"); throw PlanFailure.network }
        let result = try await local.run(.text("Hi"),source:nil,target:.russian)
        XCTAssertNil(result)
        for status in [401,403,408,429,503] {
            let router = PlanRouter(access:.automatic) { _,_,_ in throw PlanFailure.status(status) }
            let fallback = try await router.run(.jpeg(Data([0])),source:nil,target:.russian)
            XCTAssertNil(fallback)
            XCTAssertNotNil(router.notice)
            router.select(.online)
            do { _ = try await router.run(.text("text"),source:nil,target:.english); XCTFail("network required") }
            catch { XCTAssertEqual(error as? PlanFailure, PlanFailure.status(status)) }
        }
        let refused = PlanRouter(access:.automatic) { _,_,_ in throw PlanFailure.refused }
        do { _ = try await refused.run(.text("text"),source:nil,target:.english); XCTFail("refusal must stop") }
        catch { XCTAssertEqual(error as? PlanFailure,.refused) }
    }

    @MainActor func testCatalogPreparationStopsWithLimitAndModeChange() async throws {
        let router = PlanRouter(access: .online) { _,_,_ in throw PlanFailure.limit }
        let plan = try XCTUnwrap(MicrophoneTranslation(router: router))
        XCTAssertTrue(plan.mayPrepare)
        do {
            _ = try await plan.translate("Привет", from: .russian, to: .english)
            XCTFail("Expected limit")
        } catch { XCTAssertEqual(error as? PlanFailure, .limit) }
        XCTAssertFalse(plan.mayPrepare)
        router.select(.offline)
        router.select(.online)
        XCTAssertFalse(plan.mayPrepare)
        XCTAssertTrue(try XCTUnwrap(MicrophoneTranslation(router: router)).mayPrepare)
    }

    @MainActor func testRecoveryActionMatchesFailureAndClearsAfterSelection() async throws {
        for failure in [PlanFailure.signedOut, .limit, .noPermission, .network] {
            let router = PlanRouter(access: .online) { _,_,_ in throw failure }
            do {
                _ = try await router.run(.text("test"), source: .english, target: .russian)
                XCTFail("Expected failure")
            } catch { XCTAssertEqual(error as? PlanFailure, failure) }
            XCTAssertEqual(router.needsSignIn, failure == .signedOut)
            XCTAssertEqual(router.needsRetry, failure == .limit || failure == .noPermission)
            router.select(.online)
            XCTAssertFalse(router.needsSignIn)
            XCTAssertFalse(router.needsRetry)
            XCTAssertNil(router.notice)
        }
    }

    @MainActor func testChangeCancelsRequest() async {
        let start = expectation(description:"started")
        let router = PlanRouter(access:.automatic) { _,_,_ in
            start.fulfill()
            try await Task.sleep(for:.seconds(5))
            throw PlanFailure.network
        }
        let task = Task { try await router.run(.text("Hi"),source:nil,target:.russian) }
        await fulfillment(of:[start],timeout:1)
        router.select(.offline)
        do { _ = try await task.value; XCTFail("stale result") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(router.notice)
    }
}
