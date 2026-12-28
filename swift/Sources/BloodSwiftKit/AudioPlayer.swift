import AVFoundation
import Foundation

/// Native macOS `AVAudioPlayer` controller for timeline-synchronized audio playback (`work/mix.wav`, `.m4a`, `.mp3`).
@MainActor
public final class BSKAudioPlayer {
    public static let shared = BSKAudioPlayer()

    private var player: AVAudioPlayer?
    private var volume: Float = 1.0

    private init() {}

    public func load(path: String) -> Double {
        stop()
        guard !path.isEmpty else { return -1.0 }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return -1.0 }
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.volume = volume
            p.prepareToPlay()
            self.player = p
            return p.duration
        } catch {
            return -1.0
        }
    }

    public func play(atSec: Double) -> Bool {
        guard let p = player else { return false }
        let maxT = max(0.0, p.duration - 0.005)
        p.currentTime = min(max(0.0, atSec), maxT)
        p.volume = volume
        return p.play()
    }

    public func pause() {
        player?.pause()
    }

    public func seek(sec: Double) {
        guard let p = player else { return }
        let maxT = max(0.0, p.duration - 0.005)
        p.currentTime = min(max(0.0, sec), maxT)
    }

    public func time() -> Double {
        guard let p = player else { return -1.0 }
        return p.currentTime
    }

    public func setVolume(_ vol: Float) {
        volume = min(max(vol, 0.0), 1.0)
        player?.volume = volume
    }

    public func stop() {
        player?.stop()
        player?.currentTime = 0.0
        player = nil
    }
}

// MARK: - Flat C-ABI (@_cdecl("bsk_audio_*")) Exports

@_cdecl("bsk_audio_load")
public func bsk_audio_load(_ pathPtr: UnsafePointer<UInt8>?, _ pathLen: Int) -> Double {
    autoreleasepool {
        guard let pathPtr, pathLen > 0 else { return -1.0 }
        let path = String(decoding: UnsafeBufferPointer(start: pathPtr, count: pathLen), as: UTF8.self)
        return MainActor.assumeIsolated {
            BSKAudioPlayer.shared.load(path: path)
        }
    }
}

@_cdecl("bsk_audio_play")
public func bsk_audio_play(_ atSec: Double) -> UInt8 {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKAudioPlayer.shared.play(atSec: atSec) ? 1 : 0
        }
    }
}

@_cdecl("bsk_audio_pause")
public func bsk_audio_pause() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKAudioPlayer.shared.pause()
        }
    }
}

@_cdecl("bsk_audio_seek")
public func bsk_audio_seek(_ sec: Double) {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKAudioPlayer.shared.seek(sec: sec)
        }
    }
}

@_cdecl("bsk_audio_time")
public func bsk_audio_time() -> Double {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKAudioPlayer.shared.time()
        }
    }
}

@_cdecl("bsk_audio_set_volume")
public func bsk_audio_set_volume(_ vol: Float) {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKAudioPlayer.shared.setVolume(vol)
        }
    }
}

@_cdecl("bsk_audio_stop")
public func bsk_audio_stop() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKAudioPlayer.shared.stop()
        }
    }
}
