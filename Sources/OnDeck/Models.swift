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
}

enum SendMethod: String, Codable, CaseIterable, Identifiable {
    case iMessage
    case sms
    var id: String { rawValue }
    var label: String {
        switch self {
        case .iMessage: return "iMessage"
        case .sms: return "Text messages (SMS provider)"
        }
    }
    var shortLabel: String {
        switch self {
        case .iMessage: return "iMessage"
        case .sms: return "SMS"
        }
    }
}

enum SMSProvider: String, Codable, CaseIterable, Identifiable {
    case twilio, telnyx, plivo
    var id: String { rawValue }
    var label: String {
        switch self {
        case .twilio: return "Twilio"
        case .telnyx: return "Telnyx"
        case .plivo: return "Plivo"
        }
    }
}

/// Everything the app remembers between launches, except API keys (those are in keys.json, see Store.swift).
struct AppConfig: Codable {
    var cues: [Cue] = AppConfig.starterCues
    var windows: [ServiceWindow] = AppConfig.starterWindows
    var sendMethod: SendMethod = .iMessage
    var smsProvider: SMSProvider = .twilio
    var smsFromNumber: String = ""
    var twilioAccountSID: String = ""
    var plivoAuthID: String = ""
    var pcoServiceTypeID: String = ""
    var pcoServiceTypeName: String = ""
    /// Also listen to other MIDI sources on this Mac, besides On Deck's own "On Deck" port.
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
    /// Demo mode uses a sample roster and never actually sends.
    var demoMode: Bool = true
    /// Pause between individual sends, in milliseconds.
    var sendSpacingMs: Int = 400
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
        smsProvider = (try? c.decode(SMSProvider.self, forKey: .smsProvider)) ?? d.smsProvider
        smsFromNumber = (try? c.decode(String.self, forKey: .smsFromNumber)) ?? d.smsFromNumber
        twilioAccountSID = (try? c.decode(String.self, forKey: .twilioAccountSID)) ?? d.twilioAccountSID
        plivoAuthID = (try? c.decode(String.self, forKey: .plivoAuthID)) ?? d.plivoAuthID
        pcoServiceTypeID = (try? c.decode(String.self, forKey: .pcoServiceTypeID)) ?? d.pcoServiceTypeID
        pcoServiceTypeName = (try? c.decode(String.self, forKey: .pcoServiceTypeName)) ?? d.pcoServiceTypeName
        midiListenToOtherSources = (try? c.decode(Bool.self, forKey: .midiListenToOtherSources)) ?? d.midiListenToOtherSources
        midiSourceName = try? c.decode(String.self, forKey: .midiSourceName)
        quickPhrases = (try? c.decode([String].self, forKey: .quickPhrases)) ?? d.quickPhrases
        knownTeams = (try? c.decode([String].self, forKey: .knownTeams)) ?? d.knownTeams
        testNumber = (try? c.decode(String.self, forKey: .testNumber)) ?? d.testNumber
        demoMode = (try? c.decode(Bool.self, forKey: .demoMode)) ?? d.demoMode
        sendSpacingMs = (try? c.decode(Int.self, forKey: .sendSpacingMs)) ?? d.sendSpacingMs
        middleCOctave = (try? c.decode(Int.self, forKey: .middleCOctave)) ?? d.middleCOctave
    }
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
