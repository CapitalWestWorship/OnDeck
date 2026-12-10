import Foundation
import CoreMIDI

/// On Deck's MIDI input.
///
/// It publishes its own virtual MIDI port named "On Deck". Other apps (ProPresenter, a DAW, a
/// lighting desk) see it in their list of MIDI outputs and send to it directly, so nothing has to
/// be routed through the IAC Driver. Optionally it can also listen to the other MIDI sources on
/// this Mac (the old behavior), but that's off unless turned on in Settings → MIDI.
final class MIDIListener {
    /// Name other apps see in their MIDI output list.
    static let portName = "On Deck"
    /// Name used for the port in the log and "Last note received".
    static let portSourceLabel = "On Deck port"

    /// Called on the main thread: channel (1–16), note, velocity, source name.
    var onNote: ((Int, Int, Int, String) -> Void)?
    /// Called on the main thread whenever devices appear or disappear (other sources only).
    var onSourcesChanged: (([String]) -> Void)?

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var destination = MIDIEndpointRef()
    private var connected: [MIDIEndpointRef] = []
    private var sourceNamesByIndex: [Int: String] = [:]
    private let lock = NSLock()
    private(set) var isRunning = false
    /// True when the "On Deck" port was created and other apps can send to it.
    private(set) var portIsOpen = false
    /// Whether to also listen to every other MIDI source (IAC Driver, keyboards, …).
    private var listensToOtherSources = false

    /// Remembered so ProPresenter keeps its "On Deck" output selected across relaunches.
    private static let uniqueIDKey = "OnDeckMIDIPortUniqueID"

    func start(listenToOtherSources: Bool) -> String? {
        guard !isRunning else { return nil }
        listensToOtherSources = listenToOtherSources

        let clientStatus = MIDIClientCreateWithBlock("On Deck" as CFString, &client) { [weak self] notification in
            if notification.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.connectOtherSources() }
            }
        }
        guard clientStatus == noErr else { return "Couldn't start MIDI (error \(clientStatus))." }

        // 1. Our own port. Other apps send here.
        let destStatus = MIDIDestinationCreateWithBlock(client, Self.portName as CFString, &destination) { [weak self] packetList, _ in
            self?.handle(packetList, source: Self.portSourceLabel)
        }
        if destStatus == noErr {
            portIsOpen = true
            Self.keepStableUniqueID(for: destination)
        }

        // 2. Input port for listening to other sources (only connected when that's turned on).
        let portStatus = MIDIInputPortCreateWithBlock(client, "On Deck Listener" as CFString, &inputPort) { [weak self] packetList, refCon in
            guard let self else { return }
            let index = Int(bitPattern: refCon) - 1
            self.lock.lock()
            let source = self.sourceNamesByIndex[index] ?? "MIDI"
            self.lock.unlock()
            self.handle(packetList, source: source)
        }

        isRunning = true
        connectOtherSources()

        if destStatus != noErr {
            return "Couldn't create the On Deck MIDI port (error \(destStatus))."
        }
        if portStatus != noErr && listenToOtherSources {
            return "Couldn't listen to other MIDI sources (error \(portStatus))."
        }
        return nil
    }

    /// Turn listening to other MIDI sources on or off while running.
    func setListenToOtherSources(_ on: Bool) {
        guard on != listensToOtherSources else { return }
        listensToOtherSources = on
        connectOtherSources()
    }

    /// Every other MIDI source on this Mac (not including On Deck's own port).
    func sourceNames() -> [String] {
        (0..<MIDIGetNumberOfSources()).map { Self.displayName(of: MIDIGetSource($0)) }
    }

    private func connectOtherSources() {
        guard isRunning else { return }
        for endpoint in connected { MIDIPortDisconnectSource(inputPort, endpoint) }
        connected.removeAll()

        var names: [Int: String] = [:]
        let count = MIDIGetNumberOfSources()
        for i in 0..<count {
            let endpoint = MIDIGetSource(i)
            names[i] = Self.displayName(of: endpoint)
            guard listensToOtherSources else { continue }
            // refCon carries the source index (+1 so it's never null)
            let refCon = UnsafeMutableRawPointer(bitPattern: i + 1)
            if MIDIPortConnectSource(inputPort, endpoint, refCon) == noErr {
                connected.append(endpoint)
            }
        }
        lock.lock()
        sourceNamesByIndex = names
        lock.unlock()
        onSourcesChanged?(names.keys.sorted().compactMap { names[$0] })
    }

    private func handle(_ packetList: UnsafePointer<MIDIPacketList>, source: String) {
        var bytes: [UInt8] = []
        for packet in packetList.unsafeSequence() {
            let length = min(Int(packet.pointee.length), 256)
            withUnsafeBytes(of: packet.pointee.data) { raw in
                bytes.append(contentsOf: raw.prefix(length))
            }
        }
        let notes = MIDIParser.noteOns(in: bytes)
        guard !notes.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            for n in notes { self?.onNote?(n.channel, n.note, n.velocity, source) }
        }
    }

    /// Virtual ports get a new random ID each launch unless we set one. Apps like ProPresenter
    /// remember outputs by that ID, so reuse the same one every time.
    private static func keepStableUniqueID(for endpoint: MIDIEndpointRef) {
        let defaults = UserDefaults.standard
        let saved = Int32(truncatingIfNeeded: defaults.integer(forKey: uniqueIDKey))
        if saved != 0, MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, saved) == noErr {
            return
        }
        // No saved ID yet (or it clashed with another device): keep whatever CoreMIDI assigned.
        var assigned: Int32 = 0
        if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &assigned) == noErr, assigned != 0 {
            defaults.set(Int(assigned), forKey: uniqueIDKey)
        }
    }

    private static func displayName(of endpoint: MIDIEndpointRef) -> String {
        var name: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name) == noErr,
           let value = name?.takeRetainedValue() {
            return value as String
        }
        return "MIDI source"
    }
}
