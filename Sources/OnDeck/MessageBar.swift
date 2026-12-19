import SwiftUI

/// Bottom bar for typing a one-off message. Choose iMessage, SMS or OnSite, then teams or channels, every time.
struct MessageBar: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var teams: [String] = []
    @State private var onSite: [String] = []
    /// iMessage, SMS or OnSite. Remembered between messages; teams and channels are not.
    @AppStorage("messageBarDestination") private var destination: Destination = .iMessage
    @State private var showTeams = false
    @State private var showPhrases = false
    @State private var confirm = false

    private var isLive: Bool { model.liveOccurrence != nil }
    private var recipients: [RosterPerson] { model.recipients(forTeams: teams) }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasAudience: Bool {
        destination == .onSite ? !onSite.isEmpty : (!teams.isEmpty && !recipients.isEmpty)
    }
    private var canSend: Bool { isLive && hasAudience && !trimmed.isEmpty && !model.isSending }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                showTeams.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: destination.symbol)
                    Text(teamsLabel).lineLimit(1)
                    Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                }
            }
            .buttonStyle(PlainCapsuleButtonStyle())
            .disabled(!isLive)
            .popover(isPresented: $showTeams, arrowEdge: .top) {
                TeamPicker(destination: $destination, teams: $teams, onSite: $onSite)
                    .environmentObject(model)
            }

            Button {
                showPhrases.toggle()
            } label: {
                Image(systemName: "text.badge.plus")
                    .frame(height: 16)
            }
            .buttonStyle(PlainCapsuleButtonStyle())
            .help("Quick phrases")
            .disabled(!isLive)
            .popover(isPresented: $showPhrases, arrowEdge: .top) {
                phraseList
            }

            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .font(Theme.body(15))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.deckHigh))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.rail))
                .disabled(!isLive)

            Text("\(text.count)/160")
                .font(Theme.body(12))
                .monospacedDigit()
                .foregroundStyle(text.count > 160 ? Theme.standby : Theme.faint)
                .frame(width: 52, alignment: .trailing)

            Button(sendLabel) { confirm = true }
                .buttonStyle(PlainCapsuleButtonStyle(prominent: canSend))
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .help("⌘Return")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Theme.deck)
        .confirmationDialog(confirmTitle, isPresented: $confirm) {
            Button(model.config.demoMode ? "Send (demo)" : "Send") {
                let body = trimmed
                let chosen = teams
                let channels = onSite
                let via = destination
                Task {
                    if await model.sendCustom(body, via: via, teams: chosen, onSiteChannelIDs: channels) {
                        text = ""
                        teams = []
                        onSite = []
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(trimmed)
        }
        .onChange(of: model.liveOccurrence?.window.id) { _ in
            // A new service means a new roster: start the choice over.
            teams = []
            onSite = []
        }
    }

    private var teamsLabel: String {
        if destination == .onSite {
            return onSite.isEmpty ? "OnSite: choose channels" : "OnSite: " + model.onSiteNames(onSite)
        }
        return destination.label + ": " + (teams.isEmpty ? "choose teams" : teams.joined(separator: ", "))
    }

    private var sendLabel: String {
        if !isLive || !hasAudience { return "Send" }
        if destination == .onSite { return "Post to \(onSite.count)" }
        return "Send to \(recipients.count)"
    }

    private var confirmTitle: String {
        if destination == .onSite {
            return "Post in OnSite: \(model.onSiteNames(onSite))?"
        }
        return "Send by \(destination.label) to \(recipients.count) \(recipients.count == 1 ? "person" : "people") on \(teams.joined(separator: ", "))?"
    }

    private var placeholder: String {
        if let live = model.liveOccurrence {
            return "Message for the \(live.window.name) team…"
        }
        if let next = model.currentOccurrence {
            return "Messages can go out once \(next.window.name) opens \(ServiceClock.relative(next.start, from: model.now))."
        }
        return "Add a service window in Settings to send messages."
    }

    private var phraseList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Quick phrases")
                .font(Theme.strong(13))
                .foregroundStyle(Theme.dim)
                .padding(.bottom, 6)
            if model.config.quickPhrases.isEmpty {
                Text("Add phrases in Settings → Phrases.")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
            }
            ForEach(model.config.quickPhrases, id: \.self) { phrase in
                Button {
                    text = phrase
                    showPhrases = false
                } label: {
                    Text(phrase)
                        .font(Theme.body(14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(Theme.deck)
    }
}

/// How to send (iMessage, SMS or OnSite), then the teams or channels. Required before every custom send.
struct TeamPicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var destination: Destination
    @Binding var teams: [String]
    @Binding var onSite: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $destination) {
                ForEach(Destination.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if destination == .onSite {
                onSiteList
            } else {
                teamList
            }
        }
        .padding(16)
        .frame(width: 280)
        .background(Theme.deck)
    }

    @ViewBuilder
    private var teamList: some View {
        HStack {
            Text("Teams")
                .font(Theme.strong(13))
                .foregroundStyle(Theme.dim)
            Spacer()
            Button("All") { teams = model.liveTeams }
                .buttonStyle(.borderless)
            Button("None") { teams = [] }
                .buttonStyle(.borderless)
        }
        .font(Theme.medium(12.5))

        if model.liveTeams.isEmpty {
            Text("No teams on this service's plan yet.")
                .font(Theme.body(13))
                .foregroundStyle(Theme.dim)
        }
        ForEach(model.liveTeams, id: \.self) { team in
            let count = model.recipients(forTeams: [team]).count
            Toggle(isOn: Binding(
                get: { teams.contains(team) },
                set: { on in
                    teams.removeAll { $0 == team }
                    if on { teams.append(team) }
                })) {
                HStack {
                    Text(team).font(Theme.medium(14))
                    Spacer()
                    Text("\(count)").font(Theme.body(12.5)).foregroundStyle(Theme.dim)
                }
            }
            .toggleStyle(.checkbox)
        }
        Text(destination == .sms
             ? "Text messages through the linked iPhone. Only people scheduled on this service, confirmed or pending, get it."
             : "iMessage reaches Apple devices only. Only people scheduled on this service, confirmed or pending, get it.")
            .font(Theme.body(12))
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var onSiteList: some View {
        HStack {
            Text("OnSite channels")
                .font(Theme.strong(13))
                .foregroundStyle(Theme.dim)
            Spacer()
            Button("All") { onSite = model.config.onSiteChannels.filter(\.canPost).map(\.id) }
                .buttonStyle(.borderless)
            Button("None") { onSite = [] }
                .buttonStyle(.borderless)
        }
        .font(Theme.medium(12.5))

        if model.config.onSiteChannels.isEmpty {
            Text("No OnSite channels yet. Join one in Settings → OnSite.")
                .font(Theme.body(13))
                .foregroundStyle(Theme.dim)
        }
        ForEach(model.config.onSiteChannels) { channel in
            Toggle(isOn: Binding(
                get: { onSite.contains(channel.id) },
                set: { on in
                    onSite.removeAll { $0 == channel.id }
                    if on { onSite.append(channel.id) }
                })) {
                HStack {
                    Text(channel.name).font(Theme.medium(14))
                    Spacer()
                    if !channel.canPost {
                        Text("can't post").font(Theme.body(12.5)).foregroundStyle(Theme.dim)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!channel.canPost)
        }
        Text("One post in each channel, and everyone in it gets a notification.")
            .font(Theme.body(12))
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }
}
