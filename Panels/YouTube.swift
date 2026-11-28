import Foundation
import WebKit
import CryptoKit

/// YouTube focus tools for web panels: skip and hide ads, skip sponsor segments (SponsorBlock), and a video only
/// layout. Runs in its own script world so YouTube's page code cannot see or override it. Each tool is a panel
/// setting and only acts on YouTube pages.
enum YouTubeFocus {
    static let handlerName = "panelsYouTube"

    static func isYouTube(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "youtube.com" || h.hasSuffix(".youtube.com") || h == "youtu.be" || h.hasSuffix("youtube-nocookie.com")
    }

    /// Video id from a watch, shorts, embed or youtu.be address.
    static func videoID(from url: URL?) -> String? {
        guard let url, isYouTube(url.host) else { return nil }
        if url.host?.lowercased() == "youtu.be" { return url.pathComponents.dropFirst().first }
        let parts = url.pathComponents
        if let i = parts.firstIndex(where: { $0 == "shorts" || $0 == "embed" || $0 == "live" }), i + 1 < parts.count { return parts[i + 1] }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
    }

    /// The address with a start time, used to resume a video after a relaunch.
    static func url(_ url: URL, resumingAt seconds: Int) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (c.queryItems ?? []).filter { $0.name != "t" && $0.name != "start" }
        items.append(URLQueryItem(name: "t", value: "\(seconds)s"))
        c.queryItems = items
        return c.url ?? url
    }

    /// The saved address with the video's start time added when it was left part way through.
    static func resumeURL(_ address: String, resume: String?) -> String {
        guard let url = URL(string: address), let id = videoID(from: url),
              let saved = resume, saved.hasPrefix(id + "@"),
              let secs = Int(saved.dropFirst(id.count + 1)), secs > 5 else { return address }
        return self.url(url, resumingAt: secs).absoluteString
    }

    struct Config: Equatable {
        var ads: Bool
        var sponsors: Bool
        var videoOnly: Bool

        init(_ s: PanelSettings) {
            ads = s.ytBlockAds
            sponsors = s.ytSkipSponsors
            videoOnly = s.ytVideoOnly
        }

        var json: String { "{\"ads\":\(ads),\"sponsors\":\(sponsors),\"videoOnly\":\(videoOnly)}" }
    }

    /// Safe to run again: later runs only swap the config.
    static func script(_ c: Config) -> String {
        "window.__panelsYTConfig = \(c.json);\n" + installer
    }

    private static let installer = #"""
    (function () {
      if (!/(^|\.)youtube(-nocookie)?\.com$/.test(location.hostname)) return;
      if (window.__panelsYT) { window.__panelsYT.update(); return; }
      var post = function (m) { try { window.webkit.messageHandlers.panelsYouTube.postMessage(m); } catch (e) {} };
      var ADS = [
        'ytd-ad-slot-renderer', 'ytd-in-feed-ad-layout-renderer', 'ytd-promoted-sparkles-web-renderer',
        'ytd-display-ad-renderer', 'ytd-companion-slot-renderer', 'ytd-action-companion-ad-renderer',
        'ytd-banner-promo-renderer', 'ytd-statement-banner-renderer', 'ytd-player-legacy-desktop-watch-ads-renderer',
        '#player-ads', '#masthead-ad', '.ytp-ad-overlay-container', '.ytp-ad-image-overlay', 'ytd-merch-shelf-renderer',
        "ytd-engagement-panel-section-list-renderer[target-id='engagement-panel-ads']",
        'ytd-rich-item-renderer:has(ytd-ad-slot-renderer)', 'ytd-enforcement-message-view-model'
      ].join(',') + '{display:none!important}';
      var ONLY = [
        // every page: no home feed, no shorts shelves, no end screen or pause suggestions
        "ytd-browse[page-subtype='home'] #contents, ytd-browse[page-subtype='home'] #chips-wrapper{display:none!important}",
        'ytd-reel-shelf-renderer, ytd-rich-shelf-renderer[is-shorts], .ytp-ce-element, .ytp-endscreen-content,' +
          '.ytp-pause-overlay, .ytp-suggested-action, .ytp-cards-teaser{display:none!important}',
        // watch pages: the player fills the panel and nothing else shows
        'html[data-panels-watch], html[data-panels-watch] body{overflow:hidden!important;background:#000!important}',
        'html[data-panels-watch] #masthead-container, html[data-panels-watch] #secondary, html[data-panels-watch] #below,' +
          'html[data-panels-watch] #related, html[data-panels-watch] #comments, html[data-panels-watch] tp-yt-app-drawer,' +
          'html[data-panels-watch] ytd-mini-guide-renderer{display:none!important}',
        'html[data-panels-watch] #full-bleed-container, html[data-panels-watch] #player-container-outer,' +
          'html[data-panels-watch] #player-container-inner, html[data-panels-watch] #player-container,' +
          'html[data-panels-watch] #movie_player{position:fixed!important;inset:0!important;width:100vw!important;' +
          'height:100vh!important;max-width:none!important;max-height:none!important;margin:0!important;' +
          'padding:0!important;z-index:2000!important}'
      ].join('\n');

      var style = document.createElement('style');
      var mount = function () { if (!style.isConnected) (document.head || document.documentElement).appendChild(style); };
      var currentID = null, segments = [], lastReport = 0, wasMuted = null, sizedFor = null;

      var videoID = function () {
        var p = location.pathname, m = p.match(/^\/(shorts|embed|live)\/([^/?#]+)/);
        if (m) return m[2];
        return p === '/watch' ? new URLSearchParams(location.search).get('v') : null;
      };

      var update = function () {
        var c = window.__panelsYTConfig || {};
        style.textContent = (c.ads ? ADS : '') + '\n' + (c.videoOnly ? ONLY : '');
        mount();
        var watch = !!c.videoOnly && location.pathname === '/watch';
        if (watch !== document.documentElement.hasAttribute('data-panels-watch')) {
          document.documentElement.toggleAttribute('data-panels-watch', watch);
          window.dispatchEvent(new Event('resize'));   // the player sizes the video from its box
        }
      };

      var tick = function () {
        var c = window.__panelsYTConfig || {};
        update();
        var player = document.getElementById('movie_player');
        var v = player && player.querySelector('video');
        if (!v) return;
        var ad = player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting');
        if (c.ads && ad) {
          if (wasMuted === null) wasMuted = v.muted;
          v.muted = true;
          if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.2) v.currentTime = v.duration - 0.1;
          var skip = document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button');
          if (skip) skip.click();
          return;
        }
        if (wasMuted !== null) { v.muted = wasMuted; wasMuted = null; }

        var id = videoID();
        if (id !== currentID) {
          currentID = id; segments = []; sizedFor = null;
          if (id && c.sponsors) post({ type: 'segments', videoID: id });
        }
        if (c.videoOnly && sizedFor !== id) { sizedFor = id; window.dispatchEvent(new Event('resize')); }
        if (c.sponsors && segments.length && !v.paused) {
          for (var i = 0; i < segments.length; i++) {
            var s = segments[i];
            if (v.currentTime >= s[0] && v.currentTime < s[1] - 0.3) {
              v.currentTime = s[1];
              post({ type: 'skipped', category: s[2] });
              break;
            }
          }
        }
        var now = Date.now();
        if (id && !v.paused && now - lastReport > 5000) {
          lastReport = now;
          post({ type: 'time', videoID: id, t: Math.floor(v.currentTime), d: Math.floor(v.duration || 0) });
        }
      };

      window.__panelsYT = {
        update: update,
        setSegments: function (id, list) { if (id === currentID) segments = list; },
        segmentCount: function () { return segments.length; }
      };
      update();
      setInterval(tick, 250);
      document.addEventListener('yt-navigate-finish', tick);
    })();
    """#

    // MARK: SponsorBlock

    /// Fetches skip segments for a video. Only the first four characters of the id's SHA-256 go to the server,
    /// so it never learns which video is playing (it returns segments for every video sharing that prefix).
    static func segments(for videoID: String, completion: @escaping ([[Any]]) -> Void) {
        let hash = SHA256.hash(data: Data(videoID.utf8)).map { String(format: "%02x", $0) }.joined()
        var c = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(hash.prefix(4))")!
        c.queryItems = [URLQueryItem(name: "categories", value: "[\"sponsor\",\"selfpromo\",\"interaction\"]")]
        guard let url = c.url else { completion([]); return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let found = parseSegments(data, videoID: videoID)
            DispatchQueue.main.async { completion(found) }
        }.resume()
    }

    /// [[start, end, category]] for `videoID`, skip segments only. Exposed for the self test.
    static func parseSegments(_ data: Data?, videoID: String) -> [[Any]] {
        guard let data, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let entry = list.first { ($0["videoID"] as? String) == videoID }
        let segs = entry?["segments"] as? [[String: Any]] ?? []
        return segs.compactMap { s in
            guard (s["actionType"] as? String ?? "skip") == "skip",
                  let r = s["segment"] as? [Double], r.count == 2, r[1] > r[0] else { return nil }
            return [r[0], r[1], s["category"] as? String ?? "sponsor"]
        }
    }

    static func label(for category: String) -> String {
        switch category {
        case "selfpromo": return "Skipped self promotion"
        case "interaction": return "Skipped a subscribe reminder"
        default: return "Skipped a sponsor"
        }
    }
}

/// One message handler shared by every web view (popups share their opener's content controller, and adding a
/// second handler with the same name raises). Messages are routed to the controller that owns the web view.
final class YouTubeBridge: NSObject, WKScriptMessageHandler {
    static let shared = YouTubeBridge()
    private let owners = NSMapTable<WKWebView, WebController>(keyOptions: .weakMemory, valueOptions: .weakMemory)

    func install(on ucc: WKUserContentController, for controller: WebController) {
        owners.setObject(controller, forKey: controller.webView)
        ucc.removeScriptMessageHandler(forName: YouTubeFocus.handlerName, contentWorld: .defaultClient)
        ucc.add(self, contentWorld: .defaultClient, name: YouTubeFocus.handlerName)
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web = message.webView, let controller = owners.object(forKey: web),
              let body = message.body as? [String: Any] else { return }
        controller.handleYouTube(body)
    }
}
