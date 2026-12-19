import Foundation

/// One OnSite channel that OnDeck has joined.
struct OnSiteChannel: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var announcementsOnly: Bool
    /// False in an announcements-only channel until an OnSite admin makes OnDeck a Channel Poster.
    var canPost: Bool
}

struct OnSiteError: LocalizedError {
    var message: String
    /// OnSite no longer recognizes OnDeck's sign-in (for example, it was removed in OnSite's People list).
    var signedOut = false
    init(_ message: String, signedOut: Bool = false) {
        self.message = message
        self.signedOut = signedOut
    }
    var errorDescription: String? { message }
}

/// Talks to OnSite, the church's on-campus messenger (formerly Capital West Messenger).
/// OnDeck joins like a phone, under the name "OnDeck", and keeps the sign-in token it gets back
/// in keys.json. A post in a channel sends everyone in that channel a push notification.
struct OnSiteClient {
    static let memberName = "OnDeck"

    var serverURL: String
    var token: String

    struct Me: Decodable {
        var id: String
        var name: String
        var channels: [OnSiteChannel]
    }

    private struct JoinBody: Encodable {
        var name: String
        var password: String?
        var invite: String?
    }
    private struct JoinReply: Decodable {
        var token: String?
        var me: Me
    }
    private struct PostBody: Encodable { var text: String }
    private struct ErrorReply: Decodable { var error: String }

    /// A channel invite: the code, and the server address if a full link was pasted.
    struct Invite {
        var code: String
        var server: String?
    }

    /// Accepts a full invite link (https://…/?join=CODE) or just the code.
    static func parseInvite(_ text: String) -> Invite? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let comps = URLComponents(string: t),
           let code = comps.queryItems?.first(where: { $0.name == "join" })?.value, !code.isEmpty {
            var server: String?
            if let scheme = comps.scheme, let host = comps.host {
                server = "\(scheme)://\(host)" + (comps.port.map { ":\($0)" } ?? "")
            }
            return Invite(code: code, server: server)
        }
        let isCode = t.count >= 8 && t.count <= 64
            && t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return isCode ? Invite(code: t, server: nil) : nil
    }

    /// "onsite.example.org/" → "https://onsite.example.org"
    static func normalizedServer(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        let lower = s.lowercased()
        if !s.isEmpty, !lower.hasPrefix("http://"), !lower.hasPrefix("https://") { s = "https://" + s }
        return s
    }

    /// Joins a channel as "OnDeck" with an invite code or a channel password.
    /// Returns the sign-in token (the existing one when OnDeck is already signed in).
    func join(invite: String?, password: String?) async throws -> (token: String, me: Me) {
        let body = JoinBody(name: Self.memberName, password: password, invite: invite)
        let data = try await request("POST", "api/join", body: body, authorized: !token.isEmpty)
        let reply: JoinReply
        do { reply = try JSONDecoder().decode(JoinReply.self, from: data) }
        catch { throw OnSiteError("OnSite sent a reply OnDeck doesn't understand. Check the address in Settings → OnSite.") }
        let newToken = reply.token ?? token
        guard !newToken.isEmpty else { throw OnSiteError("OnSite didn't return a sign-in. Try joining again.") }
        return (newToken, reply.me)
    }

    /// Who OnDeck is in OnSite, and the channels it has joined.
    func me() async throws -> Me {
        let data = try await request("GET", "api/me", body: Optional<PostBody>.none, authorized: true)
        do { return try JSONDecoder().decode(Me.self, from: data) }
        catch { throw OnSiteError("OnSite sent a reply OnDeck doesn't understand. Check the address in Settings → OnSite.") }
    }

    /// Posts a message in one channel. OnSite sends everyone in the channel a notification.
    func post(_ text: String, to channelID: String) async throws {
        let id = channelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? channelID
        _ = try await request("POST", "api/channels/\(id)/messages", body: PostBody(text: text), authorized: true)
    }

    private func request<Body: Encodable>(_ method: String, _ path: String, body: Body?, authorized: Bool) async throws -> Data {
        let base = Self.normalizedServer(serverURL)
        guard !base.isEmpty, let url = URL(string: base + "/" + path) else {
            throw OnSiteError("Enter OnSite's address in Settings → OnSite.")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if authorized {
            guard !token.isEmpty else {
                throw OnSiteError("OnDeck isn't signed in to OnSite. Join a channel in Settings → OnSite.", signedOut: true)
            }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: req)
        } catch let error as URLError {
            throw OnSiteError(Self.describe(error, host: url.host ?? base))
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw OnSiteError("OnSite sent an unexpected reply.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 {
                throw OnSiteError("OnSite doesn't recognize OnDeck anymore (it may have been removed). Join a channel again in Settings → OnSite.", signedOut: true)
            }
            let message = (try? JSONDecoder().decode(ErrorReply.self, from: data))?.error
            throw OnSiteError(message ?? "OnSite answered with error \(http.statusCode).")
        }
        return data
    }

    static func describe(_ error: URLError, host: String) -> String {
        switch error.code {
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .secureConnectionFailed:
            return "This Mac doesn't trust OnSite's certificate. In OnSite, use Set Up Phone Access to get a trusted certificate, or install OnSite's CA certificate on this Mac."
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .timedOut,
             .networkConnectionLost, .notConnectedToInternet:
            return "Can't reach OnSite at \(host). This Mac must be on the church network, and the OnSite server must be running."
        default:
            return error.localizedDescription
        }
    }
}
