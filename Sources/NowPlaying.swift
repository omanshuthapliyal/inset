import AppKit
import MediaPlayer

/// Publishes the current video to Control Center / the Now Playing widget and handles media keys
/// (play/pause, next, previous, scrubbing). Needs no permissions.
///
/// Handlers issue explicit play or pause rather than flipping state, so if WebKit also reacts
/// to the same media key the result is still consistent.
@MainActor
final class NowPlaying {
    private weak var player: PlayerController?
    private var artworkID = ""
    private var artwork: MPMediaItemArtwork?

    init(player: PlayerController) {
        self.player = player
        let c = MPRemoteCommandCenter.shared()

        c.playCommand.addTarget { [weak self] _ in self?.main { $0.play() } ?? .commandFailed }
        c.pauseCommand.addTarget { [weak self] _ in self?.main { $0.pause() } ?? .commandFailed }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.main { $0.togglePlay() } ?? .commandFailed }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.main { $0.next() } ?? .commandFailed }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.main { $0.previous() } ?? .commandFailed }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            return self?.main { $0.seek(to: t) } ?? .commandFailed
        }
        c.skipForwardCommand.preferredIntervals = [10]
        c.skipBackwardCommand.preferredIntervals = [10]
        c.skipForwardCommand.addTarget { [weak self] _ in self?.main { $0.seek(by: 10) } ?? .commandFailed }
        c.skipBackwardCommand.addTarget { [weak self] _ in self?.main { $0.seek(by: -10) } ?? .commandFailed }
    }

    /// Remote command callbacks arrive on the main thread; hop explicitly in case that ever changes.
    nonisolated private func main(_ action: @escaping @MainActor (PlayerController) -> Bool) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                guard let p = self.player else { return .commandFailed }
                return action(p) ? .success : .noActionableNowPlayingItem
            }
        }
        DispatchQueue.main.async { [weak self] in
            if let p = self?.player { _ = action(p) }
        }
        return .success
    }

    func update() {
        guard let player, player.current != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        let s = player.status
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.title.isEmpty ? "YouTube" : s.title,
            MPMediaItemPropertyArtist: s.author,
            MPMediaItemPropertyPlaybackDuration: s.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: s.time,
            MPNowPlayingInfoPropertyPlaybackRate: s.isPlaying ? s.rate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let artwork, artworkID == s.videoID { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = s.isPlaying ? .playing : (s.state == 0 ? .stopped : .paused)

        let c = MPRemoteCommandCenter.shared()
        c.nextTrackCommand.isEnabled = !player.queue.isEmpty || (s.playlistLength > 0 && s.playlistIndex < s.playlistLength - 1)
        c.previousTrackCommand.isEnabled = true

        if !s.videoID.isEmpty && s.videoID != artworkID { fetchArtwork(for: s.videoID) }
    }

    private func fetchArtwork(for id: String) {
        artworkID = id
        artwork = nil
        guard let url = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg") else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            let img = image
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.artworkID == id else { return }
                    self.artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                    self.update()
                }
            }
        }.resume()
    }
}
