import Foundation

/// Anything that can deliver one text to one phone number.
protocol MessageSender {
    var name: String { get }
    func send(_ body: String, to phone: String) async throws
}

struct SendError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

// MARK: - iMessage (Messages app on this Mac)

/// Sends through the Messages app with AppleScript. macOS asks once for permission to control Messages.
/// Note: iMessage only reaches Apple devices. Android numbers need the SMS provider
/// (or an iPhone with Text Message Forwarding turned on for this Mac).
struct IMessageSender: MessageSender {
    let name = "iMessage"

    private static let script = [
        "on run argv",
        "set targetPhone to item 1 of argv",
        "set messageText to item 2 of argv",
        "tell application \"Messages\"",
        "set targetService to 1st account whose service type = iMessage",
        "set targetBuddy to participant targetPhone of targetService",
        "send messageText to targetBuddy",
        "end tell",
        "end run"
    ]

    func send(_ body: String, to phone: String) async throws {
        var args: [String] = []
        for line in Self.script { args += ["-e", line] }
        args += [phone, body]
        try await Self.runOsascript(args)
    }

    /// Checks that Messages can be scripted (and triggers the permission prompt if needed).
    static func checkAccess() async -> String? {
        do {
            try await runOsascript(["-e", "tell application \"Messages\" to get name"])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private static func runOsascript(_ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = arguments
            let errPipe = Pipe()
            process.standardError = errPipe
            process.standardOutput = Pipe()
            process.terminationHandler = { p in
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                if p.terminationStatus == 0 {
                    cont.resume()
                } else {
                    let text = String(data: errData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if text.contains("-1743") || text.lowercased().contains("not authorized") {
                        cont.resume(throwing: SendError(message: "On Deck isn't allowed to control Messages. Turn it on in System Settings → Privacy & Security → Automation."))
                    } else {
                        cont.resume(throwing: SendError(message: text.isEmpty ? "Messages couldn't send." : text))
                    }
                }
            }
            do {
                try process.run()
            } catch {
                cont.resume(throwing: error)
            }
        }
    }
}

// MARK: - SMS providers

struct TwilioSender: MessageSender {
    let name = "Twilio"
    var accountSID: String
    var authToken: String
    var from: String

    func send(_ body: String, to phone: String) async throws {
        guard !accountSID.isEmpty, !authToken.isEmpty else { throw SendError(message: "Add your Twilio Account SID and Auth Token in Settings.") }
        guard let fromNumber = PhoneNumber.e164(from) else { throw SendError(message: "Add the Twilio number to send from in Settings.") }
        let url = URL(string: "https://api.twilio.com/2010-04-01/Accounts/\(accountSID)/Messages.json")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Basic " + Data("\(accountSID):\(authToken)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncode(["To": phone, "From": fromNumber, "Body": body])
        try await HTTPSend.perform(request, provider: name)
    }
}

struct TelnyxSender: MessageSender {
    let name = "Telnyx"
    var apiKey: String
    var from: String

    func send(_ body: String, to phone: String) async throws {
        guard !apiKey.isEmpty else { throw SendError(message: "Add your Telnyx API key in Settings.") }
        guard let fromNumber = PhoneNumber.e164(from) else { throw SendError(message: "Add the Telnyx number to send from in Settings.") }
        var request = URLRequest(url: URL(string: "https://api.telnyx.com/v2/messages")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["from": fromNumber, "to": phone, "text": body])
        try await HTTPSend.perform(request, provider: name)
    }
}

struct PlivoSender: MessageSender {
    let name = "Plivo"
    var authID: String
    var authToken: String
    var from: String

    func send(_ body: String, to phone: String) async throws {
        guard !authID.isEmpty, !authToken.isEmpty else { throw SendError(message: "Add your Plivo Auth ID and Auth Token in Settings.") }
        guard let fromNumber = PhoneNumber.e164(from) else { throw SendError(message: "Add the Plivo number to send from in Settings.") }
        var request = URLRequest(url: URL(string: "https://api.plivo.com/v1/Account/\(authID)/Message/")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Basic " + Data("\(authID):\(authToken)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["src": fromNumber, "dst": phone, "text": body])
        try await HTTPSend.perform(request, provider: name)
    }
}

enum HTTPSend {
    static func perform(_ request: URLRequest, provider: String) async throws {
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = (json?["message"] as? String)
                ?? (json?["error"] as? String)
                ?? ((json?["errors"] as? [[String: Any]])?.first?["detail"] as? String)
                ?? "HTTP \(code)"
            throw SendError(message: "\(provider): \(detail)")
        }
    }
}

private func formEncode(_ fields: [String: String]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let body = fields.map { key, value in
        "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
    }.joined(separator: "&")
    return Data(body.utf8)
}
