import SwiftUI

/// Right column: who's scheduled on this service, and what has been sent.
struct SidePanel: View {
    var body: some View {
        VStack(spacing: 0) {
            RosterPanel()
                .frame(maxHeight: .infinity)
            Rectangle().fill(Theme.rail).frame(height: 1)
            LogPanel()
                .frame(maxHeight: .infinity)
        }
        .background(Theme.deck)
    }
}

struct RosterPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("On the plan")
                    .font(Theme.condensedBold(19))
                Spacer()
                Button {
                    Task { await model.refreshRoster() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(model.isRefreshing ? 180 : 0))
                        .animation(.easeInOut(duration: 0.4), value: model.isRefreshing)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.dim)
                .help("Refresh from Planning Center (⌘R)")
                .disabled(model.isRefreshing)
            }

            if let roster = model.roster {
                Text(subtitle(roster))
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.dim)
            }
            if let error = model.rosterError {
                Text(error)
                    .font(Theme.medium(12.5))
                    .foregroundStyle(Theme.stop)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let roster = model.roster {
                        ForEach(roster.teams, id: \.self) { team in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(team)
                                    .font(Theme.condensedMedium(15))
                                    .foregroundStyle(Theme.dim)
                                ForEach(roster.people(inTeams: [team])) { person in
                                    PersonRow(person: person)
                                }
                            }
                        }
                        if roster.people.isEmpty {
                            Text("Nobody is scheduled on this plan yet.")
                                .font(Theme.body(13))
                                .foregroundStyle(Theme.dim)
                        }
                    } else if model.rosterError == nil {
                        Text("The roster for the next service shows up here once a service window is set.")
                            .font(Theme.body(13))
                            .foregroundStyle(Theme.dim)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    private func subtitle(_ roster: Roster) -> String {
        let pending = roster.people.filter { $0.status == .pending }.count
        var parts = ["\(roster.planTitle), updated \(ServiceClock.timeString(roster.fetchedAt))"]
        if pending > 0 { parts.append("\(pending) still pending") }
        return parts.joined(separator: ". ")
    }
}

private struct PersonRow: View {
    var person: RosterPerson

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(person.name)
                    .font(Theme.medium(14))
                if !person.position.isEmpty {
                    Text(person.position)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                }
            }
            Spacer(minLength: 4)
            if person.phone == nil {
                Text("No mobile")
                    .font(Theme.medium(11.5))
                    .foregroundStyle(Theme.stop)
                    .help("Add a mobile number to this person in Planning Center People.")
            }
            if person.status == .pending {
                Text("Pending")
                    .font(Theme.medium(11.5))
                    .foregroundStyle(Theme.standby)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.standby.opacity(0.55)))
                    .help("Hasn't accepted in Planning Center yet. Still gets messages.")
            }
        }
        .padding(.vertical, 2)
    }
}

struct LogPanel: View {
    @EnvironmentObject private var model: AppModel
    @State private var expanded: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Log")
                    .font(Theme.condensedBold(19))
                Spacer()
                if !model.log.isEmpty {
                    Button("Clear") { model.clearLog() }
                        .buttonStyle(.borderless)
                        .font(Theme.medium(12))
                        .foregroundStyle(Theme.dim)
                }
            }
            if model.log.isEmpty {
                Text("Sends, skipped cues and errors show up here.")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(model.log) { entry in
                            entryRow(entry)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private func entryRow(_ entry: LogEntry) -> some View {
        let isOpen = expanded.contains(entry.id)
        return HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color(entry.kind))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.title)
                        .font(Theme.medium(13))
                        .lineLimit(isOpen ? nil : 2)
                    Spacer(minLength: 4)
                    Text(timeLabel(entry.date))
                        .font(Theme.body(11.5))
                        .foregroundStyle(Theme.faint)
                }
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(isOpen ? nil : 2)
                        .textSelection(.enabled)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isOpen { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
        }
    }

    private func color(_ kind: LogEntry.Kind) -> Color {
        switch kind {
        case .sent: return Theme.go
        case .partial: return Theme.standby
        case .failed: return Theme.stop
        case .ignored, .info: return Theme.faint
        case .demo: return Theme.standby.opacity(0.6)
        }
    }

    private func timeLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return ServiceClock.timeString(date) }
        let f = DateFormatter()
        f.dateFormat = "EEE h:mm a"
        return f.string(from: date)
    }
}
