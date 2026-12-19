import SwiftUI

/// The main list of alerts, laid out like a stage manager's cue sheet.
struct CueSheet: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Cues")
                    .font(Theme.condensedBold(22))
                Text(cueCountText)
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
                Spacer()
                Button("New cue") { model.addCue() }
                    .buttonStyle(PlainCapsuleButtonStyle())
                    .help("⌘N")
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if model.config.cues.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("No cues yet.")
                        .font(Theme.strong(16))
                    Text("Add one for each moment the team needs to hear about, like the sermon's last point or the closing prayer. Each cue can be fired by a ProPresenter MIDI note or its Send button.")
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.dim)
                        .frame(maxWidth: 480, alignment: .leading)
                    Button("Add the first cue") { model.addCue() }
                        .buttonStyle(PlainCapsuleButtonStyle(prominent: true))
                }
                .padding(24)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.config.cues) { cue in
                            CueRow(cue: cue)
                            Rectangle().fill(Theme.rail.opacity(0.6)).frame(height: 1)
                                .padding(.leading, 24)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var cueCountText: String {
        let armed = model.config.cues.filter { model.lampState(for: $0) != .off }.count
        if model.liveOccurrence == nil { return "\(model.config.cues.count) total" }
        return "\(armed) of \(model.config.cues.count) armed"
    }
}

struct CueRow: View {
    @EnvironmentObject private var model: AppModel
    var cue: Cue
    @State private var confirmSend = false
    @State private var hovering = false

    private var lamp: CueLamp.Phase { model.lampState(for: cue) }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CueLamp(state: lamp, size: 14)
                .padding(.top, 4)

            // What fires this cue, in plain words.
            VStack(spacing: 1) {
                if let note = cue.midiNote {
                    Text("MIDI note")
                        .font(Theme.body(11.5))
                        .foregroundStyle(Theme.faint)
                    Text("\(note)")
                        .font(Theme.condensedBold(30))
                        .foregroundStyle(lamp == .off ? Theme.dim : Theme.chalk)
                    Text(model.noteName(note))
                        .font(Theme.medium(12.5))
                        .foregroundStyle(lamp == .off ? Theme.dim : Theme.chalk.opacity(0.85))
                    Text(cue.midiChannel.map { "Channel \($0)" } ?? "Any channel")
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.faint)
                } else {
                    Text("No MIDI")
                        .font(Theme.condensed(17))
                        .foregroundStyle(Theme.dim)
                    Text("Button only")
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.faint)
                }
            }
            .frame(width: 78)
            .help(cue.midiNote.map { "Sends when ProPresenter plays MIDI note \($0) (\(model.noteName($0)))." } ?? "Only sends from the Send now button.")

            VStack(alignment: .leading, spacing: 6) {
                Text(cue.name)
                    .font(Theme.strong(16))
                Text(cue.message.isEmpty ? "No message yet. Click Edit to write one." : cue.message)
                    .font(Theme.body(15))
                    .foregroundStyle(cue.message.isEmpty ? Theme.dim : Theme.chalk.opacity(0.92))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Label(audienceText, systemImage: cue.destination.symbol)
                    Label(model.windowSummary(for: cue), systemImage: "clock")
                        .foregroundStyle(lamp == .off ? Theme.dim : Theme.standby)
                    if !cue.isEnabled {
                        Text("Turned off").foregroundStyle(Theme.stop)
                    }
                }
                .font(Theme.medium(12.5))
                .foregroundStyle(Theme.dim)
                .labelStyle(.titleAndIcon)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                Button(sendTitle) { confirmSend = true }
                    .buttonStyle(PlainCapsuleButtonStyle(prominent: lamp != .off))
                    .disabled(lamp == .off || model.isSending)
                    .help(lamp == .off ? "Cues can only send while their service window is live." : "Send this cue now")
                Button("Edit") { model.editingCueID = cue.id }
                    .buttonStyle(PlainCapsuleButtonStyle())
                    .popover(isPresented: editingBinding, arrowEdge: .leading) {
                        CueEditor(cue: cue, model: model)
                    }
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 24)
        .background(hovering ? Theme.deck.opacity(0.6) : Color.clear)
        .onHover { hovering = $0 }
        .opacity(cue.isEnabled ? 1 : 0.55)
        .confirmationDialog(confirmTitle, isPresented: $confirmSend) {
            Button(model.config.demoMode ? "Send (demo)" : "Send") {
                Task { await model.fire(cue, trigger: .manual) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(cue.message)
        }
    }

    private var editingBinding: Binding<Bool> {
        Binding(
            get: { model.editingCueID == cue.id },
            set: { isOpen in
                if !isOpen, model.editingCueID == cue.id { model.editingCueID = nil }
            })
    }

    private var sendTitle: String { "Send now" }

    /// "iMessage · Band, Vocals" / "OnSite · Production"
    private var audienceText: String {
        switch cue.destination {
        case .onSite:
            return "OnSite · " + (cue.onSiteChannelIDs.isEmpty ? "no channels chosen" : model.onSiteNames(cue.onSiteChannelIDs))
        case .iMessage, .sms:
            return cue.destination.label + " · " + (cue.teams.isEmpty ? "Everyone on the service" : cue.teams.joined(separator: ", "))
        }
    }

    private var confirmTitle: String {
        switch cue.destination {
        case .onSite:
            let count = cue.onSiteChannelIDs.count
            return "Post “\(cue.name)” in \(count) OnSite \(count == 1 ? "channel" : "channels")?"
        case .iMessage, .sms:
            let count = model.recipients(for: cue).count
            return "Send “\(cue.name)” to \(count) \(count == 1 ? "person" : "people") by \(cue.destination.label)?"
        }
    }
}
