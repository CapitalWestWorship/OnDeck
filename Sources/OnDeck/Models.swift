import Foundation

/// A recurring service window, e.g. "Sunday 9:00" active Sun 8:45–10:30.
/// Messages only go out while a window is live.
struct ServiceWindow: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// 1 = Sunday … 7 = Saturday (Calendar.weekday convention)
    var weekday: Int
    /// Minutes after midnight
    var startMinutes: Int
    var endMinutes: Int
    /// Set for a one-time service (e.g. Christmas Eve). nil = repeats every week on `weekday`.
    var date: Date? = nil
    /// Planning Center service type for this window. nil = the default from Settings.
    var serviceTypeID: String? = nil

    var isOneTime: Bool { date != nil }
}

/// One alert. Fired by a MIDI note from ProPresenter or by its Send button.
struct Cue: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var message: String
    /// Team names from Planning Center. Empty = everyone on the service.
    var teams: [String] = []
    /// MIDI note number (0–127) that fires this cue. nil = manual only.
    var midiNote: Int?
    /// MIDI channel 1–16. nil = any channel.
    var midiChannel: Int?
    /// Windows this cue is live in. Empty = every window.
    var windowIDs: [UUID] = []
    var isEnabled = true
    /// How this cue goes out: iMessage or SMS to the Planning Center teams, or a post in OnSite channels.
    var destination: Destination = .iMessage
    /// OnSite channels to post in (ids from OnSite). Used when destination is OnSite.
    var onSiteChannelIDs: [String] = []
    /// Set while decoding a cue saved before cues had their own destination (not saved).
    var needsDestination = false

    enum CodingKeys: String, CodingKey {
        case id, name, message, teams, midiNote, midiChannel, windowIDs, isEnabled
        case destination, onSiteChannelIDs
    }
}

/// Where a cue or custom message goes. Chosen on each cue and in the message bar.
enum Destination: String, Codable, CaseIterable, Identifiable {
    /// iMessage from this Mac to the Planning Center teams. Apple devices only.
    case iMessage
    /// Text messages relayed by the linked iPhone to the Planning Center teams. Reaches everyone.
    case sms
    /// One post in each chosen OnSite channel. Doesn't use Planning Center teams.
    case onSite
    var id: String { rawValue }
    var label: String {
        switch self {
        case .iMessage: return "iMessage"
        case .sms: return "SMS"
        case .onSite: return "OnSite"
        }
    }
    var symbol: String {
        switch self {
        case .iMessage: return "message"
        case .sms: return "iphone"
        case .onSite: return "bubble.left.and.bubble.right"
        }
    }
    /// The Messages app method, or nil for OnSite.
    var sendMethod: SendMethod? {
        switch self {
        case .iMessage: return .iMessage
        case .sms: return .sms
        case .onSite: return nil
        }
    }
}

extension Cue {
    // Tolerant decoding: cues saved by older versions don't have the OnSite settings,
    // and a cue that fails to decode must never wipe the cue list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Cue(name: "", message: "")
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Untitled cue"
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
        teams = (try? c.decode([String].self, forKey: .teams)) ?? d.teams
        midiNote = try? c.decodeIfPresent(Int.self, forKey: .midiNote)
        midiChannel = try? c.decodeIfPresent(Int.self, forKey: .midiChannel)
        windowIDs = (try? c.decode([UUID].self, forKey: .windowIDs)) ?? d.windowIDs
        isEnabled = (try? c.decode(Bool.self, forKey: .isEnabled)) ?? d.isEnabled
        if let saved = try? c.decode(Destination.self, forKey: .destination) {
            destination = saved
        } else {
            // Older cue: AppConfig fills this in from the old app-wide Send via setting.
            destination = d.destination
            needsDestination = true
        }
        onSiteChannelIDs = (try? c.decode([String].self, forKey: .onSiteChannelIDs)) ?? d.onSiteChannelIDs
    }
}

/// How OnDeck sends through the Messages app on this Mac.
enum SendMethod: String, Codable, CaseIterable, Identifiable {
    /// iMessage from the Mac's Apple account. Reaches Apple devices only.
    case iMessage
    /// Regular text messages, relayed by an iPhone on the same Apple account
    /// (Text Message Forwarding). Reaches iPhone and Android.
    case sms
    var id: String { rawValue }
    var label: String {
        switch self {
        case .iMessage: return "iMessage (Apple devices only)"
        case .sms: return "Text messages through a linked iPhone (everyone)"
        }
    }
    var shortLabel: String {
        switch self {
        case .iMessage: return "iMessage"
        case .sms: return "Text (iPhone)"
        }
    }
}

/// Everything the app remembers between launches, except API keys (those are in keys.json, see Store.swift).
struct AppConfig: Codable {
    var cues: [Cue] = AppConfig.starterCues
    var windows: [ServiceWindow] = AppConfig.starterWindows
    /// Which Messages method Settings → Sending checks and tests. (Before v0.3.0 this was the
    /// app-wide Send via setting; now each cue picks its own destination.)
    var sendMethod: SendMethod = .iMessage
    var pcoServiceTypeID: String = ""
    var pcoServiceTypeName: String = ""
    /// Also listen to other MIDI sources on this Mac, besides OnDeck's own "OnDeck" port.
    var midiListenToOtherSources: Bool = false
    /// When listening to other sources: nil = every source, otherwise just this one.
    var midiSourceName: String?
    var quickPhrases: [String] = [
        "Running about 5 minutes long.",
        "Extra song — stay where you are for now.",
        "Come up to the stage now."
    ]
    /// Teams seen in Planning Center, so cue editors can offer them offline.
    var knownTeams: [String] = ["Band", "Vocals", "Tech"]
    var testNumber: String = ""
    /// Text that Send test sends. Empty = AppModel.defaultTestMessage.
    var testMessage: String = ""
    /// OnSite (the on-campus messenger) server address. Its sign-in token is in keys.json.
    var onSiteServer: String = "https://capitalwestmessenger.worshiplinks.space"
    /// OnSite channels OnDeck has joined, remembered so cues can be edited while offline.
    var onSiteChannels: [OnSiteChannel] = []
    /// Demo mode uses a sample roster and never actually sends.
    var demoMode: Bool = true
    /// Fixed pause or a random pause for each text.
    var pacingMode: PacingMode = .fixed
    /// Fixed mode: pause between individual sends, in milliseconds.
    var sendSpacingMs: Int = 1000
    /// Random mode: each pause is picked between these (inclusive), in milliseconds.
    var randomSpacingMinMs: Int = 800
    var randomSpacingMaxMs: Int = 1200
    /// Which octave number note 60 (middle C) is called: 3 (Logic, Ableton) or 4 (others).
    var middleCOctave: Int = 3

    static let starterWindows: [ServiceWindow] = [
        ServiceWindow(name: "Sunday 9:00", weekday: 1, startMinutes: 8 * 60 + 30, endMinutes: 10 * 60 + 30),
        ServiceWindow(name: "Sunday 11:00", weekday: 1, startMinutes: 10 * 60 + 45, endMinutes: 12 * 60 + 45)
    ]

    static let starterCues: [Cue] = [
        Cue(name: "Heads up", message: "Sermon is wrapping up. Start heading toward the stage.", teams: ["Band", "Vocals"], midiNote: 60),
        Cue(name: "On deck", message: "Closing prayer. Be on deck now.", teams: ["Band", "Vocals"], midiNote: 61)
    ]

    init() {}

    // Tolerant decoding so new settings never wipe an existing config.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        cues = (try? c.decode([Cue].self, forKey: .cues)) ?? d.cues
        windows = (try? c.decode([ServiceWindow].self, forKey: .windows)) ?? d.windows
        sendMethod = (try? c.decode(SendMethod.self, forKey: .sendMethod)) ?? d.sendMethod
        // Cues saved before v0.3.0 keep sending the way the old app-wide setting did.
        for i in cues.indices where cues[i].needsDestination {
            cues[i].destination = sendMethod == .sms ? .sms : .iMessage
            cues[i].needsDestination = false
        }
        pcoServiceTypeID = (try? c.decode(String.self, forKey: .pcoServiceTypeID)) ?? d.pcoServiceTypeID
        pcoServiceTypeName = (try? c.decode(String.self, forKey: .pcoServiceTypeName)) ?? d.pcoServiceTypeName
        midiListenToOtherSources = (try? c.decode(Bool.self, forKey: .midiListenToOtherSources)) ?? d.midiListenToOtherSources
        midiSourceName = try? c.decode(String.self, forKey: .midiSourceName)
        quickPhrases = (try? c.decode([String].self, forKey: .quickPhrases)) ?? d.quickPhrases
        knownTeams = (try? c.decode([String].self, forKey: .knownTeams)) ?? d.knownTeams
        testNumber = (try? c.decode(String.self, forKey: .testNumber)) ?? d.testNumber
        testMessage = (try? c.decode(String.self, forKey: .testMessage)) ?? d.testMessage
        onSiteServer = (try? c.decode(String.self, forKey: .onSiteServer)) ?? d.onSiteServer
        onSiteChannels = (try? c.decode([OnSiteChannel].self, forKey: .onSiteChannels)) ?? d.onSiteChannels
        demoMode = (try? c.decode(Bool.self, forKey: .demoMode)) ?? d.demoMode
        pacingMode = (try? c.decode(PacingMode.self, forKey: .pacingMode)) ?? d.pacingMode
        sendSpacingMs = (try? c.decode(Int.self, forKey: .sendSpacingMs)) ?? d.sendSpacingMs
        // Configs saved before pacing modes existed still hold the old 400 ms default; move them to the new one.
        if !c.contains(.pacingMode) && sendSpacingMs == 400 { sendSpacingMs = d.sendSpacingMs }
        randomSpacingMinMs = (try? c.decode(Int.self, forKey: .randomSpacingMinMs)) ?? d.randomSpacingMinMs
        randomSpacingMaxMs = (try? c.decode(Int.self, forKey: .randomSpacingMaxMs)) ?? d.randomSpacingMaxMs
        middleCOctave = (try? c.decode(Int.self, forKey: .middleCOctave)) ?? d.middleCOctave
    }
}

extension AppConfig {
    /// The pause to wait after one text before sending the next, in milliseconds.
    /// Random mode picks a new value every time, so the gaps never repeat in a pattern.
    func nextSendSpacingMs() -> Int {
        switch pacingMode {
        case .fixed:
            return max(sendSpacingMs, 0)
        case .random:
            let low = max(min(randomSpacingMinMs, randomSpacingMaxMs), 0)
            let high = max(randomSpacingMinMs, randomSpacingMaxMs, 0)
            return Int.random(in: low...high)
        }
    }
}

enum PacingMode: String, Codable, CaseIterable, Identifiable {
    case fixed, random
    var id: String { rawValue }
    var label: String { self == .fixed ? "Same every time" : "Random range" }
}

enum ScheduleStatus: String, Codable {
    case confirmed, pending
    var label: String { self == .confirmed ? "Confirmed" : "Pending" }
}

struct RosterPerson: Identifiable, Hashable {
    var id: String
    var name: String
    var team: String
    var position: String
    var status: ScheduleStatus
    var phone: String?
}

/// Who is scheduled on the plan that matches one service window on one date.
struct Roster {
    var windowID: UUID
    var windowStart: Date
    var planTitle: String
    var people: [RosterPerson]
    var fetchedAt: Date

    var teams: [String] {
        var seen: [String] = []
        for p in people where !seen.contains(where: { $0.caseInsensitiveCompare(p.team) == .orderedSame }) {
            seen.append(p.team)
        }
        return seen
    }

    func people(inTeams teams: [String]) -> [RosterPerson] {
        if teams.isEmpty { return people }
        let wanted = Set(teams.map { $0.lowercased() })
        return people.filter { wanted.contains($0.team.lowercased()) }
    }
}

extension Array where Element == RosterPerson {
    /// One entry per person. Someone scheduled in two positions or on two teams counts once.
    func uniquePeople() -> [RosterPerson] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}

struct LogEntry: Codable, Identifiable {
    enum Kind: String, Codable { case sent, partial, failed, ignored, info, demo }
    var id = UUID()
    var date = Date()
    var kind: Kind
    var title: String
    var detail: String = ""
}
