import Foundation
import CoreMIDI

/// Listens to every MIDI source on this Mac (including the IAC Driver bus ProPresenter sends to)
/// and reports note-on messages.
final class MIDIListener {
    /// Called on the main thread: channel (1–16), note, velocity, source name.
    var onNote: ((Int, Int, Int, String) -> Void)?
    /// Called on the main thread whenever devices appear or disappear.
    var onSourcesChanged: (([String]) -> Void)?

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var connected: [MIDIEndpointRef] = []
    private var sourceNamesByIndex: [Int: String] = [:]
    private let lock = NSLock()
    private(set) var isRunning = false

    func start() -> String? {
        guard !isRunning else { return nil }
        let clientStatus = MIDIClientCreateWithBlock("On Deck" as CFString, &client) { [weak self] notification in
            if notification.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.connectAllSources() }
            }
        }
        guard clientStatus == noErr else { return "Couldn't start MIDI (error \(clientStatus))." }

        let portStatus = MIDIInputPortCreateWithBlock(client, "On Deck Input" as CFString, &inputPort) { [weak self] packetList, refCon in
            self?.handle(packetList, refCon: refCon)
        }
        guard portStatus == noErr else { return "Couldn't open a MIDI input (error \(portStatus))." }

        isRunning = true
        connectAllSources()
        return nil
    }

    func sourceNames() -> [String] {
        (0..<MIDIGetNumberOfSources()).map { Self.displayName(of: MIDIGetSource($0)) }
    }

    private func connectAllSources() {
        guard isRunning else { return }
        for endpoint in connected { MIDIPortDisconnectSource(inputPort, endpoint) }
        connected.removeAll()

        var names: [Int: String] = [:]
        let count = MIDIGetNumberOfSources()
        for i in 0..<count {
            let endpoint = MIDIGetSource(i)
            names[i] = Self.displayName(of: endpoint)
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

    private func handle(_ packetList: UnsafePointer<MIDIPacketList>, refCon: UnsafeMutableRawPointer?) {
        let index = Int(bitPattern: refCon) - 1
        lock.lock()
        let source = sourceNamesByIndex[index] ?? "MIDI"
        lock.unlock()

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

    private static func displayName(of endpoint: MIDIEndpointRef) -> String {
        var name: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name) == noErr,
           let value = name?.takeRetainedValue() {
            return value as String
        }
        return "MIDI source"
    }
}
