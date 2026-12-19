import Foundation
import SwiftUI

/// The engine: holds settings, watches the clock and MIDI, fetches the roster, and sends.
@MainActor
final class AppModel: ObservableObject {
    enum Trigger: Equatable {
        case midi(String)
        case manual
    }

    struct MIDIEvent: Equatable {
        var note: Int
        var channel: Int
        var source: String
        var date: Date
    }

    @Published var config: AppConfig {
        didSet {
            ConfigStore.save(config)
            if config.midiListenToOtherSources != oldValue.midiListenToOtherSources {
                midi.setListenToOtherSources(config.midiListenToOtherSources)
            }
        }
    }
    @Published private(set) var log: [LogEntry]
    @Published private(set) var roster: Roster?
    @Published private(set) var rosterError: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isSending = false
    @Published private(set) var now = Date()
    @Published var isPaused = false

    @Published private(set) var midiSources: [String] = []
    /// True when OnDeck's own "OnDeck" MIDI port is open for other apps to send to.
    @Published private(set) var midiPortOpen = false
    @Published private(set) var midiError: String?
    @Published private(set) var lastMIDI: MIDIEvent?
    @Published private(set) var firedAt: [UUID: Date] = [:]

    /// While set, the next MIDI note is captured for the cue editor instead of firing anything.
    @Published var isLearningMIDI = false
    @Published var learnedNote: MIDIParser.NoteOn?

    @Published var pcoConnected: Bool?
    @Published var senderReady: Bool?
    @Published var serviceTypes: [PlanningCenterClient.ServiceType] = []
    /// Result of the last OnSite sign-in or check, shown in Settings → OnSite.
    @Published var onSiteStatus: String?
    /// true = OnSite reachable and signed in, false = last attempt failed, nil = not checked.
    @Published var onSiteOK: Bool?

    // UI routing (menu bar commands open these)
    @Published var showSettings = false
    @Published var editingCueID: UUID?

    private let midi = MIDIListener()
    private var ticker: Timer?
    private var lastOccurrenceKey: String?

    init() {
        config = ConfigStore.loadConfig()
        log = ConfigStore.loadLog()

        midi.onNote = { [weak self] channel, note, velocity, source in
            Task { @MainActor in self?.handleNote(channel: channel, note: note, velocity: velocity, source: source) }
        }
        midi.onSourcesChanged = { [weak self] names in
            Task { @MainActor in self?.midiSources = names }
        }
        midiError = midi.start(listenToOtherSources: config.midiListenToOtherSources)
        midiPortOpen = midi.portIsOpen
        midiSources = midi.sourceNames()

        ticker = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        Task { await refreshRoster() }
    }

    // MARK: Clock

    var liveOccurrence: ServiceClock.Occurrence? { ServiceClock.live(config.windows, at: now) }
    var currentOccurrence: ServiceClock.Occurrence? { ServiceClock.current(config.windows, at: now) }

    private func tick() {
        now = Date()
        // Refetch when the live/next window changes, or every 10 minutes while a window is live.
        let key = currentOccurrence.map { "\($0.window.id)-\($0.start.timeIntervalSince1970)" }
        let stale = roster.map { Date().timeIntervalSince($0.fetchedAt) > 600 } ?? true
        if key != lastOccurrenceKey || (liveOccurrence != nil && stale && !isRefreshing) {
            lastOccurrenceKey = key
            Task { await refreshRoster() }
        }
    }

    func lampState(for cue: Cue) -> CueLamp.Phase {
        if let fired = firedAt[cue.id], now.timeIntervalSince(fired) < 8 { return .go }
        guard cue.isEnabled, !isPaused, let live = liveOccurrence,
              ServiceClock.cue(cue, appliesTo: live.window) else { return .off }
        return .standby
    }

    /// "Live until 10:30" / "Next Sun 9:00" / "No service windows"
    func windowSummary(for cue: Cue) -> String {
        let windows = cue.windowIDs.isEmpty ? config.windows : config.windows.filter { cue.windowIDs.contains($0.id) }
        guard !windows.isEmpty else { return "No service windows" }
        if let live = ServiceClock.live(windows, at: now) {
            return "Live until \(ServiceClock.timeString(live.end))"
        }
        if let next = ServiceClock.next(windows, after: now) {
            return "Next \(ServiceClock.relative(next.start, from: now))"
        }
        return "No upcoming window"
    }

    // MARK: Roster

    private var pcoClient: PlanningCenterClient {
        PlanningCenterClient(appID: Secrets.get(.pcoAppID), secret: Secrets.get(.pcoSecret))
    }

    func refreshRoster() async {
        now = Date()
        guard let occurrence = currentOccurrence else {
            roster = nil
            rosterError = config.windows.isEmpty ? "Add a service window in Settings." : nil
            return
        }
        if config.demoMode {
            roster = DemoRoster.make(for: occurrence)
            rosterError = nil
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let serviceType = occurrence.window.serviceTypeID.flatMap { $0.isEmpty ? nil : $0 } ?? config.pcoServiceTypeID
            let fresh = try await pcoClient.roster(serviceTypeID: serviceType, occurrence: occurrence)
            roster = fresh
            rosterError = nil
            pcoConnected = true
            rememberTeams(fresh.teams)
        } catch {
            rosterError = error.localizedDescription
            // "No plan found" still means the connection itself works.
            var reachedPCO = false
            if let pcoError = error as? PlanningCenterClient.PCOError, case .noPlan = pcoError {
                reachedPCO = true
            }
            pcoConnected = reachedPCO
            if roster?.windowID != occurrence.window.id || roster?.windowStart != occurrence.start {
                roster = nil
            }
        }
    }

    /// Roster for the live window, fetching it if what we have is for a different service.
    private func rosterForLive(_ live: ServiceClock.Occurrence) async -> Roster? {
        if let r = roster, r.windowID == live.window.id, r.windowStart == live.start { return r }
        await refreshRoster()
        if let r = roster, r.windowID == live.window.id, r.windowStart == live.start { return r }
        return nil
    }

    private func rememberTeams(_ teams: [String]) {
        var known = config.knownTeams
        for t in teams where !known.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
            known.append(t)
        }
        if known != config.knownTeams { config.knownTeams = known }
    }

    func loadServiceTypes() async {
        do {
            serviceTypes = try await pcoClient.serviceTypes()
            pcoConnected = true
        } catch {
            serviceTypes = []
            pcoConnected = false
            addLog(.failed, "Planning Center didn't connect", detail: error.localizedDescription)
        }
    }

    // MARK: MIDI

    /// "C3" style name for a note, using the octave numbering chosen in Settings → MIDI.
    func noteName(_ note: Int) -> String {
        MIDIParser.noteName(note, middleCOctave: config.middleCOctave)
    }

    private func handleNote(channel: Int, note: Int, velocity: Int, source: String) {
        lastMIDI = MIDIEvent(note: note, channel: channel, source: source, date: Date())
        if isLearningMIDI {
            learnedNote = MIDIParser.NoteOn(channel: channel, note: note, velocity: velocity)
            isLearningMIDI = false
            return
        }
        // Notes sent to the OnDeck port always count. Other sources only when turned on in Settings.
        if source != MIDIListener.portSourceLabel {
            guard config.midiListenToOtherSources else { return }
            if let only = config.midiSourceName, only != source { return }
        }
        let matches = config.cues.filter { cue in
            cue.midiNote == note && (cue.midiChannel == nil || cue.midiChannel == channel)
        }
        for cue in matches {
            Task { await fire(cue, trigger: .midi(source)) }
        }
    }

    // MARK: Sending

    func fire(_ cue: Cue, trigger: Trigger) async {
        now = Date()
        let via: String
        if case .midi(let source) = trigger { via = "MIDI note \(cue.midiNote ?? 0) from \(source)" } else { via = "Send button" }

        guard cue.isEnabled else {
            addLog(.ignored, "\(cue.name) is turned off", detail: via)
            return
        }
        if isPaused, trigger != .manual {
            addLog(.ignored, "\(cue.name) not sent: cues are paused", detail: via)
            return
        }
        guard let live = liveOccurrence, ServiceClock.cue(cue, appliesTo: live.window) else {
            addLog(.ignored, "\(cue.name) not sent: outside its service window", detail: via)
            return
        }
        if trigger != .manual, let last = firedAt[cue.id], Date().timeIntervalSince(last) < 20 {
            addLog(.ignored, "\(cue.name) not sent again: it went out \(Int(Date().timeIntervalSince(last))) seconds ago", detail: via)
            return
        }
        firedAt[cue.id] = Date()

        guard let method = cue.destination.sendMethod else {
            await postToOnSite(cue.message, channelIDs: cue.onSiteChannelIDs, title: cue.name, via: via)
            return
        }
        guard let roster = await rosterForLive(live) else {
            addLog(.failed, "\(cue.name) not sent: no roster for \(live.window.name)", detail: rosterError ?? "")
            return
        }
        let people = roster.people(inTeams: cue.teams).uniquePeople()
        await deliver(cue.message, to: people, method: method, title: cue.name, audience: Self.audience(cue.teams), via: via)
    }

    /// Custom message from the bar at the bottom. iMessage/SMS only reach people scheduled in the
    /// live window; OnSite gets one post in each chosen channel.
    func sendCustom(_ text: String, via destination: Destination, teams: [String], onSiteChannelIDs: [String]) async -> Bool {
        now = Date()
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        guard let live = liveOccurrence else {
            addLog(.ignored, "Custom message not sent: no service window is live")
            return false
        }
        guard let method = destination.sendMethod else {
            guard !onSiteChannelIDs.isEmpty else { return false }
            await postToOnSite(body, channelIDs: onSiteChannelIDs, title: "Custom message", via: "Message bar")
            return true
        }
        guard !teams.isEmpty else { return false }
        guard let roster = await rosterForLive(live) else {
            addLog(.failed, "Custom message not sent: no roster for \(live.window.name)", detail: rosterError ?? "")
            return false
        }
        await deliver(body, to: roster.people(inTeams: teams).uniquePeople(), method: method, title: "Custom message", audience: Self.audience(teams), via: "Message bar")
        return true
    }

    /// Who a cue would reach right now (empty when its window isn't live).
    func recipients(for cue: Cue) -> [RosterPerson] {
        guard let live = liveOccurrence, ServiceClock.cue(cue, appliesTo: live.window),
              let r = roster, r.windowID == live.window.id, r.windowStart == live.start else { return [] }
        return r.people(inTeams: cue.teams).uniquePeople()
    }

    /// Teams scheduled on the live service, for the message bar's checklist.
    var liveTeams: [String] {
        guard let live = liveOccurrence, let r = roster, r.windowID == live.window.id, r.windowStart == live.start else { return [] }
        return r.teams
    }

    func recipients(forTeams teams: [String]) -> [RosterPerson] {
        guard let live = liveOccurrence, let r = roster, r.windowID == live.window.id, !teams.isEmpty else { return [] }
        return r.people(inTeams: teams).uniquePeople()
    }

    func sendTest() async {
        guard let number = PhoneNumber.e164(config.testNumber) else {
            addLog(.failed, "Test not sent", detail: "Enter your own mobile number for tests in Settings → Sending.")
            return
        }
        isSending = true
        defer { isSending = false }
        do {
            try await makeSender(config.sendMethod).send(testMessage, to: number)
            senderReady = true
            addLog(.sent, "Test sent to \(number)", detail: "via \(config.sendMethod.shortLabel)")
        } catch {
            senderReady = false
            addLog(.failed, "Test to \(number) failed", detail: error.localizedDescription)
        }
    }

    private func deliver(_ body: String, to scheduled: [RosterPerson], method: SendMethod, title: String, audience: String, via: String) async {
        // One text per phone number, even if someone is listed more than once
        // (two positions, or two people sharing a number).
        let people = scheduled.uniquePeople()
        var seenNumbers = Set<String>()
        let reachable = people.filter { person in
            guard let phone = person.phone else { return false }
            return seenNumbers.insert(phone).inserted
        }
        let missing = people.filter { $0.phone == nil }

        guard !people.isEmpty else {
            addLog(.info, "\(title): nobody from \(audience) is scheduled", detail: via)
            return
        }

        var detailLines = ["“\(body)”", via]
        if !missing.isEmpty {
            detailLines.append("No mobile number: " + missing.map(\.name).joined(separator: ", "))
        }

        if config.demoMode {
            detailLines.insert("Would go to: " + reachable.map(\.name).joined(separator: ", "), at: 1)
            addLog(.demo, "\(title) → \(audience) (\(reachable.count)) via \(method.shortLabel), demo only", detail: detailLines.joined(separator: "\n"))
            return
        }

        isSending = true
        defer { isSending = false }
        let sender = makeSender(method)
        var failures: [String] = []
        for (index, person) in reachable.enumerated() {
            do {
                try await sender.send(body, to: person.phone!)
            } catch {
                failures.append("\(person.name): \(error.localizedDescription)")
            }
            if index < reachable.count - 1 {
                try? await Task.sleep(nanoseconds: UInt64(config.nextSendSpacingMs()) * 1_000_000)
            }
        }

        let delivered = reachable.count - failures.count
        if !reachable.isEmpty { senderReady = delivered > 0 }
        detailLines.insert("Sent to: " + reachable.filter { p in !failures.contains { $0.hasPrefix(p.name + ":") } }.map(\.name).joined(separator: ", "), at: 1)
        if !failures.isEmpty { detailLines.append("Failed: " + failures.joined(separator: "; ")) }

        let kind: LogEntry.Kind
        if delivered == 0 { kind = .failed }
        else if failures.isEmpty && missing.isEmpty { kind = .sent }
        else { kind = .partial }
        addLog(kind, "\(title) → \(audience) (\(delivered) of \(reachable.count + missing.count)) via \(sender.name)", detail: detailLines.joined(separator: "\n"))
    }

    /// The Messages app (iMessage and SMS) as shown in the status strip.
    var senderName: String { "Messages" }

    static let defaultTestMessage = "OnDeck test: this is how stage alerts will arrive."

    /// What Send test sends: the text from Settings → Sending → Test, or the standard message.
    var testMessage: String {
        let custom = config.testMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? Self.defaultTestMessage : custom
    }

    // MARK: OnSite

    private var onSiteClient: OnSiteClient {
        OnSiteClient(serverURL: config.onSiteServer, token: Secrets.get(.onSiteToken))
    }

    var onSiteSignedIn: Bool { !Secrets.get(.onSiteToken).isEmpty }

    /// "Band, Production" for a list of OnSite channel ids.
    func onSiteNames(_ ids: [String]) -> String {
        ids.map { id in config.onSiteChannels.first { $0.id == id }?.name ?? "removed channel" }
            .joined(separator: ", ")
    }

    /// Joins an OnSite channel as "OnDeck" with an invite link or a channel password.
    func joinOnSite(inviteText: String, password: String) async -> Bool {
        let typedInvite = inviteText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pw = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let invite = OnSiteClient.parseInvite(typedInvite)
        if !typedInvite.isEmpty && invite == nil {
            onSiteOK = false
            onSiteStatus = "That doesn't look like an OnSite invite link. Copy it from the channel's QR code button in OnSite."
            return false
        }
        guard invite != nil || !pw.isEmpty else {
            onSiteOK = false
            onSiteStatus = "Paste a channel's invite link or type its password."
            return false
        }
        if let server = invite?.server { config.onSiteServer = server }
        onSiteStatus = "Joining…"
        do {
            let (token, me) = try await onSiteClient.join(invite: invite?.code, password: invite == nil ? pw : nil)
            Secrets.set(token, for: .onSiteToken)
            applyOnSite(me)
            addLog(.info, "OnSite: OnDeck joined a channel", detail: onSiteStatus ?? "")
            return true
        } catch {
            onSiteOK = false
            onSiteStatus = error.localizedDescription
            return false
        }
    }

    /// Checks that OnSite answers and OnDeck is signed in, and refreshes its channel list.
    func checkOnSite() async {
        guard onSiteSignedIn else {
            onSiteOK = false
            onSiteStatus = "Not signed in yet. Join a channel above."
            return
        }
        onSiteStatus = "Checking…"
        do {
            applyOnSite(try await onSiteClient.me())
        } catch {
            onSiteOK = false
            onSiteStatus = error.localizedDescription
        }
    }

    /// Forgets OnDeck's OnSite sign-in on this Mac.
    func signOutOfOnSite() {
        Secrets.set("", for: .onSiteToken)
        config.onSiteChannels = []
        onSiteOK = nil
        onSiteStatus = "Signed out on this Mac. To remove OnDeck from OnSite completely, remove “OnDeck” in OnSite's People list."
    }

    private func applyOnSite(_ me: OnSiteClient.Me) {
        config.onSiteChannels = me.channels
        onSiteOK = true
        let postable = me.channels.filter(\.canPost).count
        onSiteStatus = "Signed in as \(me.name). Can post in \(postable) of \(me.channels.count) \(me.channels.count == 1 ? "channel" : "channels")."
    }

    /// One post in each chosen OnSite channel. Everyone in a channel gets a notification.
    private func postToOnSite(_ body: String, channelIDs: [String], title: String, via: String) async {
        guard !channelIDs.isEmpty else {
            addLog(.info, "\(title): no OnSite channels chosen", detail: via)
            return
        }
        let names = channelIDs.map { id in config.onSiteChannels.first { $0.id == id }?.name ?? "removed channel" }
        let list = names.joined(separator: ", ")
        if config.demoMode {
            addLog(.demo, "\(title) → OnSite: \(list) (demo only)", detail: "“\(body)”\n\(via)")
            return
        }
        isSending = true
        defer { isSending = false }
        let client = onSiteClient
        var failures: [String] = []
        for (id, name) in zip(channelIDs, names) {
            do {
                try await client.post(body, to: id)
            } catch {
                failures.append("\(name): \(error.localizedDescription)")
            }
        }
        let posted = channelIDs.count - failures.count
        onSiteOK = posted > 0
        var lines = ["“\(body)”", via]
        if !failures.isEmpty { lines.append("Failed: " + failures.joined(separator: "; ")) }
        let kind: LogEntry.Kind = posted == 0 ? .failed : (failures.isEmpty ? .sent : .partial)
        addLog(kind, "\(title) → OnSite: \(list) (\(posted) of \(channelIDs.count))", detail: lines.joined(separator: "\n"))
    }

    private func makeSender(_ method: SendMethod) -> MessageSender {
        MessagesSender(method: method)
    }

    private static func audience(_ teams: [String]) -> String {
        teams.isEmpty ? "everyone" : teams.joined(separator: ", ")
    }

    // MARK: Cues

    func addCue() {
        let cue = Cue(name: "New cue", message: "", teams: [], midiNote: nil)
        config.cues.append(cue)
        editingCueID = cue.id
    }

    func update(_ cue: Cue) {
        guard let i = config.cues.firstIndex(where: { $0.id == cue.id }) else { return }
        config.cues[i] = cue
    }

    func delete(_ cue: Cue) {
        config.cues.removeAll { $0.id == cue.id }
        if editingCueID == cue.id { editingCueID = nil }
    }

    // MARK: Log

    func addLog(_ kind: LogEntry.Kind, _ title: String, detail: String = "") {
        log.insert(LogEntry(kind: kind, title: title, detail: detail), at: 0)
        if log.count > 400 { log.removeLast(log.count - 400) }
        ConfigStore.save(log: log)
    }

    func clearLog() {
        log.removeAll()
        ConfigStore.save(log: log)
    }
}
