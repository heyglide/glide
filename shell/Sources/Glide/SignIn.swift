import AppKit
import CryptoKit
import Network
import Security

/// Browser sign-in for ChatGPT (plan usage) and OpenRouter (creates a key). OAuth with PKCE and a loopback callback.
/// Claude has no such flow: Anthropic doesn't let other apps use a Claude subscription, so it takes an API key.
enum SignIn {
    struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

    // MARK: ChatGPT — https://developers.openai.com/siwc/token-sharing-open-source/sign-in

    struct ChatGPTSession { let json: String, clientID: String }

    /// `clientID` is the one OpenAI issued on an earlier sign-in, or empty to register.
    static func chatGPT(hostID: String, clientID saved: String) async throws -> ChatGPTSession {
        let resource = "https://api.openai.com/v1", nonce = random(), pkce = PKCE()
        var query = [
            "client_id": saved.isEmpty ? "dynamic_agent_client" : saved, "ext_agent_host_id": hostID,
            "response_type": "code", "resource": resource, "nonce": nonce,
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
        ]
        if saved.isEmpty { query["agent_name_hint"] = "Glide" }
        let back = try await authorize("https://auth.openai.com/api/accounts/authorize", query, pkce, host: "127.0.0.1", path: "/auth/callback", redirectKey: "redirect_uri")
        let client = back.query["client_id"] ?? saved
        guard !client.isEmpty, client != "dynamic_agent_client", saved.isEmpty || client == saved else { throw Failure("ChatGPT didn’t finish the registration. Try again.") }

        let reply = try await post("https://auth.openai.com/api/accounts/oauth/token", form: [
            "grant_type": "authorization_code", "client_id": client, "code": back.code, "code_verifier": pkce.verifier,
            "redirect_uri": back.redirect, "resource": resource,
        ])
        guard let access = reply["access_token"] as? String, let refresh = reply["refresh_token"] as? String, let id = reply["id_token"] as? String else {
            throw Failure("ChatGPT didn’t return a session. Try again.")
        }
        let jwks = try await JSONSerialization.jsonObject(with: URLSession.shared.data(from: URL(string: "https://auth.openai.com/.well-known/jwks.json")!).0) as? [String: Any] ?? [:]
        let claims = try verify(idToken: id, jwks: jwks, audience: client, nonce: nonce)
        let scope = reply["scope"] as? String ?? ""
        guard scope.split(separator: " ").contains("chatgpt.tokens.use.direct") else {
            throw Failure("Glide needs permission to use your ChatGPT plan. Sign in again and allow it, or pick another option.")
        }
        let session: [String: Any] = [
            "access_token": access, "refresh_token": refresh, "id_token": id, "client_id": client, "scope": scope,
            "subject": claims["sub"] as? String ?? "", "email": claims["email"] as? String ?? "",
            "expires_at": Int(Date().timeIntervalSince1970) + (reply["expires_in"] as? Int ?? 3600),
        ]
        return ChatGPTSession(json: String(decoding: try JSONSerialization.data(withJSONObject: session), as: UTF8.self), clientID: client)
    }

    // MARK: OpenRouter — https://openrouter.ai/docs/guides/overview/auth/oauth

    static func openRouter() async throws -> String {
        let pkce = PKCE()
        let back = try await authorize("https://openrouter.ai/auth", ["key_label": "Glide"], pkce, host: "localhost", path: "/callback", redirectKey: "callback_url")
        var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["code": back.code, "code_verifier": pkce.verifier, "code_challenge_method": "S256"])
        guard let key = try await send(req)["key"] as? String else { throw Failure("OpenRouter didn’t return a key. Try again.") }
        return key
    }

    // MARK: Shared OAuth steps

    struct PKCE {
        let verifier = SignIn.random()
        var challenge: String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    }

    private static func authorize(_ url: String, _ query: [String: String], _ pkce: PKCE, host: String, path: String, redirectKey: String) async throws -> (code: String, redirect: String, query: [String: String]) {
        let state = random()
        let server = try Loopback(path: path, state: state)
        defer { server.stop() }
        let redirect = "http://\(host):\(try await server.start())\(path)"
        var all = query
        all["state"] = state
        all["code_challenge"] = pkce.challenge
        all["code_challenge_method"] = "S256"
        all[redirectKey] = redirect
        let page = URL(string: "\(url)?\(encode(all))")!
        await MainActor.run { _ = NSWorkspace.shared.open(page) }
        let back = try await server.callback()
        if let e = back["error"] { throw Failure(e == "access_denied" ? "Sign-in was cancelled." : "Sign-in failed: \(back["error_description"] ?? e)") }
        guard let code = back["code"] else { throw Failure("Sign-in didn’t return a code. Try again.") }
        return (code, redirect, back)
    }

    private static func post(_ url: String, form: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(encode(form).utf8)
        return try await send(req)
    }

    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        var req = request
        req.httpMethod = "POST"
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure("Sign-in failed (\(status)). Try again.") }
        return v
    }

    static func random() -> String { base64url(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ s: some StringProtocol) -> Data? {
        let b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: b + String(repeating: "=", count: (4 - b.count % 4) % 4))
    }

    static func encode(_ q: [String: String]) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return q.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&")
    }

    // MARK: ID token

    /// Checks the RS256 signature, issuer, audience, expiry and nonce. Returns the claims.
    static func verify(idToken: String, jwks: [String: Any], audience: String, nonce: String, now: Date = .now) throws -> [String: Any] {
        let bad = Failure("ChatGPT’s sign-in couldn’t be verified. Try again.")
        let p = idToken.split(separator: ".", omittingEmptySubsequences: false)
        func object(_ s: Substring) -> [String: Any]? { decode(s).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        guard p.count == 3, let header = object(p[0]), let claims = object(p[1]), let signature = decode(p[2]),
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
              let jwk = (jwks["keys"] as? [[String: Any]])?.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              let n = (jwk["n"] as? String).flatMap({ decode($0) }), let e = (jwk["e"] as? String).flatMap({ decode($0) }),
              let key = SecKeyCreateWithData(der(0x30, integer(n) + integer(e)) as CFData,
                                             [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data("\(p[0]).\(p[1])".utf8) as CFData, signature as CFData, nil)
        else { throw bad }
        let aud = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard claims["iss"] as? String == "https://auth.openai.com", aud.contains(audience), claims["nonce"] as? String == nonce,
              let exp = claims["exp"] as? Double, exp > now.timeIntervalSince1970, claims["sub"] is String else { throw bad }
        return claims
    }

    /// DER integers are signed and minimal: a zero byte goes first only when the top bit is set.
    private static func integer(_ d: Data) -> Data { der(0x02, (d.first ?? 0) >= 0x80 ? Data([0]) + d : d) }

    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        var length = Data()
        if body.count < 128 { length.append(UInt8(body.count)) } else {
            let bytes = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0.drop { $0 == 0 }) }
            length = Data([0x80 | UInt8(bytes.count)]) + bytes
        }
        return Data([tag]) + length + body
    }
}

/// One-shot HTTP listener on 127.0.0.1 that waits for the browser to come back.
final class Loopback: @unchecked Sendable { // all state is touched on `queue`
    private let queue = DispatchQueue(label: "app.glide.signin")
    private let listener: NWListener
    private let path: String, state: String
    private var ready: CheckedContinuation<UInt16, Error>?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    init(path: String, state: String) throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        (self.path, self.state) = (path, state)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { c in
            queue.async { [self] in
                ready = c
                listener.stateUpdateHandler = { [self] s in
                    switch s {
                    case .ready: ready?.resume(returning: listener.port?.rawValue ?? 0); ready = nil
                    case .failed(let e): ready?.resume(throwing: e); ready = nil
                    default: break
                    }
                }
                listener.newConnectionHandler = { [self] in receive($0, Data()) }
                listener.start(queue: queue)
            }
        }
    }

    /// The callback's query. Ends on task cancellation, or after five minutes.
    func callback() async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + 300) { [weak self] in self?.finish(.failure(SignIn.Failure("Sign-in timed out. Try again."))) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.async { [self] in if let result { c.resume(with: result) } else { waiting = c } }
            }
        } onCancel: { queue.async { [self] in finish(.failure(CancellationError())) } }
    }

    func stop() { queue.asyncAfter(deadline: .now() + 1) { [listener] in listener.cancel() } } // lets the last page finish sending

    private func finish(_ r: Result<[String: String], Error>) {
        guard result == nil else { return }
        result = r
        waiting?.resume(with: r)
        waiting = nil
    }

    private func receive(_ c: NWConnection, _ soFar: Data) {
        if soFar.isEmpty { c.start(queue: queue) }
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [self] data, _, done, error in
            let all = soFar + (data ?? Data())
            guard let end = all.range(of: Data("\r\n".utf8)) else {
                if error != nil || done || all.count > 32768 || all.isEmpty { c.cancel() } else { receive(c, all) }
                return
            }
            let query = Self.query(requestLine: String(decoding: all[..<end.lowerBound], as: UTF8.self), path: path)
            // Anything without our state is not our callback: ignore it and keep waiting.
            let ours = query?["state"] == state
            let text = !ours ? "Not found" : query?["error"] == nil ? "You’re connected. You can close this tab and go back to Glide." : "Sign-in didn’t finish. Go back to Glide to try again."
            let html = "<!doctype html><meta charset=utf-8><meta name=color-scheme content='light dark'><title>Glide</title><body style='font:20px -apple-system;display:grid;place-items:center;height:90vh;text-align:center'><p>\(text)</p>"
            let head = "HTTP/1.1 \(ours ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
            c.send(content: Data((head + html).utf8), completion: .contentProcessed { _ in c.cancel() })
            if ours, let query { finish(.success(query)) }
        }
    }

    static func query(requestLine: String, path: String) -> [String: String]? {
        let parts = requestLine.split(separator: " ")
        // `+` means a space in a query, which URLComponents leaves alone.
        guard parts.count == 3, parts[0] == "GET", let u = URLComponents(string: parts[1].replacingOccurrences(of: "+", with: "%20")), u.path == path else { return nil }
        return Dictionary((u.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }
}
