import Foundation
import Security
import CryptoKit

/// Opt-in configuration for a registered public client approved for ChatGPT plan use.
/// Only the signed app's configuration can select this route. A partial configuration
/// is an error, never a request to try the loopback transport.
public struct PlanHTTPSClient: Sendable {
    public static let infoKey = "KatChatGPTPlanOAuth"
    public let id: String
    public let host: String
    public let path: String
    public var redirect: String { "https://" + host + path }

    public static func configured(_ setting: Any?) throws -> Self? {
        guard let setting else { return nil }
        guard let values = setting as? [String: String], values.count == 2,
              let id = values["ClientID"], id != PlanLogin.dynamic,
              (1...256).contains(id.utf8.count),
              let uri = values["RedirectURI"], uri.utf8.count <= 2048,
              let parts = URLComponents(string: uri), let host = parts.host, host.utf8.count <= 253,
              uri == "https://" + host + parts.path else { throw PlanFailure.denied }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let path = parts.path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        let dns = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard id.unicodeScalars.allSatisfy(allowed.contains),
              labels.count > 1, let suffix = labels.last, suffix.contains(where: { $0.isLetter }),
              labels.allSatisfy({ (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-"
                  && $0.unicodeScalars.allSatisfy(dns.contains) }),
              parts.path.hasPrefix("/"), !path.isEmpty,
              path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy(allowed.contains) })
        else { throw PlanFailure.denied }
        return Self(id: id, host: host, path: parts.path)
    }
}

public struct PlanLogin: Sendable {
    public static let auth = "https://auth.openai.com"
    public static let resource = "https://api.openai.com/v1"
    public static let dynamic = "dynamic_agent_client"
    public let state: String
    public let nonce: String
    public let verifier: String
    public let redirect: String
    /// Previous registration, checked again before saving a validated result.
    public let registered: String?
    public let https: PlanHTTPSClient?
    public let url: URL

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw PlanFailure.denied }
        return Data(bytes).base64url
    }
    public init(port: UInt16, hostID: String, registered: String?) throws {
        guard port != 0 else { throw PlanFailure.denied }
        try self.init(redirect: "http://127.0.0.1:\(port)/auth/callback", https: nil,
                      hostID: hostID, registered: registered)
    }

    public init(https client: PlanHTTPSClient, hostID: String, registered: String?) throws {
        try self.init(redirect: client.redirect, https: client, hostID: hostID, registered: registered)
    }

    private init(redirect: String, https: PlanHTTPSClient?, hostID: String, registered: String?) throws {
        guard !hostID.isEmpty, registered != Self.dynamic else { throw PlanFailure.denied }
        state = try Self.random(); nonce = try Self.random(); verifier = try Self.random()
        self.registered = registered
        self.redirect = redirect
        self.https = https
        var params = ["client_id":https?.id ?? registered ?? Self.dynamic, "ext_agent_host_id":hostID, "response_type":"code",
                      "redirect_uri":redirect, "scope":"openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
                      "resource":Self.resource, "state":state, "nonce":nonce, "code_challenge_method":"S256",
                      "code_challenge":Data(SHA256.hash(data: Data(verifier.utf8))).base64url]
        if https == nil && registered == nil { params["agent_name_hint"] = "Kat translator" }
        guard let link = URL(string: Self.auth + "/api/accounts/authorize?" + Self.form(params)) else { throw PlanFailure.denied }
        url = link
    }

    /// Build the browser URL only when presenting it. The pending login, callback
    /// and token exchange never need a copy of the previous ID token.
    public func authorizationURL(idTokenHint: String?) -> URL {
        guard https == nil, registered?.isEmpty == false,
              let hint = idTokenHint, !hint.isEmpty else { return url }
        return URL(string: url.absoluteString + "&" + Self.form(["id_token_hint": hint])) ?? url
    }

    public static func form(_ params: [String:String]) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return params.sorted { $0.key < $1.key }.map {
            $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator:"&")
    }
    public func resolve(_ callback: URL) throws -> (code: String, client: String) {
        guard callback.absoluteString.hasPrefix(redirect + "?"), callback.fragment == nil,
              let items = URLComponents(url:callback, resolvingAgainstBaseURL:false)?.queryItems else { throw PlanFailure.denied }
        var values = [String:String]()
        for item in items {
            guard values[item.name] == nil else { throw PlanFailure.denied }
            values[item.name] = item.value ?? ""
        }
        let expected = https?.id ?? registered
        guard values["state"] == state, values["error"] == nil, let code = values["code"], !code.isEmpty,
              let client = values["client_id"] ?? expected, !client.isEmpty, client != Self.dynamic, client.count <= 256,
              expected == nil || expected == client else { throw PlanFailure.denied }
        return (code, client)
    }

    /// Only confirmed expiry or revocation should discard a renewable session.
    public static func refreshError(status: Int, data: Data) -> PlanFailure {
        guard status == 400 || status == 401 else { return PlanFailure.status(status) }
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any]
        let code = (payload?["error"] as? [String:Any])?["code"] as? String
            ?? payload?["error"] as? String ?? payload?["code"] as? String
        switch code {
        case "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
             "refresh_token_invalidated", "refresh_token_reused":
            return .signedOut
        case "invalid_client": return .noPermission
        default: return .network
        }
    }

    /// Check the provider's RS256 signature before using any claims.
    public static func identity(token: String, client: String, nonce: String?, keys: Data, now: Date = Date()) throws -> String {
        struct Header: Decodable { let kid, alg: String }
        struct KeySet: Decodable {
            struct Key: Decodable { let kty: String; let kid, n, e, alg, use: String? }
            let keys: [Key]
        }
        let parts = token.split(separator:".", omittingEmptySubsequences:false).map(String.init)
        guard parts.count == 3, let first = Data.urlDecoded(parts[0]), let payload = Data.urlDecoded(parts[1]),
              let signature = Data.urlDecoded(parts[2]),
              let header = try? JSONDecoder().decode(Header.self, from:first), header.alg == "RS256",
              let set = try? JSONDecoder().decode(KeySet.self, from:keys),
              let jwk = set.keys.first(where: { $0.kid == header.kid && $0.kty == "RSA" && ($0.alg == nil || $0.alg == "RS256") && ($0.use == nil || $0.use == "sig") }),
              let n = Data.urlDecoded(jwk.n ?? ""), (256...1024).contains(n.count),
              let e = Data.urlDecoded(jwk.e ?? ""), (1...8).contains(e.count) else { throw PlanFailure.invalid }
        func tlv(_ tag: UInt8, _ body: Data) -> Data {
            var out = Data([tag])
            let count = body.count
            if count < 128 { out.append(UInt8(count)) }
            else if count < 256 { out.append(contentsOf:[0x81, UInt8(count)]) }
            else { out.append(contentsOf:[0x82, UInt8(count >> 8), UInt8(count & 255)]) }
            out.append(body); return out
        }
        func integer(_ value: Data) -> Data {
            tlv(2, (value.first ?? 0) >= 128 ? Data([0]) + value : value)
        }
        let attrs = [kSecAttrKeyType:kSecAttrKeyTypeRSA, kSecAttrKeyClass:kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(tlv(48, integer(n) + integer(e)) as CFData, attrs, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0]+"."+parts[1]).utf8) as CFData, signature as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with:payload) as? [String:Any],
              claims["iss"] as? String == auth, let sub = claims["sub"] as? String, !sub.isEmpty,
              let exp = claims["exp"] as? Double, exp > now.timeIntervalSince1970,
              (claims["nbf"] as? Double ?? 0) <= now.timeIntervalSince1970 + 60,
              nonce == nil || claims["nonce"] as? String == nonce else { throw PlanFailure.invalid }
        let audience = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard audience.contains(client), (audience.count == 1 || claims["azp"] as? String == client),
              (claims["azp"] as? String ?? client) == client else { throw PlanFailure.invalid }
        return sub
    }
}

private extension Data {
    var base64url: String {
        base64EncodedString().replacingOccurrences(of:"+", with:"-").replacingOccurrences(of:"/", with:"_").replacingOccurrences(of:"=", with:"")
    }
    static func urlDecoded(_ s: String) -> Data? {
        let v = s.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        return Data(base64Encoded: v + String(repeating:"=", count:(4-v.count%4)%4))
    }
}
