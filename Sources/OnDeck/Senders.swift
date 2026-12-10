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

// MARK: - Messages app on this Mac

/// Sends through the Messages app with AppleScript. macOS asks once for permission to control Messages.
/// - iMessage: reaches Apple devices only.
/// - SMS: regular texts relayed by an iPhone signed in to the same Apple account with
///   Text Message Forwarding turned on for this Mac. Reaches iPhone and Android.
struct MessagesSender: MessageSender {
    var method: SendMethod

    var name: String { method.shortLabel }

    /// AppleScript constant for the Messages account to send from.
    private var serviceType: String { method == .sms ? "SMS" : "iMessage" }

    func send(_ body: String, to phone: String) async throws {
        let script = [
            "on run argv",
            "set targetPhone to item 1 of argv",
            "set messageText to item 2 of argv",
            "tell application \"Messages\"",
            "set targetService to 1st account whose service type = \(serviceType)",
            "set targetBuddy to participant targetPhone of targetService",
            "send messageText to targetBuddy",
            "end tell",
            "end run"
        ]
        var args: [String] = []
        for line in script { args += ["-e", line] }
        args += [phone, body]
        do {
            try await Self.runOsascript(args)
        } catch let error as SendError where method == .sms && Self.isMissingAccount(error.message) {
            throw SendError(message: Self.noForwardingMessage)
        }
    }

    /// Checks that Messages can be scripted (and triggers the permission prompt if needed).
    /// For text messages, also checks that a linked iPhone is relaying texts to this Mac.
    static func checkAccess(for method: SendMethod) async -> String? {
        do {
            try await runOsascript(["-e", "tell application \"Messages\" to get name"])
        } catch {
            return error.localizedDescription
        }
        guard method == .sms else { return nil }
        do {
            try await runOsascript(["-e", "tell application \"Messages\" to get id of 1st account whose service type = SMS"])
            return nil
        } catch {
            return noForwardingMessage
        }
    }

    private static let noForwardingMessage =
        "Messages on this Mac can't send text messages yet. On the iPhone: Settings → Apps → Messages → Text Message Forwarding, and turn on this Mac."

    private static func isMissingAccount(_ text: String) -> Bool {
        text.contains("-1719") || text.contains("-1728") || text.lowercased().contains("can’t get account")
            || text.lowercased().contains("can't get account")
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
