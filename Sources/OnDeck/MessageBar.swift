import SwiftUI

/// Bottom bar for typing a one-off message. Teams must be chosen every time.
struct MessageBar: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var teams: [String] = []
    @State private var showTeams = false
    @State private var showPhrases = false
    @State private var confirm = false

    private var isLive: Bool { model.liveOccurrence != nil }
    private var recipients: [RosterPerson] { model.recipients(forTeams: teams) }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { isLive && !teams.isEmpty && !trimmed.isEmpty && !recipients.isEmpty && !model.isSending }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                showTeams.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.2")
                    Text(teamsLabel).lineLimit(1)
                    Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                }
            }
            .buttonStyle(PlainCapsuleButtonStyle())
            .disabled(!isLive)
            .popover(isPresented: $showTeams, arrowEdge: .top) {
                TeamPicker(teams: $teams)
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
                .lineLimit(1...3)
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
        .confirmationDialog("Send to \(recipients.count) \(recipients.count == 1 ? "person" : "people") on \(teams.joined(separator: ", "))?",
                            isPresented: $confirm) {
            Button(model.config.demoMode ? "Send (demo)" : "Send") {
                let body = trimmed
                let chosen = teams
                Task {
                    if await model.sendCustom(body, teams: chosen) {
                        text = ""
                        teams = []
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(trimmed)
        }
        .onChange(of: model.liveOccurrence?.window.id) { _ in
            // A new service means a new roster: start the team choice over.
            teams = []
        }
    }

    private var teamsLabel: String {
        if teams.isEmpty { return "Choose teams" }
        return teams.joined(separator: ", ")
    }

    private var sendLabel: String {
        if !isLive { return "Send" }
        if teams.isEmpty { return "Send" }
        return "Send to \(recipients.count)"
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

/// Checklist of teams on the live service. Required before every custom send.
struct TeamPicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var teams: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Send to")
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
            Text("Only people scheduled on this service, confirmed or pending, get the message.")
                .font(Theme.body(12))
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 280)
        .background(Theme.deck)
    }
}
