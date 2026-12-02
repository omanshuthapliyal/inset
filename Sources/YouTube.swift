import Foundation

/// A parsed YouTube reference: a video, a playlist, or a video inside a playlist, with an optional start offset.
struct YouTubeMedia: Equatable, Codable {
    var videoID: String?
    var playlistID: String?
    var start: Int?

    /// Stable key used for display and the queue.
    var label: String { videoID ?? "playlist:\(playlistID ?? "?")" }

    var embedURL: URL {
        let path = videoID ?? "videoseries"
        var c = URLComponents(string: "https://www.youtube.com/embed/\(path)")!
        var items = [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "modestbranding", value: "1"),
            URLQueryItem(name: "enablejsapi", value: "1"),
            URLQueryItem(name: "origin", value: PlayerHTML.origin),
        ]
        if let list = playlistID { items.append(URLQueryItem(name: "list", value: list)) }
        if let s = start, s > 0 { items.append(URLQueryItem(name: "start", value: String(s))) }
        c.queryItems = items
        return c.url!
    }

    func watchURL(at seconds: Int? = nil) -> URL {
        var c = URLComponents(string: "https://www.youtube.com/watch")!
        var items: [URLQueryItem] = []
        if let v = videoID { items.append(URLQueryItem(name: "v", value: v)) }
        if let l = playlistID { items.append(URLQueryItem(name: "list", value: l)) }
        if let t = seconds ?? start, t > 0 { items.append(URLQueryItem(name: "t", value: "\(t)s")) }
        if videoID == nil { c.path = "/playlist" }
        c.queryItems = items
        return c.url!
    }
}

enum YouTubeParser {
    private static let idRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{11}$")
    private static let listRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{10,64}$")

    static func isValidID(_ s: String) -> Bool { matches(idRegex, s) }
    static func isValidList(_ s: String) -> Bool { matches(listRegex, s) }

    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Accepts watch?v=, youtu.be/, shorts/, embed/, live/, v/, playlist?list= URLs (with or without scheme)
    /// or a raw 11-character video ID.
    static func parse(_ raw: String) -> YouTubeMedia? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        if isValidID(input) { return YouTubeMedia(videoID: input, playlistID: nil, start: nil) }

        var s = input
        if !s.contains("://") { s = "https://" + s }
        guard let comps = URLComponents(string: s), let host = comps.host?.lowercased() else { return nil }

        let path = comps.path.split(separator: "/").map(String.init)
        let query = comps.queryItems ?? []
        func q(_ name: String) -> String? { query.first { $0.name == name }?.value }
        func hostIs(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

        var id: String?
        if hostIs("youtu.be") {
            id = path.first
        } else if hostIs("youtube.com") || hostIs("youtube-nocookie.com") {
            if let v = q("v") {
                id = v
            } else if path.count >= 2, ["shorts", "embed", "live", "v", "e"].contains(path[0]), path[1] != "videoseries" {
                id = path[1]
            }
        } else {
            return nil
        }

        let video = id.flatMap { isValidID($0) ? $0 : nil }
        // Auto-generated mixes (RD...) are tied to a session and will not load in an embed.
        let list = q("list").flatMap { isValidList($0) && !$0.hasPrefix("RD") ? $0 : nil }
        guard video != nil || list != nil else { return nil }

        var t = q("t") ?? q("start")
        if t == nil, let frag = comps.fragment {
            for part in frag.split(separator: "&") where part.hasPrefix("t=") {
                t = String(part.dropFirst(2))
            }
        }
        return YouTubeMedia(videoID: video, playlistID: list, start: t.flatMap(parseTime))
    }

    /// Parses "90", "90s", "1m30s", "1h2m3s", "1:30", "1:02:03".
    static func parseTime(_ s: String) -> Int? {
        if let n = Int(s) { return n >= 0 ? n : nil }
        if s.contains(":") {
            let parts = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
            return parts.reduce(0) { $0 * 60 + $1! }
        }
        var total = 0
        var num = ""
        var matched = false
        for ch in s.lowercased() {
            if ch.isASCII && ch.isNumber {
                num.append(ch)
                continue
            }
            guard let n = Int(num) else { return nil }
            switch ch {
            case "h": total += n * 3600
            case "m": total += n * 60
            case "s": total += n
            default: return nil
            }
            num = ""
            matched = true
        }
        if !num.isEmpty {
            guard let n = Int(num) else { return nil }
            total += n
            matched = true
        }
        return matched ? total : nil
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let t = Int(seconds)
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

enum PlayerHTML {
    static let origin = "https://localhost"
    static let baseURL = URL(string: origin)!

    /// The iframe itself carries the referrer policy that avoids Error 153. YouTube's IFrame API then
    /// attaches to that existing iframe, so we gain programmatic control without changing how it loads.
    static func page(for media: YouTubeMedia) -> String {
        """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>
          html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
          iframe { position: fixed; inset: 0; width: 100%; height: 100%; border: 0; }
        </style>
        </head>
        <body>
        <iframe id="yt" src="\(media.embedURL.absoluteString)"
                allow="autoplay; encrypted-media; picture-in-picture; fullscreen; clipboard-write"
                allowfullscreen
                referrerpolicy="strict-origin-when-cross-origin"></iframe>
        <script>
        \(bridgeJS)
        </script>
        </body>
        </html>
        """
    }

    private static let bridgeJS = """
        (function () {
          const post = (m) => { try { window.webkit.messageHandlers.inset.postMessage(m); } catch (e) {} };
          let player = null, ready = false;
          function tick() {
            if (!ready) return;
            try {
              const d = player.getVideoData() || {};
              const pl = player.getPlaylist() || [];
              post({ type: 'tick', time: player.getCurrentTime() || 0, duration: player.getDuration() || 0,
                     state: player.getPlayerState(), rate: player.getPlaybackRate() || 1,
                     volume: player.getVolume(), muted: player.isMuted(),
                     videoId: d.video_id || '', title: d.title || '', author: d.author || '',
                     playlistIndex: player.getPlaylistIndex(), playlistLength: pl.length });
            } catch (e) {}
          }
          window.onYouTubeIframeAPIReady = function () {
            player = new YT.Player('yt', { events: {
              onReady: () => {
                ready = true; post({ type: 'ready' }); tick(); setInterval(tick, 1000);
                // WebKit sometimes refuses autoplay (seen while another app was in a call) and the video
                // stays unstarted. A play call from page script is refused too, but one sent by the app
                // counts as a user action, so ask the app to send it.
                const kick = () => {
                  const s = player.getPlayerState();
                  if (s === -1 || s === 5) post({ type: 'autoplayStalled', state: s });
                };
                setTimeout(kick, 1500); setTimeout(kick, 4000);
              },
              onStateChange: () => tick(),
              onPlaybackRateChange: () => tick(),
              onError: (e) => post({ type: 'error', code: e.data })
            }});
          };
          window.inset = {
            cmd: function (name, arg) {
              if (!ready) return false;
              switch (name) {
                case 'play': player.playVideo(); break;
                case 'pause': player.pauseVideo(); break;
                case 'seek': player.seekTo(Math.max(0, arg), true); break;
                case 'seekBy': player.seekTo(Math.max(0, (player.getCurrentTime() || 0) + arg), true); break;
                case 'rate': player.setPlaybackRate(arg); break;
                case 'volume': player.setVolume(arg); if (arg > 0) player.unMute(); break;
                case 'mute': player.mute(); break;
                case 'unmute': player.unMute(); break;
                case 'next': player.nextVideo(); break;
                case 'prev': player.previousVideo(); break;
                default: return false;
              }
              setTimeout(tick, 200);
              return true;
            }
          };
          const s = document.createElement('script');
          s.src = 'https://www.youtube.com/iframe_api';
          s.onerror = () => post({ type: 'apiUnavailable' });
          document.head.appendChild(s);
        })();
        """

    static let placeholder = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
          html, body { margin: 0; width: 100%; height: 100%; background: #0b0b0c; overflow: hidden;
                       font: 13px -apple-system, BlinkMacSystemFont, sans-serif; color: #9a9aa0;
                       display: flex; align-items: center; justify-content: center; text-align: center;
                       -webkit-user-select: none; cursor: default; }
          b { color: #e8e8ea; font-weight: 600; }
          .k { display: inline-block; padding: 1px 6px; border: 1px solid #3a3a40; border-radius: 4px; color: #d0d0d4; }
        </style>
        </head>
        <body>
          <div><b>Inset</b><br><br>Copy a YouTube link, then press <span class="k">&#8963;&#8997;&#8984;V</span><br>
          or click here and press <span class="k">&#8984;V</span>.</div>
        </body>
        </html>
        """
}
