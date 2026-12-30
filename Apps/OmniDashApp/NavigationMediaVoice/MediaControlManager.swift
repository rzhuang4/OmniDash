import Foundation
import Combine
import MediaPlayer
import UIKit

/// Controls Apple Music / system Now Playing playback and system volume for
/// cockpit buttons, Air Gestures, and voice commands.
final class MediaControlManager: ObservableObject {
    @Published private(set) var trackTitle: String = "未播放音樂"
    @Published private(set) var artistName: String = "點擊播放或揮手切歌"
    @Published private(set) var isPlaying: Bool = false

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var volumeView = MPVolumeView(frame: .zero)
    private var timer: Timer?

    init() {
        refreshNowPlaying()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshNowPlaying()
        }
    }

    deinit {
        timer?.invalidate()
    }

    func refreshNowPlaying() {
        DispatchQueue.main.async {
            if let item = self.player.nowPlayingItem {
                self.trackTitle = item.title ?? "未知曲目"
                self.artistName = item.artist ?? ""
            }
            self.isPlaying = self.player.playbackState == .playing
        }
    }

    func togglePlayPause() {
        if player.playbackState == .playing {
            player.pause()
        } else {
            player.play()
        }
        refreshNowPlaying()
    }

    func nextTrack() {
        player.skipToNextItem()
        refreshNowPlaying()
    }

    func previousTrack() {
        player.skipToPreviousItem()
        refreshNowPlaying()
    }

    func adjustVolume(by delta: Float) {
        DispatchQueue.main.async {
            guard let slider = self.volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider else { return }
            let target = min(1.0, max(0.0, slider.value + delta))
            slider.value = target
        }
    }
}
