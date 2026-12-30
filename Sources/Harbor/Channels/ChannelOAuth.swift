import AppKit
import CryptoKit
import Foundation
import Network

enum ChannelOAuthError: Error, LocalizedError {
    case missingClientId(String)
    case cancelled
    case listenFailed
    case token(String)

    var errorDescription: String? {
        switch self {
        case .missingClientId(let name): "Add a \(name) client id before signing in. Harbor does not invent one."
        case .cancelled: "Sign-in was cancelled."
        case .listenFailed: "Could not open a local callback port for sign-in."
        case .token(let message): message
        }
    }
}

enum ChannelOAuth {
    static func signInGmail() async throws {
        let clientId = ChannelSecrets.gmailClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientId.isEmpty else { throw ChannelOAuthError.missingClientId("Google") }
        let tokens = try await authorize(
            clientId: clientId,
            authorizeURL: "https://accounts.google.com/o/oauth2/v2/auth",
            tokenURL: "https://oauth2.googleapis.com/token",
            scopes: "https://www.googleapis.com/auth/gmail.readonly",
            extraAuthorize: ["access_type": "offline", "prompt": "consent"]
        )
        if let refresh = tokens.refresh {
            ChannelSecrets.save(refresh, account: ChannelSecrets.gmailRefresh)
        }
        ChannelSecrets.save(tokens.access, account: ChannelSecrets.gmailAccess)
    }

    static func signInMicrosoft() async throws {
        let clientId = ChannelSecrets.microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientId.isEmpty else { throw ChannelOAuthError.missingClientId("Microsoft") }
        let scopes = [
            "offline_access",
            "User.Read",
            "Mail.Read",
            "Chat.Read",
            "ChannelMessage.Read.All",
            "Team.ReadBasic.All",
            "Channel.ReadBasic.All",
        ].joined(separator: " ")
        let tokens = try await authorize(
            clientId: clientId,
            authorizeURL: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
            tokenURL: "https://login.microsoftonline.com/common/oauth2/v2.0/token",
            scopes: scopes,
            extraAuthorize: ["prompt": "select_account"]
        )
        if let refresh = tokens.refresh {
            ChannelSecrets.save(refresh, account: ChannelSecrets.teamsRefresh)
        }
        ChannelSecrets.save(tokens.access, account: ChannelSecrets.teamsAccess)
    }

    /// `force` skips the stored access token, which Google expires after an hour.
    static func refreshGmailAccess(force: Bool = false) async throws -> String {
        if !force, let access = ChannelSecrets.token(ChannelSecrets.gmailAccess) {
            return access
        }
        guard let refresh = ChannelSecrets.token(ChannelSecrets.gmailRefresh) else {
            throw ChannelOAuthError.token("Gmail is not signed in.")
        }
        let clientId = ChannelSecrets.gmailClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientId.isEmpty else { throw ChannelOAuthError.missingClientId("Google") }
        let json = try await ChannelHTTP.postForm(
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            fields: [
                "client_id": clientId,
                "refresh_token": refresh,
                "grant_type": "refresh_token",
            ]
        )
        guard let dict = ChannelHTTP.dictionary(json), let access = dict["access_token"] as? String else {
            throw ChannelOAuthError.token("Gmail token refresh failed.")
        }
        ChannelSecrets.save(access, account: ChannelSecrets.gmailAccess)
        return access
    }

    static func refreshMicrosoftAccess() async throws -> String {
        guard let refresh = ChannelSecrets.token(ChannelSecrets.teamsRefresh) else {
            if let access = ChannelSecrets.token(ChannelSecrets.teamsAccess) { return access }
            throw ChannelOAuthError.token("Microsoft is not signed in.")
        }
        let clientId = ChannelSecrets.microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientId.isEmpty else {
            if let access = ChannelSecrets.token(ChannelSecrets.teamsAccess) { return access }
            throw ChannelOAuthError.missingClientId("Microsoft")
        }
        let json = try await ChannelHTTP.postForm(
            url: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
            fields: [
                "client_id": clientId,
                "refresh_token": refresh,
                "grant_type": "refresh_token",
                "scope": "offline_access User.Read Mail.Read Chat.Read ChannelMessage.Read.All Team.ReadBasic.All Channel.ReadBasic.All",
            ]
        )
        guard let dict = ChannelHTTP.dictionary(json), let access = dict["access_token"] as? String else {
            throw ChannelOAuthError.token("Microsoft token refresh failed.")
        }
        ChannelSecrets.save(access, account: ChannelSecrets.teamsAccess)
        if let next = dict["refresh_token"] as? String {
            ChannelSecrets.save(next, account: ChannelSecrets.teamsRefresh)
        }
        return access
    }

    private struct Tokens {
        var access: String
        var refresh: String?
    }

    private static func authorize(
        clientId: String,
        authorizeURL: String,
        tokenURL: String,
        scopes: String,
        extraAuthorize: [String: String]
    ) async throws -> Tokens {
        let verifier = randomURLSafe(64)
        let challenge = sha256URL(verifier)
        let server = try LoopbackServer()
        defer { server.stop() }
        let redirect = "http://127.0.0.1:\(server.port)/callback"
        var components = URLComponents(string: authorizeURL)!
        var items = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        for (key, value) in extraAuthorize {
            items.append(URLQueryItem(name: key, value: value))
        }
        components.queryItems = items
        guard let url = components.url else { throw ChannelOAuthError.token("Could not build the sign-in URL.") }
        _ = await MainActor.run {
            NSWorkspace.shared.open(url)
        }
        let code = try await server.waitForCode()
        let json = try await ChannelHTTP.postForm(
            url: URL(string: tokenURL)!,
            fields: [
                "client_id": clientId,
                "code": code,
                "code_verifier": verifier,
                "grant_type": "authorization_code",
                "redirect_uri": redirect,
            ]
        )
        guard let dict = ChannelHTTP.dictionary(json), let access = dict["access_token"] as? String else {
            let message = (ChannelHTTP.dictionary(json)?["error_description"] as? String) ?? "Token exchange failed."
            throw ChannelOAuthError.token(message)
        }
        return Tokens(access: access, refresh: dict["refresh_token"] as? String)
    }

    private static func randomURLSafe(_ length: Int) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    private static func sha256URL(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class ConnectionTarget: @unchecked Sendable {
    weak var server: LoopbackServer?
}

private final class LoopbackServer: @unchecked Sendable {
    let port: UInt16
    private let listener: NWListener
    private var continuation: CheckedContinuation<String, Error>?
    private let lock = NSLock()

    init() throws {
        // Only this Mac may answer the sign-in.
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        let settled = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: settled.signal()
            default: break
            }
        }
        // The handler must be set before start, or the listener fails.
        let target = ConnectionTarget()
        listener.newConnectionHandler = { target.server?.handle($0) }
        listener.start(queue: .global(qos: .userInitiated))
        guard settled.wait(timeout: .now() + 2) == .success,
              case .ready = listener.state,
              let nwPort = listener.port, nwPort.rawValue != 0
        else {
            listener.cancel()
            throw ChannelOAuthError.listenFailed
        }
        self.port = nwPort.rawValue
        target.server = self
    }

    func waitForCode() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            // Closing the browser tab sends nothing back.
            DispatchQueue.global().asyncAfter(deadline: .now() + 300) { [weak self] in
                self?.takeContinuation()?.resume(throwing: ChannelOAuthError.cancelled)
            }
        }
    }

    func stop() {
        listener.cancel()
    }

    private func takeContinuation() -> CheckedContinuation<String, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let pending = continuation
        continuation = nil
        return pending
    }

    fileprivate func handle(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let code = Self.queryValue(request, name: "code")
            let body = code == nil
                ? "Harbor could not read the sign-in callback."
                : "Harbor is signed in. You can close this tab."
            let response = """
            HTTP/1.1 200 OK\r
            Content-Type: text/plain; charset=utf-8\r
            Connection: close\r
            Content-Length: \(body.utf8.count)\r
            \r
            \(body)
            """
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
            // Preconnects and favicon requests carry neither; keep waiting for the callback.
            if let code {
                self.takeContinuation()?.resume(returning: code)
            } else if Self.queryValue(request, name: "error") != nil {
                self.takeContinuation()?.resume(throwing: ChannelOAuthError.cancelled)
            }
        }
    }

    private static func queryValue(_ request: String, name: String) -> String? {
        guard let line = request.split(separator: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let url = URL(string: "http://127.0.0.1\(parts[1])"),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        return items.first(where: { $0.name == name })?.value
    }
}
