import Foundation

/// Works out which service window is live, and when the next one starts.
enum ServiceClock {
    struct Occurrence: Equatable {
        var window: ServiceWindow
        var start: Date
        var end: Date
    }

    /// The window's occurrence on the calendar day containing `day`, if the weekday matches.
    static func occurrence(of window: ServiceWindow, onDayOf day: Date, calendar: Calendar = .current) -> Occurrence? {
        guard window.endMinutes > window.startMinutes else { return nil }
        if let date = window.date {
            guard calendar.isDate(day, inSameDayAs: date) else { return nil }
        } else {
            guard calendar.component(.weekday, from: day) == window.weekday else { return nil }
        }
        let midnight = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .minute, value: window.startMinutes, to: midnight),
              let end = calendar.date(byAdding: .minute, value: window.endMinutes, to: midnight) else { return nil }
        return Occurrence(window: window, start: start, end: end)
    }

    /// The window that is live right now, if any.
    static func live(_ windows: [ServiceWindow], at now: Date, calendar: Calendar = .current) -> Occurrence? {
        windows
            .compactMap { occurrence(of: $0, onDayOf: now, calendar: calendar) }
            .filter { $0.start <= now && now < $0.end }
            .sorted { $0.start < $1.start }
            .first
    }

    /// The next window that starts after `now`: weekly ones up to 8 days ahead, one-time ones on their date.
    static func next(_ windows: [ServiceWindow], after now: Date, calendar: Calendar = .current) -> Occurrence? {
        var found: [Occurrence] = []
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            for w in windows where !w.isOneTime {
                if let o = occurrence(of: w, onDayOf: day, calendar: calendar), o.start > now {
                    found.append(o)
                }
            }
        }
        for w in windows {
            if let date = w.date, let o = occurrence(of: w, onDayOf: date, calendar: calendar), o.start > now {
                found.append(o)
            }
        }
        return found.sorted { $0.start < $1.start }.first
    }

    /// True for a one-time service whose date has already passed.
    static func isPast(_ window: ServiceWindow, now: Date, calendar: Calendar = .current) -> Bool {
        guard let date = window.date, let o = occurrence(of: window, onDayOf: date, calendar: calendar) else { return false }
        return o.end < now
    }

    /// Live window if there is one, otherwise the next one. Used to decide whose roster to show.
    static func current(_ windows: [ServiceWindow], at now: Date, calendar: Calendar = .current) -> Occurrence? {
        live(windows, at: now, calendar: calendar) ?? next(windows, after: now, calendar: calendar)
    }

    static func cue(_ cue: Cue, appliesTo window: ServiceWindow) -> Bool {
        cue.windowIDs.isEmpty || cue.windowIDs.contains(window.id)
    }

    // MARK: Formatting

    static let weekdayNames = Calendar.current.weekdaySymbols          // Sunday…
    static let shortWeekdayNames = Calendar.current.shortWeekdaySymbols // Sun…

    static func timeString(minutes: Int) -> String {
        var comps = DateComponents()
        comps.hour = minutes / 60
        comps.minute = minutes % 60
        let date = Calendar.current.date(from: comps) ?? Date()
        return timeFormatter.string(from: date)
    }

    static func timeString(_ date: Date) -> String { timeFormatter.string(from: date) }

    static func describe(_ w: ServiceWindow) -> String {
        let times = "\(timeString(minutes: w.startMinutes))–\(timeString(minutes: w.endMinutes))"
        if let date = w.date {
            return "\(oneTimeDateFormatter.string(from: date)) \(times)"
        }
        let day = shortWeekdayNames[(w.weekday - 1 + 7) % 7]
        return "Every \(day) \(times)"
    }

    private static let oneTimeDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE MMM d")
        return f
    }()

    /// "in 25 min", "in 3 hr", "Sunday"
    static func relative(_ date: Date, from now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "in \(max(minutes, 1)) min" }
        if minutes < 60 * 12 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "in \(h) hr" : "in \(h) hr \(m) min"
        }
        let cal = Calendar.current
        let day = weekdayNames[cal.component(.weekday, from: date) - 1]
        return "\(day) at \(timeString(date))"
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()
}

/// Turns what people type or what Planning Center stores into +15555550123.
enum PhoneNumber {
    static func e164(_ raw: String, defaultCountryCode: String = "1") -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let digits = trimmed.filter(\.isNumber)
        if trimmed.hasPrefix("+") {
            return digits.count >= 8 ? "+" + digits : nil
        }
        if digits.count == 10 { return "+" + defaultCountryCode + digits }
        if digits.count == 11, digits.hasPrefix(defaultCountryCode) { return "+" + digits }
        return nil
    }
}

/// Pulls note-on messages out of raw MIDI bytes (handles running status).
enum MIDIParser {
    struct NoteOn: Equatable {
        var channel: Int   // 1–16
        var note: Int
        var velocity: Int
    }

    static func noteOns(in bytes: [UInt8]) -> [NoteOn] {
        var result: [NoteOn] = []
        var status: UInt8 = 0
        var data: [UInt8] = []
        for b in bytes {
            if b >= 0xF8 { continue }               // real-time bytes can appear anywhere
            if b & 0x80 != 0 {                      // status byte
                status = b >= 0xF0 ? 0 : b
                data.removeAll()
                continue
            }
            guard status != 0 else { continue }
            data.append(b)
            let kind = status & 0xF0
            let needed = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
            if data.count == needed {
                if kind == 0x90, data[1] > 0 {
                    result.append(NoteOn(channel: Int(status & 0x0F) + 1, note: Int(data[0]), velocity: Int(data[1])))
                }
                data.removeAll()                    // keep status for running status
            }
        }
        return result
    }

    private static let pitchNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    /// "C3" for note 60 when middle C is C3; "C4" when it's C4.
    static func noteName(_ note: Int, middleCOctave: Int = 3) -> String {
        let octave = note / 12 - (5 - middleCOctave)
        return "\(pitchNames[note % 12])\(octave)"
    }

    /// Accepts "60", "C3", "c#2", "Db4", "F♯-1". Returns nil if it isn't a note 0–127.
    static func parseNote(_ text: String, middleCOctave: Int = 3) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if let n = Int(t) { return (0...127).contains(n) ? n : nil }
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var chars = Array(t.uppercased())
        guard let first = chars.first, let base = letters[first] else { return nil }
        chars.removeFirst()
        var pitch = base
        if let accidental = chars.first {
            if accidental == "#" || accidental == "♯" { pitch += 1; chars.removeFirst() }
            else if accidental == "B" || accidental == "♭" { pitch -= 1; chars.removeFirst() }
        }
        guard let octave = Int(String(chars)) else { return nil }
        let note = (octave + 5 - middleCOctave) * 12 + pitch
        return (0...127).contains(note) ? note : nil
    }
}
