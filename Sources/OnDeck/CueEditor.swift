import SwiftUI

/// Pop-out editor for one cue.
struct CueEditor: View {
    @ObservedObject var model: AppModel
    @State private var draft: Cue
    @State private var newTeam = ""
    @State private var confirmDelete = false
    /// Set by Cancel so closing the pop-out doesn't keep the edits.
    @State private var discard = false
    /// What's typed in the note box: a number ("60") or a name ("C3").
    @State private var noteEntry = ""

    init(cue: Cue, model: AppModel) {
        self.model = model
        _draft = State(initialValue: cue)
        _noteEntry = State(initialValue: cue.midiNote.map(String.init) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit cue")
                .font(Theme.condensedBold(22))

            field("Name") {
                TextField("Heads up", text: $draft.name)
                    .textFieldStyle(.roundedBorder)
            }

            field("Message") {
                // Tall enough to show a whole message, wrapping onto new lines.
                TextEditor(text: $draft.message)
                    .font(Theme.body(14))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                    .frame(height: 118)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.deckHigh))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rail))
                    .overlay(alignment: .topLeading) {
                        if draft.message.isEmpty {
                            Text("What the team should do")
                                .font(Theme.body(14))
                                .foregroundStyle(Theme.faint)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .allowsHitTesting(false)
                        }
                    }
                Text(lengthNote)
                    .font(Theme.body(12))
                    .foregroundStyle(draft.message.count > 160 ? Theme.standby : Theme.dim)
            }

            field("Send via") {
                Picker("", selection: $draft.destination) {
                    ForEach(Destination.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                Text(destinationNote)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            field(draft.destination == .onSite ? "OnSite channels" : "Planning Center teams") {
                if draft.destination == .onSite {
                    if onSiteChoices.isEmpty {
                        Text("No OnSite channels yet. Join one in Settings → OnSite.")
                            .font(Theme.body(13))
                            .foregroundStyle(Theme.dim)
                    } else {
                        checkboxGrid(items: onSiteChoices) { id in
                            Binding(
                                get: { draft.onSiteChannelIDs.contains(id) },
                                set: { on in
                                    draft.onSiteChannelIDs.removeAll { $0 == id }
                                    if on { draft.onSiteChannelIDs.append(id) }
                                })
                        } label: { id in
                            onSiteLabel(id)
                        }
                    }
                    if draft.onSiteChannelIDs.isEmpty && !onSiteChoices.isEmpty {
                        Text("Check at least one channel.")
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.stop)
                    }
                } else {
                    checkboxGrid(items: teamChoices) { team in
                        Binding(
                            get: { draft.teams.contains { $0.caseInsensitiveCompare(team) == .orderedSame } },
                            set: { on in
                                draft.teams.removeAll { $0.caseInsensitiveCompare(team) == .orderedSame }
                                if on { draft.teams.append(team) }
                            })
                    }
                    HStack {
                        TextField("Add a team name", text: $newTeam)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .onSubmit(addTeam)
                        Button("Add", action: addTeam)
                            .disabled(newTeam.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("Leave every team unchecked to reach everyone scheduled on the service.")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                }
            }

            field("Live during") {
                if model.config.windows.isEmpty {
                    Text("No service windows yet. Add them in Settings.")
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.dim)
                } else {
                    checkboxGrid(items: model.config.windows.map(\.id)) { id in
                        Binding(
                            get: { draft.windowIDs.contains(id) },
                            set: { on in
                                draft.windowIDs.removeAll { $0 == id }
                                if on { draft.windowIDs.append(id) }
                            })
                    } label: { id in
                        model.config.windows.first { $0.id == id }.map { "\($0.name) (\(ServiceClock.describe($0)))" } ?? ""
                    }
                    Text("Leave every window unchecked to use all of them.")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                }
            }

            field("MIDI trigger") {
                HStack(spacing: 10) {
                    TextField("60 or C3", text: $noteEntry)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 84)
                        .onSubmit(applyNoteEntry)
                    Picker("", selection: $draft.midiChannel) {
                        Text("Any channel").tag(Int?.none)
                        ForEach(1...16, id: \.self) { ch in
                            Text("Channel \(ch)").tag(Int?.some(ch))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Button(model.isLearningMIDI ? "Listening… fire the cue" : "Learn from MIDI") {
                        model.learnedNote = nil
                        model.isLearningMIDI.toggle()
                    }
                    .buttonStyle(PlainCapsuleButtonStyle(prominent: model.isLearningMIDI, tint: Theme.standby))
                    if draft.midiNote != nil {
                        Button("Clear") {
                            draft.midiNote = nil
                            draft.midiChannel = nil
                            noteEntry = ""
                        }
                    }
                }
                Text(noteCaption)
                    .font(Theme.body(12))
                    .foregroundStyle(noteEntryIsInvalid ? Theme.stop : Theme.dim)
            }

            Toggle("Cue is on", isOn: $draft.isEnabled)
                .toggleStyle(.checkbox)
                .font(Theme.medium(13))

            Rectangle().fill(Theme.rail).frame(height: 1)

            HStack {
                Button("Delete cue", role: .destructive) { confirmDelete = true }
                    .buttonStyle(PlainCapsuleButtonStyle(prominent: true, tint: Theme.stop))
                Spacer()
                Button("Cancel") {
                    discard = true
                    close()
                }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled cue" : draft.name
                    model.update(draft)
                    close()
                }
                .buttonStyle(PlainCapsuleButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 470)
        .background(Theme.deck)
        .onChange(of: model.learnedNote) { note in
            guard let note else { return }
            draft.midiNote = note.note
            draft.midiChannel = note.channel
            noteEntry = String(note.note)
            model.learnedNote = nil
        }
        .onChange(of: noteEntry) { _ in applyNoteEntry() }
        .onDisappear {
            model.isLearningMIDI = false
            // Clicking outside the pop-out keeps your edits (only Cancel throws them away).
            if !discard { model.update(draft) }
        }
        .confirmationDialog("Delete “\(draft.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.delete(draft) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
    }

    // MARK: Pieces

    /// Joined OnSite channels, plus any the cue still points at that OnDeck has since left.
    private var onSiteChoices: [String] {
        var ids = model.config.onSiteChannels.map(\.id)
        for id in draft.onSiteChannelIDs where !ids.contains(id) { ids.append(id) }
        return ids
    }

    private var destinationNote: String {
        switch draft.destination {
        case .iMessage: return "From the Messages app on this Mac to the people scheduled on these teams. Reaches Apple devices only."
        case .sms: return "Text messages through the linked iPhone to the people scheduled on these teams. Reaches iPhone and Android."
        case .onSite: return "One post in each checked OnSite channel, and everyone in it gets a notification. Planning Center teams aren't used."
        }
    }

    private func onSiteLabel(_ id: String) -> String {
        guard let channel = model.config.onSiteChannels.first(where: { $0.id == id }) else { return "Removed channel" }
        return channel.canPost ? channel.name : "\(channel.name) (can't post yet)"
    }

    private var teamChoices: [String] {
        var all = model.config.knownTeams
        for t in draft.teams where !all.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
            all.append(t)
        }
        return all
    }

    private var noteEntryIsInvalid: Bool {
        !noteEntry.trimmingCharacters(in: .whitespaces).isEmpty
            && MIDIParser.parseNote(noteEntry, middleCOctave: model.config.middleCOctave) == nil
    }

    private func applyNoteEntry() {
        let text = noteEntry.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            draft.midiNote = nil
        } else if let note = MIDIParser.parseNote(text, middleCOctave: model.config.middleCOctave) {
            draft.midiNote = note
        }
    }

    private var noteCaption: String {
        if noteEntryIsInvalid {
            return "Type a note number from 0 to 127, or a name like C3 or F#2."
        }
        guard let note = draft.midiNote else {
            return "No MIDI note. This cue only sends from its Send now button."
        }
        let channel = draft.midiChannel.map { "channel \($0)" } ?? "any channel"
        return "Sends when ProPresenter plays MIDI note \(note) (\(model.noteName(note))) on \(channel)."
    }

    private var lengthNote: String {
        let count = draft.message.count
        if count <= 160 { return "\(count) of 160 characters" }
        let parts = Int((Double(count) / 153).rounded(.up))
        return "\(count) characters. May arrive as \(parts) separate texts."
    }

    private func addTeam() {
        let name = newTeam.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if !model.config.knownTeams.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            model.config.knownTeams.append(name)
        }
        if !draft.teams.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            draft.teams.append(name)
        }
        newTeam = ""
    }

    private func close() {
        model.isLearningMIDI = false
        model.editingCueID = nil
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.strong(13))
                .foregroundStyle(Theme.dim)
            content()
        }
    }

    private func checkboxGrid<ID: Hashable>(items: [ID],
                                            binding: @escaping (ID) -> Binding<Bool>,
                                            label: @escaping (ID) -> String = { "\($0)" }) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                Toggle(label(item), isOn: binding(item))
                    .toggleStyle(.checkbox)
                    .font(Theme.body(13.5))
                    .lineLimit(1)
            }
        }
    }
}
