import Foundation

// While only waiting for "Hey Larkhand", nothing is sent to speech recognition until there is a sound that could be
// a voice. Loudness is all this looks at.

/// Decides, from loudness alone, whether anyone might be speaking.
struct VoiceGate {
    /// How far above the room a sound must be, in decibels.
    var margin: Float = 6
    /// Never opens below this, however quiet the room.
    var least: Float = -58
    /// How long it stays open after the last sound.
    var hold = 2.5
    /// How fast the idea of how loud the room is may climb, decibels a second.
    var rise: Float = 1.5
    private(set) var isOpen = false
    private(set) var room: Float = -70
    private var quiet = 0.0

    /// `loudness` is one buffer's level in decibels (full scale is 0), `seconds` its length.
    mutating func hear(_ loudness: Float, seconds: Double) -> Bool {
        room = min(loudness, room + rise * Float(seconds))
        if loudness > max(least, room + margin) {
            quiet = 0
            isOpen = true
        } else {
            quiet += seconds
            if quiet >= hold { isOpen = false }
        }
        return isOpen
    }

    mutating func shut() { isOpen = false; quiet = 0 }
}

/// The last moment of sound, so the start of the first word is not lost when the gate opens.
struct PreRoll<Sound> {
    var keep = 1.0
    private var held: [(sound: Sound, seconds: Double)] = []

    mutating func add(_ sound: Sound, seconds: Double) {
        held.append((sound, seconds))
        var total = held.reduce(0) { $0 + $1.seconds }
        while held.count > 1 && total - held[0].seconds >= keep { total -= held.removeFirst().seconds }
    }

    /// Everything held, oldest first, leaving none.
    mutating func take() -> [Sound] {
        defer { held = [] }
        return held.map(\.sound)
    }
}
