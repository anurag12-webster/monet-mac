import AppKit

/// Plays the assigned cue sounds — macOS system alerts or the user's own files.
@MainActor
enum SoundPlayer {
    enum Cue {
        case start, stop, error
    }

    static func play(_ cue: Cue, preferences: Preferences = .shared) {
        guard preferences.soundsEnabled else { return }
        let identifier: String
        switch cue {
        case .start: identifier = preferences.startSoundID
        case .stop: identifier = preferences.stopSoundID
        case .error: identifier = preferences.errorSoundID
        }
        SoundLibrary.shared.play(SoundAsset.parse(identifier), volume: Float(preferences.soundVolume))
    }
}
