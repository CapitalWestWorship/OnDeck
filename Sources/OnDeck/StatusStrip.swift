import SwiftUI
import AppKit

/// Top of the window: which service is live or next, connection lights, pause, settings.
struct StatusStrip: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            // Room for the window's close/minimize/zoom buttons.
            Color.clear.frame(width: 64, height: 1)

            logo

            Rectangle()
                .fill(Theme.rail)
                .frame(width: 1, height: 38)

            serviceBlock

            Spacer(minLength: 12)

            if model.config.demoMode {
                Text("Demo mode: nothing is actually sent")
                    .font(Theme.medium(12.5))
                    .foregroundStyle(Theme.standby)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.standby.opacity(0.6)))
                    .help("Turn this off in Settings → Planning Center once you're connected.")
            }

            HStack(spacing: 14) {
                StatusDot(label: "MIDI", ok: midiOK, help: midiHelp)
                StatusDot(label: "Planning Center",
                          ok: model.config.demoMode ? nil : model.pcoConnected,
                          help: model.config.demoMode ? "Using a sample roster (demo mode)." : (model.rosterError ?? "Connected."))
                StatusDot(label: model.senderName, ok: model.senderReady,
                          help: "The Messages app (iMessage and SMS). Turns green after a successful send or test.")
                if !model.config.onSiteChannels.isEmpty {
                    StatusDot(label: "OnSite", ok: model.onSiteOK,
                              help: model.onSiteStatus ?? "Turns green after a successful check or post.")
                }
            }

            Button(model.isPaused ? "Resume cues" : "Pause cues") { model.isPaused.toggle() }
                .buttonStyle(PlainCapsuleButtonStyle(prominent: model.isPaused, tint: Theme.standby))
                .help("While paused, MIDI cues are logged but nothing is sent. Send buttons still work.")

            Button {
                openWindow(id: "settings")
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 30, height: 26)
            }
            .buttonStyle(PlainCapsuleButtonStyle())
            .help("Settings (⌘,)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Theme.deck)
    }

    /// App icon plus wordmark.
    private var logo: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)
            Text("OnDeck")
                .font(Theme.condensedBold(22))
                .foregroundStyle(Theme.chalk)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("OnDeck")
    }

    @ViewBuilder
    private var serviceBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            if let live = model.liveOccurrence {
                CueLamp(state: model.isPaused ? .off : .standby, size: 12)
                VStack(alignment: .leading, spacing: 1) {
                    Text(live.window.name)
                        .font(Theme.condensedBold(26))
                    Text(model.isPaused
                         ? "Live until \(ServiceClock.timeString(live.end)), cues paused"
                         : "Live until \(ServiceClock.timeString(live.end))")
                        .font(Theme.medium(13))
                        .foregroundStyle(model.isPaused ? Theme.dim : Theme.standby)
                }
            } else if let next = model.currentOccurrence {
                CueLamp(state: .off, size: 12)
                VStack(alignment: .leading, spacing: 1) {
                    Text(next.window.name)
                        .font(Theme.condensedBold(26))
                    Text("Opens \(ServiceClock.relative(next.start, from: model.now)). Nothing sends until then.")
                        .font(Theme.medium(13))
                        .foregroundStyle(Theme.dim)
                }
            } else {
                CueLamp(state: .off, size: 12)
                VStack(alignment: .leading, spacing: 1) {
                    Text("No service windows")
                        .font(Theme.condensedBold(26))
                    Text("Add one in Settings so cues know when they're allowed to send.")
                        .font(Theme.medium(13))
                        .foregroundStyle(Theme.dim)
                }
            }
        }
    }

    private var midiOK: Bool? {
        if model.midiError != nil || !model.midiPortOpen { return false }
        return true
    }

    private var midiHelp: String {
        if let e = model.midiError { return e }
        var text = "Receiving on the “\(MIDIListener.portName)” MIDI port. In ProPresenter, choose “\(MIDIListener.portName)” as the MIDI output."
        if model.config.midiListenToOtherSources {
            text += "\nAlso listening to: " + (model.config.midiSourceName ?? (model.midiSources.isEmpty ? "no other sources found" : model.midiSources.joined(separator: ", ")))
        }
        if let last = model.lastMIDI {
            text += "\nLast note: \(last.note) on channel \(last.channel) at \(ServiceClock.timeString(last.date))"
        }
        return text
    }
}
