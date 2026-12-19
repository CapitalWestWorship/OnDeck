import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings pop-out from the top strip (also ⌘,).
struct SettingsPanel: View {
    enum Tab: String, CaseIterable, Identifiable {
        case planningCenter = "Planning Center"
        case sending = "Sending"
        case onSite = "OnSite"
        case midi = "MIDI"
        case windows = "Service windows"
        case phrases = "Phrases"
        var id: String { rawValue }
    }

    @EnvironmentObject private var model: AppModel
    @State private var tab: Tab = .planningCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Rectangle().fill(Theme.rail).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch tab {
                    case .planningCenter: PlanningCenterSettings()
                    case .sending: SendingSettings()
                    case .onSite: OnSiteSettings()
                    case .midi: MIDISettings()
                    case .windows: WindowSettings()
                    case .phrases: PhraseSettings()
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Rectangle().fill(Theme.rail).frame(height: 1)
            HStack {
                Button("Export settings…", action: exportSettings)
                Button("Import settings…", action: importSettings)
                Text("API keys aren't exported.")
                    .font(Theme.body(11.5))
                    .foregroundStyle(Theme.faint)
                    .help("API keys stay on this Mac and aren't included in exported settings.")
                Spacer()
                Button("v\(AppInfo.version) · Latest release") { AppInfo.openLatestRelease() }
                    .help("Open the newest OnDeck release on GitHub")
            }
            .buttonStyle(.borderless)
            .font(Theme.medium(12.5))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 620, height: 600)
        .background(Theme.deck)
        .environmentObject(model)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "OnDeck settings.json"
        if panel.runModal() == .OK, let url = panel.url {
            do { try ConfigStore.export(model.config, to: url) }
            catch { model.addLog(.failed, "Settings not exported", detail: error.localizedDescription) }
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                model.config = try ConfigStore.importConfig(from: url)
                model.addLog(.info, "Settings imported", detail: url.lastPathComponent)
                Task { await model.refreshRoster() }
            } catch {
                model.addLog(.failed, "Settings not imported", detail: error.localizedDescription)
            }
        }
    }
}

// MARK: - Shared bits

private struct SettingsSection<Content: View>: View {
    var title: String
    var note: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.condensed(18))
            if let note {
                Text(note)
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LabeledField<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(Theme.medium(13))
                .foregroundStyle(Theme.dim)
                .frame(width: 140, alignment: .leading)
            content
        }
    }
}

/// A text binding that also saves every change right away.
private func savedAsTyped(_ value: Binding<String>, _ key: Secret) -> Binding<String> {
    Binding(
        get: { value.wrappedValue },
        set: { newValue in
            value.wrappedValue = newValue
            Secrets.set(newValue, for: key)
        })
}

// MARK: - Planning Center

private struct PlanningCenterSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var appID = ""
    @State private var secret = ""
    @State private var working = false

    var body: some View {
        SettingsSection(title: "Connection",
                        note: "Create a Personal Access Token at api.planningcenteronline.com/oauth/applications, then paste its Application ID and Secret here. Use an account that can see Services and People.") {
            LabeledField(label: "Application ID") {
                TextField("", text: savedAsTyped($appID, .pcoAppID)).textFieldStyle(.roundedBorder)
            }
            LabeledField(label: "Secret") {
                SecureField("", text: savedAsTyped($secret, .pcoSecret)).textFieldStyle(.roundedBorder)
            }
            HStack {
                Button(working ? "Connecting…" : "Connect") {
                    working = true
                    Task {
                        await model.loadServiceTypes()
                        working = false
                    }
                }
                .buttonStyle(PlainCapsuleButtonStyle(prominent: true))
                .disabled(working || appID.isEmpty || secret.isEmpty)
                if model.pcoConnected == true {
                    Text("Connected").font(Theme.medium(13)).foregroundStyle(Theme.go)
                } else if model.pcoConnected == false {
                    Text("Not connected. Check the log for details.").font(Theme.medium(13)).foregroundStyle(Theme.stop)
                }
            }
            Text("Saved as soon as you paste or type, so it's safe to switch windows.")
                .font(Theme.body(12))
                .foregroundStyle(Theme.faint)
        }

        SettingsSection(title: "Service type",
                        note: "OnDeck looks in this service type for the plan whose service time falls inside each service window.") {
            if model.serviceTypes.isEmpty {
                Text(model.config.pcoServiceTypeName.isEmpty
                     ? "Connect first to choose a service type."
                     : "Using \(model.config.pcoServiceTypeName). Connect again to change it.")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
            } else {
                Picker("", selection: Binding(
                    get: { model.config.pcoServiceTypeID },
                    set: { id in
                        model.config.pcoServiceTypeID = id
                        model.config.pcoServiceTypeName = model.serviceTypes.first { $0.id == id }?.name ?? ""
                        Task { await model.refreshRoster() }
                    })) {
                    Text("Choose…").tag("")
                    ForEach(model.serviceTypes) { type in
                        Text(type.name).tag(type.id)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
            }
        }

        SettingsSection(title: "Demo mode",
                        note: "Shows a sample roster and logs what would be sent without sending anything. Turn it off once Planning Center and sending are set up.") {
            Toggle("Use demo mode", isOn: Binding(
                get: { model.config.demoMode },
                set: { on in
                    model.config.demoMode = on
                    Task { await model.refreshRoster() }
                }))
            .toggleStyle(.checkbox)
        }
        .onAppear {
            appID = Secrets.get(.pcoAppID)
            secret = Secrets.get(.pcoSecret)
        }
    }
}

// MARK: - Sending

private struct SendingSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var messagesCheck: String?

    private var isReady: Bool { messagesCheck == "Messages is ready." }

    var body: some View {
        SettingsSection(title: "Check and test with",
                        note: "Each cue, and the message bar, chooses iMessage, SMS or OnSite. iMessage and SMS both send from the Messages app on this Mac. Pick which one to check and test here.") {
            Picker("", selection: $model.config.sendMethod) {
                ForEach(SendMethod.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .onChange(of: model.config.sendMethod) { _ in messagesCheck = nil }
        }

        SettingsSection(title: model.config.sendMethod == .sms ? "Text messages through an iPhone" : "iMessage",
                        note: model.config.sendMethod == .sms
                            ? "Texts go out from an iPhone signed in to the same Apple account as this Mac, so they reach iPhones and Android phones. On the iPhone: Settings → Apps → Messages → Text Message Forwarding → turn on this Mac. Keep the iPhone powered on, charged and connected (Wi-Fi or cellular)."
                            : "Sends iMessages from the Apple account signed in to Messages on this Mac. iMessage only reaches Apple devices; Android numbers won't receive these. Switch to text messages once an iPhone is linked.") {
            HStack {
                Button("Check Messages") {
                    messagesCheck = "Checking…"
                    Task {
                        let problem = await MessagesSender.checkAccess(for: model.config.sendMethod)
                        messagesCheck = problem ?? "Messages is ready."
                    }
                }
                .buttonStyle(PlainCapsuleButtonStyle())
                if let messagesCheck {
                    Text(messagesCheck)
                        .font(Theme.medium(12.5))
                        .foregroundStyle(isReady ? Theme.go : Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        SettingsSection(title: "Test",
                        note: "Sends a real text to your own number with the method above, even in demo mode.") {
            LabeledField(label: "Test message") {
                TextField(AppModel.defaultTestMessage, text: $model.config.testMessage)
                    .textFieldStyle(.roundedBorder)
            }
            Text("Leave it empty to send the standard test message.")
                .font(Theme.body(12))
                .foregroundStyle(Theme.faint)
            HStack {
                TextField("Your mobile number", text: $model.config.testNumber)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                Button(model.isSending ? "Sending…" : "Send test") {
                    Task { await model.sendTest() }
                }
                .buttonStyle(PlainCapsuleButtonStyle())
                .disabled(model.isSending || model.config.testNumber.isEmpty)
            }
        }

        SettingsSection(title: "Pacing",
                        note: model.config.pacingMode == .fixed
                            ? "A pause between texts keeps a burst from looking like spam. About 1 second matches how fast a person can text."
                            : "Each pause is picked at random inside this range, so the gaps between texts never form a pattern.") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("", selection: $model.config.pacingMode) {
                    ForEach(PacingMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                if model.config.pacingMode == .fixed {
                    Stepper(value: $model.config.sendSpacingMs, in: 0...3000, step: 100) {
                        Text("\(model.config.sendSpacingMs) ms between texts")
                            .font(Theme.body(13))
                    }
                    .frame(width: 260, alignment: .leading)
                } else {
                    Stepper(value: $model.config.randomSpacingMinMs, in: 0...3000, step: 50) {
                        Text("Shortest: \(model.config.randomSpacingMinMs) ms")
                            .font(Theme.body(13))
                    }
                    .frame(width: 260, alignment: .leading)
                    .onChange(of: model.config.randomSpacingMinMs) { newMin in
                        if model.config.randomSpacingMaxMs < newMin { model.config.randomSpacingMaxMs = newMin }
                    }
                    Stepper(value: $model.config.randomSpacingMaxMs, in: 0...3000, step: 50) {
                        Text("Longest: \(model.config.randomSpacingMaxMs) ms")
                            .font(Theme.body(13))
                    }
                    .frame(width: 260, alignment: .leading)
                    .onChange(of: model.config.randomSpacingMaxMs) { newMax in
                        if model.config.randomSpacingMinMs > newMax { model.config.randomSpacingMinMs = newMax }
                    }
                }
            }
        }
    }
}

// MARK: - OnSite

private struct OnSiteSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var invite = ""
    @State private var password = ""
    @State private var working = false
    @State private var signedIn = false

    private var statusColor: Color {
        if model.onSiteOK == true { return Theme.go }
        if model.onSiteOK == false { return Theme.stop }
        return Theme.dim
    }

    var body: some View {
        SettingsSection(title: "OnSite server",
                        note: "OnSite is the church's on-campus messenger. It only answers on the church network, so this Mac must be on church Wi-Fi (or wired to it). The OnSite server can run on any Mac in the building.") {
            LabeledField(label: "Address") {
                TextField("https://onsite.example.org", text: $model.config.onSiteServer)
                    .textFieldStyle(.roundedBorder)
            }
        }

        SettingsSection(title: signedIn ? "Join another channel" : "Sign in as OnDeck",
                        note: "OnDeck joins OnSite like a phone, under the name “OnDeck”. Paste a channel's invite link (OnSite → the channel → QR code button → copy the link) or type the channel's password. For announcements-only channels, an OnSite admin then right-clicks OnDeck in the channel's People tab and chooses Make Channel Poster.") {
            LabeledField(label: "Invite link") {
                TextField("https://…/?join=…", text: $invite)
                    .textFieldStyle(.roundedBorder)
            }
            LabeledField(label: "or channel password") {
                SecureField("", text: $password)
                    .textFieldStyle(.roundedBorder)
            }
            Button(working ? "Joining…" : "Join channel") {
                working = true
                Task {
                    if await model.joinOnSite(inviteText: invite, password: password) {
                        invite = ""
                        password = ""
                    }
                    signedIn = model.onSiteSignedIn
                    working = false
                }
            }
            .buttonStyle(PlainCapsuleButtonStyle(prominent: true))
            .disabled(working || (invite.trimmingCharacters(in: .whitespaces).isEmpty && password.isEmpty))
            Text("The sign-in is kept privately on this Mac with the Planning Center keys, and isn't exported.")
                .font(Theme.body(12))
                .foregroundStyle(Theme.faint)
        }

        SettingsSection(title: "Channels",
                        note: "Cues and the message bar can post in these. Everyone in a channel gets a notification.") {
            if model.config.onSiteChannels.isEmpty {
                Text(signedIn ? "No channels. Join one above." : "Not signed in yet.")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
            }
            ForEach(model.config.onSiteChannels) { channel in
                HStack(spacing: 8) {
                    Circle()
                        .fill(channel.canPost ? Theme.go : Theme.standby)
                        .frame(width: 8, height: 8)
                    Text(channel.name)
                        .font(Theme.medium(14))
                    Text(channel.canPost ? "Can post" : "Can't post yet: an OnSite admin needs to make OnDeck a Channel Poster")
                        .font(Theme.body(12.5))
                        .foregroundStyle(Theme.dim)
                }
            }
            HStack {
                Button("Check OnSite") {
                    Task {
                        await model.checkOnSite()
                        signedIn = model.onSiteSignedIn
                    }
                }
                .buttonStyle(PlainCapsuleButtonStyle())
                .help("Checks that OnSite answers, OnDeck is signed in, and which channels it can post in")
                if signedIn {
                    Button("Sign out") {
                        model.signOutOfOnSite()
                        signedIn = false
                    }
                    .buttonStyle(PlainCapsuleButtonStyle())
                }
            }
            if let status = model.onSiteStatus {
                Text(status)
                    .font(Theme.medium(12.5))
                    .foregroundStyle(statusColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { signedIn = model.onSiteSignedIn }
    }
}

// MARK: - MIDI

private struct MIDISettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsSection(title: "OnDeck MIDI port",
                        note: "OnDeck has its own MIDI port called “\(MIDIListener.portName)”. In ProPresenter, add a MIDI action to the slide and choose “\(MIDIListener.portName)” as the output. No IAC Driver setup needed. OnDeck must be open for the port to appear.") {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.midiPortOpen ? Theme.go : Theme.stop)
                    .frame(width: 9, height: 9)
                Text(model.midiPortOpen ? "Port is open: “\(MIDIListener.portName)”" : (model.midiError ?? "The OnDeck port couldn't be created."))
                    .font(Theme.medium(13))
                    .foregroundStyle(model.midiPortOpen ? Theme.chalk : Theme.stop)
            }
        }

        SettingsSection(title: "Other MIDI sources",
                        note: "Off by default, so only notes sent to the OnDeck port fire cues. Turn this on to also listen to other MIDI devices on this Mac, such as the IAC Driver or a keyboard.") {
            Toggle("Also listen to other MIDI sources", isOn: $model.config.midiListenToOtherSources)
                .toggleStyle(.checkbox)
                .font(Theme.medium(13))
            if model.config.midiListenToOtherSources {
                Picker("", selection: $model.config.midiSourceName) {
                    Text("Every other MIDI source").tag(String?.none)
                    ForEach(model.midiSources, id: \.self) { name in
                        Text(name).tag(String?.some(name))
                    }
                }
                .labelsHidden()
                .frame(width: 280)
                if model.midiSources.isEmpty {
                    Text("No other MIDI sources found right now.")
                        .font(Theme.medium(12.5))
                        .foregroundStyle(Theme.dim)
                }
            }
        }

        SettingsSection(title: "Note names",
                        note: "Apps number octaves differently. Pick the one that matches what ProPresenter shows for note 60, so names here line up.") {
            Picker("", selection: $model.config.middleCOctave) {
                Text("Note 60 is C3 (Logic, Ableton)").tag(3)
                Text("Note 60 is C4").tag(4)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        }

        SettingsSection(title: "Last note received") {
            if let last = model.lastMIDI {
                Text("MIDI note \(last.note) (\(model.noteName(last.note))), channel \(last.channel), from \(last.source) at \(ServiceClock.timeString(last.date))")
                    .font(Theme.body(14))
            } else {
                Text("Nothing yet. Fire a cue in ProPresenter to test the connection.")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
            }
        }
    }
}

// MARK: - Service windows

private struct WindowSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsSection(title: "Every week",
                        note: "Cues and messages only send while a window is live, and only to people scheduled on the plan whose service time falls inside it.") {
            ForEach($model.config.windows) { $window in
                if !window.isOneTime {
                    windowRow($window)
                }
            }
            Button("Add weekly window") {
                model.config.windows.append(ServiceWindow(name: "New service", weekday: 1,
                                                          startMinutes: 9 * 60, endMinutes: 10 * 60 + 30))
            }
            .buttonStyle(PlainCapsuleButtonStyle())
        }

        SettingsSection(title: "One-time services",
                        note: "For Christmas Eve, Easter, or any special service. They work alongside the weekly windows and only on their date. Cues set to use every window include them automatically; cues set to specific windows need the box checked in their editor.") {
            ForEach($model.config.windows) { $window in
                if window.isOneTime {
                    windowRow($window)
                }
            }
            Button("Add one-time service") {
                model.config.windows.append(ServiceWindow(name: "Special service", weekday: 1,
                                                          startMinutes: 16 * 60, endMinutes: 17 * 60 + 30,
                                                          date: Calendar.current.startOfDay(for: Date())))
            }
            .buttonStyle(PlainCapsuleButtonStyle())
        }
        .onAppear {
            // Load service types so each window can pick its own (e.g. a separate Christmas Eve type).
            if model.serviceTypes.isEmpty, !model.config.demoMode, !Secrets.get(.pcoAppID).isEmpty {
                Task { await model.loadServiceTypes() }
            }
        }
    }

    @ViewBuilder
    private func windowRow(_ window: Binding<ServiceWindow>) -> some View {
        let w = window.wrappedValue
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Name", text: window.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                if w.isOneTime {
                    DatePicker("", selection: Binding(
                        get: { window.wrappedValue.date ?? Date() },
                        set: { window.wrappedValue.date = Calendar.current.startOfDay(for: $0) }),
                               displayedComponents: .date)
                        .labelsHidden()
                        .frame(width: 120)
                } else {
                    Picker("", selection: window.weekday) {
                        ForEach(1...7, id: \.self) { day in
                            Text(ServiceClock.weekdayNames[day - 1]).tag(day)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                DatePicker("", selection: time(window.startMinutes), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Text("to").foregroundStyle(Theme.dim)
                DatePicker("", selection: time(window.endMinutes), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Button {
                    remove(w.id)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove this window")
            }
            HStack(spacing: 10) {
                serviceTypePicker(window)
                if ServiceClock.isPast(w, now: model.now) {
                    Text("Already happened. You can remove it.")
                        .font(Theme.medium(12))
                        .foregroundStyle(Theme.faint)
                }
                if w.endMinutes <= w.startMinutes {
                    Text("The end time needs to be after the start time.")
                        .font(Theme.medium(12))
                        .foregroundStyle(Theme.stop)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func serviceTypePicker(_ window: Binding<ServiceWindow>) -> some View {
        if !model.serviceTypes.isEmpty {
            Picker("", selection: Binding(
                get: { window.wrappedValue.serviceTypeID ?? "" },
                set: { window.wrappedValue.serviceTypeID = $0.isEmpty ? nil : $0 })) {
                Text(defaultTypeLabel).tag("")
                ForEach(model.serviceTypes) { type in
                    Text(type.name).tag(type.id)
                }
            }
            .labelsHidden()
            .frame(width: 260)
            .help("Which Planning Center service type holds this service's plan")
        } else if let id = window.wrappedValue.serviceTypeID, !id.isEmpty {
            Text("Uses its own service type. Connect Planning Center to change it.")
                .font(Theme.body(12))
                .foregroundStyle(Theme.dim)
        }
    }

    private var defaultTypeLabel: String {
        model.config.pcoServiceTypeName.isEmpty
            ? "Default service type"
            : "Default (\(model.config.pcoServiceTypeName))"
    }

    private func remove(_ id: UUID) {
        model.config.windows.removeAll { $0.id == id }
        for i in model.config.cues.indices {
            model.config.cues[i].windowIDs.removeAll { $0 == id }
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes.wrappedValue / 60,
                                      minute: minutes.wrappedValue % 60,
                                      second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

// MARK: - Phrases

private struct PhraseSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var newPhrase = ""

    var body: some View {
        SettingsSection(title: "Quick phrases",
                        note: "One-tap messages for the bar at the bottom of the window.") {
            ForEach(Array(model.config.quickPhrases.enumerated()), id: \.offset) { index, _ in
                HStack {
                    TextField("", text: Binding(
                        get: { index < model.config.quickPhrases.count ? model.config.quickPhrases[index] : "" },
                        set: { if index < model.config.quickPhrases.count { model.config.quickPhrases[index] = $0 } }))
                        .textFieldStyle(.roundedBorder)
                    Button {
                        if index < model.config.quickPhrases.count { model.config.quickPhrases.remove(at: index) }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("New phrase", text: $newPhrase)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(newPhrase.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func add() {
        let p = newPhrase.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return }
        model.config.quickPhrases.append(p)
        newPhrase = ""
    }
}
