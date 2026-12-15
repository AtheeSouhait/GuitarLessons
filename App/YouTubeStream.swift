import SwiftUI
import WebKit

// Use the public iframe API. Only playback state crosses this bridge.
@MainActor final class YouTubeStream: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
  let id: String
  private weak var studio: Studio?
  private weak var view: WKWebView?
  private var ready = false
  private var generation = 0
  private var deadline: Task<Void, Never>?

  init(id: String, studio: Studio) {
    self.id = id
    self.studio = studio
  }

  func makePlayer() -> WKWebView {
    if view != nil { stop() }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = []
    config.userContentController.add(self, name: "transport")
    let web = WKWebView(frame: .zero, configuration: config)
    view = web
    web.navigationDelegate = self
    let app = (Bundle.main.bundleIdentifier ?? "com.eranshir.GuitarLessons").lowercased()
    let base = URL(string: "https://\(app)/")!
    web.loadHTMLString(Self.page(id: id), baseURL: base)
    deadline = Task { [weak self] in
      try? await Task.sleep(for: .seconds(18))
      guard !Task.isCancelled, let self, !self.ready else { return }
      self.fail("YouTube did not load. Check your connection.")
    }
    return web
  }

  func detach(_ web: WKWebView) {
    if web === view { stop() }
  }

  func stop() {
    deadline?.cancel()
    ready = false
    view?.configuration.userContentController.removeScriptMessageHandler(forName: "transport")
    view?.navigationDelegate = nil
    view?.pauseAllMediaPlayback(completionHandler: nil)
    view?.stopLoading()
    view = nil
  }

  private func fail(_ reason: String) {
    guard let studio, studio.stream === self else { return }
    studio.streamFailed(reason)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    fail("The YouTube player stopped.")
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    if action.targetFrame?.isMainFrame == false {
      decisionHandler(.allow)
      return
    }
    if action.navigationType == .linkActivated || action.targetFrame == nil {
      if let url = action.request.url, url.scheme == "https" { NSWorkspace.shared.open(url) }
      decisionHandler(.cancel)
      return
    }
    decisionHandler(ready ? .cancel : .allow)
  }

  // Ignore late clock samples from before a seek, pause or lesson change.
  func command(seek: Bool = false) {
    guard let studio, ready, studio.stream === self, let view else { return }
    generation += 1
    let script =
      "control(\(generation), \(seek ? studio.time : -1), \(studio.playing), \(studio.speed))"
    view.evaluateJavaScript(script) { [weak self] _, error in
      if error != nil { self?.fail("YouTube did not respond.") }
    }
  }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard message.frameInfo.isMainFrame, message.webView === view,
      let studio, studio.stream === self, !studio.tabOnly,
      let data = message.body as? [String: Any], let type = data["type"] as? String
    else { return }
    switch type {
    case "ready":
      ready = true
      deadline?.cancel()
      studio.updateRates(data["rates"] as? [Double] ?? [])
      command(seek: true)
    case "error":
      let code = data["code"] as? Int ?? 0
      fail(
        [101, 150].contains(code)
          ? "The owner disabled embedded playback."
          : "YouTube cannot play this video (error \(code)).")
    case "blocked":
      studio.playing = false
    case "stalled":
      guard data["generation"] as? Int == generation, studio.playing else { return }
      fail("YouTube did not start. You can still play the tab.")
    case "sample":
      guard data["generation"] as? Int == generation, let state = data["state"] as? Int,
        let time = data["time"] as? Double, time.isFinite, time >= 0
      else { return }
      if let rates = data["rates"] as? [Double] { studio.updateRates(rates) }
      if let rate = data["rate"] as? Double, rate > 0, rate <= 4, studio.speed != rate {
        studio.speed = rate
      }
      studio.receiveYouTube(state: state, seconds: time)
    default: break
    }
  }

  static func page(id: String) -> String {
    // Only pass a canonical 11-character ID to the player.
    guard id.utf8.count == 11,
      id.range(of: "^[a-zA-Z0-9_-]{11}$", options: .regularExpression) != nil
    else { return "" }
    return """
      <!doctype html><html><head><meta name="referrer" content="strict-origin-when-cross-origin">
      <style>html,body,#player{margin:0;width:100%;height:100%;border:0;background:black;display:block}</style></head>
      <body><div id="player"></div><script>
      const send = message => window.webkit.messageHandlers.transport.postMessage(message);
      let player, generation = 0, pending = null, last = -1, requestedRate = 1;
      let startTimer;
      function control(serial, target, play, rate) {
        clearTimeout(startTimer);
        generation = serial;
        requestedRate = rate;
        const state = player.getPlayerState();
        if (play && (state === -1 || state === 5)) {
          // The iframe can be ready but never leave the unstarted or cued state.
          startTimer = setTimeout(() => {
            if (generation === serial && [-1,5].includes(player.getPlayerState()))
              send({type:'stalled',generation:serial});
          }, 25000);
        }
        if (target >= 0) {
          pending = {target, until:performance.now()+2500};
          if (!play && [-1,5,0].includes(state)) {
            player.cueVideoById({videoId:'\(id)',startSeconds:target});
            return;
          }
          player.seekTo(target,true);
        }
        if (play && state !== 1) player.playVideo();
        if (!play && (state === 1 || state === 3)) player.pauseVideo();
        if (player.getPlaybackRate() !== rate) player.setPlaybackRate(rate);
      }
      function sample(force=false) {
        const state = player.getPlayerState();
        if (!generation || ![0,1,2].includes(state)) return;
        const time = player.getCurrentTime();
        if (!Number.isFinite(time)) return;
        if (pending) {
          if (Math.abs(time-pending.target)>0.35 && performance.now()<pending.until) return;
          pending = null;
        }
        if (!force && state !== 1 && last === time) return;
        last = time;
        send({type:'sample',generation,state,time,rate:player.getPlaybackRate(),
              rates:force ? player.getAvailablePlaybackRates() : null});
      }
      function onYouTubeIframeAPIReady(){
        player = new YT.Player('player',{width:'100%',height:'100%',videoId:'\(id)',
          playerVars:{playsinline:1,controls:1,autoplay:0,origin:location.origin},
          events:{
            onReady:()=>{send({type:'ready',rates:player.getAvailablePlaybackRates()});setInterval(sample,65)},
            onPlaybackRateChange:e=>{requestedRate=e.data;sample(true)},
            onStateChange:e=>{
              if([0,1,2].includes(e.data)) clearTimeout(startTimer);
              if(e.data===1 && player.getPlaybackRate()!==requestedRate) player.setPlaybackRate(requestedRate);
              sample(true)
            },
            onAutoplayBlocked:()=>{clearTimeout(startTimer);send({type:'blocked'})},
            onError:e=>send({type:'error',code:e.data})
          }});
      }
      </script><script src="https://www.youtube.com/iframe_api" onerror="send({type:'error',code:-1})"></script></body></html>
      """
  }
}

struct YouTubePlayer: NSViewRepresentable {
  let stream: YouTubeStream
  func makeNSView(context: Context) -> WKWebView { stream.makePlayer() }
  func updateNSView(_ web: WKWebView, context: Context) {}
  static func dismantleNSView(_ web: WKWebView, coordinator: ()) {
    (web.navigationDelegate as? YouTubeStream)?.detach(web)
  }
}

extension Lesson {
  var streamID: String? {
    guard let id = videoID, id.utf8.count == 11,
      LessonInput.canonicalLink("https://youtu.be/" + id) == "https://youtu.be/" + id
    else { return nil }
    return id
  }

  // Old quick estimates and their Astra revisions can share one opaque file
  // name. Recover the ID from the original before discarding any references.
  static func resolveStreams(_ lessons: [Lesson], directory: URL) -> [Lesson] {
    var links = [String: String]()
    for d in lessons where !d.media.isEmpty {
      let file = URL(fileURLWithPath: d.media).standardizedFileURL
      guard file.deletingLastPathComponent().path == directory.standardizedFileURL.path,
        let id = d.recordingLink.split(separator: "/").last,
        file.deletingPathExtension().lastPathComponent == "youtube-" + id
          || file.deletingPathExtension().lastPathComponent == d.id
      else { continue }
      links[d.media] = String(id)
    }
    return lessons.map { lesson in
      var d = lesson
      if d.streamID == nil { d.videoID = links[d.media] }
      if d.streamID != nil { d.media = "" }
      return d
    }
  }
}

extension Studio {
  var slowRate: Double {
    stream == nil ? 0.6 : rates.min(by: { abs($0 - 0.6) < abs($1 - 0.6) }) ?? 1
  }

  func connectStream(_ id: String) {
    stream?.stop()
    streamError = nil
    rates = [0.5, 0.75, 1]
    if !rates.contains(speed) { speed = 1 }
    stream = YouTubeStream(id: id, studio: self)
  }

  func updateRates(_ offered: [Double]) {
    let supported = offered.filter { $0 > 0 && $0 <= 1 }.sorted()
    guard !supported.isEmpty else { return }
    let options = supported.filter { [0.5, 0.6, 0.75, 1.0].contains($0) }
    if !options.isEmpty, options != rates { rates = options }
    if !offered.contains(speed) { speed = 1 }
  }

  func streamFailed(_ reason: String) {
    switchSource(true, resumePlayback: false)
    streamError = reason
  }

  func receiveYouTube(state: Int, seconds: Double) {
    guard stream != nil, !tabOnly, let lesson else { return }
    if loop && (state == 0 || (state == 1 && seconds >= b - 0.025)) {
      playing = true
      seek(a)
      return
    }
    time = state == 0 ? lesson.duration : min(lesson.duration, seconds)
    if state == 2 && loop && (time < a || time >= b) { loop = false }
    if playing != (state == 1) { playing = state == 1 }
  }
}
