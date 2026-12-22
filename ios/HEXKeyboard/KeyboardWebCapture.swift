import Foundation
import UIKit
import WebKit

/// What the page timed while starting (wall clock): the device list, the first
/// getUserMedia, the stream kept (after a second one for the chosen microphone) and the
/// audio context running.
struct CaptureSteps {
    var listedAt: TimeInterval?
    var openedAt: TimeInterval?
    var microphoneAt: TimeInterval?
    var audioAt: TimeInterval?
}

/// One in-keyboard start, from the Hex key's touch-down (or the start call without one) to
/// the first audio, as one probe log line. Times are wall clock, so a web view or page made
/// before the touch reads negative.
@MainActor
struct CaptureTimeline {
    let pressedAt: TimeInterval
    let requestedAt: TimeInterval
    private var stages: [(String, TimeInterval?)] = []
    private var bufferSeconds: TimeInterval = 4096.0 / 48_000

    init(pressedAt: TimeInterval, requestedAt: TimeInterval) {
        self.pressedAt = pressedAt
        self.requestedAt = requestedAt
    }

    mutating func noteStarted(capture: KeyboardWebCapture, steps: CaptureSteps, sampleRate: Double, bufferFrames: Double = 1024) {
        bufferSeconds = bufferFrames / max(8_000, sampleRate)
        stages = [
            ("start", requestedAt),
            ("web view", capture.createdAt),
            ("page", capture.loadedAt),
            ("script", capture.scriptAt),
            ("devices", steps.listedAt),
            ("getUserMedia", steps.openedAt),
            ("microphone", steps.microphoneAt),
            ("audio", steps.audioAt),
            ("started", Date().timeIntervalSince1970),
        ]
    }

    /// The line for the first buffer, which holds the 4,096 samples before it.
    func firstBuffer(at time: TimeInterval) -> String {
        func ms(_ t: TimeInterval?) -> String {
            guard let t else { return "-" }
            let value = Int(((t - pressedAt) * 1000).rounded())
            return value >= 0 ? "+\(value)" : "\(value)"
        }
        let steps = (stages + [("first buffer", time)]).map { "\($0.0) \(ms($0.1))" }.joined(separator: ", ")
        return "first audio \(ms(time - bufferSeconds)) ms after touch-down (\(steps))"
    }
}

/// A Hex-key start through a warm Hex session (Keep mic warm): from touch-down to Hex's
/// recorder running, logged once the keyboard sees it.
struct WarmStartTimeline {
    let jobID: String
    let pressedAt: TimeInterval
    let sentAt: TimeInterval

    /// Logs and returns true once the snapshot shows this job recording, or gives up after 10 s.
    func observe(_ snapshot: KeyboardSnapshot, now: TimeInterval) -> Bool {
        if snapshot.state == .recording, snapshot.jobID == jobID {
            func ms(_ t: TimeInterval?) -> String { t.map { "+\(Int((($0 - pressedAt) * 1000).rounded()))" } ?? "-" }
            KeyboardProbeLog.shared.write(
                "warm start: recorder running \(ms(snapshot.recordingStartedAt)) ms after touch-down (sent \(ms(sentAt)), seen \(ms(now)))"
            )
            return true
        }
        return now - sentAt > 10
    }
}

@MainActor
final class KeyboardWebCapture: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Event {
        case started(sampleRate: Double, bufferFrames: Double, device: String, steps: CaptureSteps)
        case samples(Data, peak: Float)
        /// The page's audio context or microphone track changed (`KeyboardCapturePageState`).
        case state(KeyboardCapturePageState)
        /// What the page found WebKit able to do, as it loads: Lockdown Mode leaves the keyboard
        /// with no microphone at all (`KeyboardCaptureAvailability`).
        case capability(KeyboardWebCaptureCapability)
        case stopped
        case loaded
        case failed(String)
        case processTerminated
    }

    var onEvent: ((Event) -> Void)?
    private let webView: WKWebView
    private(set) var isLoaded = false
    private var startWhenLoaded = false
    private var capturing = false
    private var stopWaiters: [() -> Void] = []
    private(set) var isTornDown = false

    /// The stopped message follows track.stop and AudioContext.close. If WebKit hangs,
    /// destroy its page before releasing the session rather than racing a live microphone.
    func afterStopped(_ completion: @escaping () -> Void) {
        guard capturing else { completion(); return }
        stopWaiters.append(completion)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            guard !stopWaiters.isEmpty else { return }
            tearDown()
        }
    }

    /// How a stalled start's error begins (`hexStart`): the keyboard tries once more with a new
    /// page (`KeyboardLocalDictation.restartCapture`) rather than showing it.
    static let stalledPrefix = "Stalled"
    /// The view the web view is in, for the page that replaces it.
    var host: UIView? { webView.superview }

    private func didStop() {
        capturing = false
        let waiters = stopWaiters
        stopWaiters.removeAll()
        waiters.forEach { $0() }
    }
    /// When the web view was made, its page loaded and the page last asked to start (wall clock).
    let createdAt = Date().timeIntervalSince1970
    private(set) var loadedAt: TimeInterval?
    private(set) var scriptAt: TimeInterval?

    init(host: UIView) {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakMessageHandler(self), name: "hex")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isUserInteractionEnabled = false
        webView.alpha = 0.02
        host.addSubview(webView)
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://keyboard.hex.local/"))
    }

    private var microphone: String?
    private var builtInFallback = true
    private var voiceIsolation = false
    /// How long the page waits for its audio context to run, then for the first audio, before it
    /// reports a stall; 0 leaves both to the keyboard's watchdog.
    private var stallAfter: TimeInterval = 0
    /// The page was asked to keep its microphone open after the last stop (`stop(lingerFor:)`).
    private(set) var isLingering = false
    /// What a start reusing a lingering microphone sends from before it (seconds): the touch
    /// and the tap's own time, so speech that begins with the tap is kept.
    static let reuseLeadIn: TimeInterval = 0.35
    private static func encodeLabel(_ microphone: String?) -> String {
        microphone
            .flatMap { try? JSONEncoder().encode($0) }
            .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    /// Opens the microphone without recording (Mic on with keyboard) and keeps it open for
    /// `duration`, or until a start reuses it; any stop, `detach` or `tearDown` closes it.
    /// Only on a loaded page: the caller asks again once it loads, checking again then.
    func standby(microphone: String?, builtInFallback: Bool, voiceIsolation: Bool, for duration: TimeInterval) {
        guard !capturing, !isTornDown, isLoaded else { return }
        isLingering = true
        let label = Self.encodeLabel(microphone)
        webView.evaluateJavaScript("hexStandby(\(label), \(builtInFallback), \(voiceIsolation), \(Int(duration * 1000)))")
    }

    /// Records from the input labelled `microphone` (`KeyboardLocalDictation.microphone(for:)`),
    /// else, with `builtInFallback`, the iPhone's own microphone, else WebKit's default.
    /// With `voiceIsolation` (Labs › Voice isolation) the page asks WebKit for echo
    /// cancellation and noise suppression, as iOS's voice processing does; off it asks for
    /// neither, exactly as before.
    func start(microphone: String?, builtInFallback: Bool, voiceIsolation: Bool, stallAfter: TimeInterval) {
        capturing = true
        isLingering = false
        self.microphone = microphone
        self.builtInFallback = builtInFallback
        self.voiceIsolation = voiceIsolation
        self.stallAfter = stallAfter
        guard isLoaded else {
            startWhenLoaded = true
            return
        }
        scriptAt = Date().timeIntervalSince1970
        let label = Self.encodeLabel(microphone)
        let leadIn = Int(Self.reuseLeadIn * 1000)
        webView.evaluateJavaScript("hexStart(\(label), \(builtInFallback), \(voiceIsolation), \(leadIn), 0, undefined, \(Int(stallAfter * 1000)))")
    }

    func attach(to host: UIView) {
        if webView.superview !== host {
            host.addSubview(webView)
        }
    }

    func detach() {
        startWhenLoaded = false
        // A keyboard that hides never leaves the microphone open behind it, including one a
        // standby is still opening (the page cancels that open on any stop).
        if !capturing, isLoaded { stop(discardPendingBuffer: true) }
        webView.removeFromSuperview()
    }

    /// Stops the capture. With `lingerFor`, the page keeps the microphone and its audio context
    /// open that long (unless anything about them changed), so the next start reuses them
    /// instead of opening the microphone again, which took long enough to lose the first word.
    /// Any other stop, or `detach`, closes them.
    func stop(discardPendingBuffer: Bool = false, lingerFor: TimeInterval = 0) {
        startWhenLoaded = false
        let linger = discardPendingBuffer ? 0 : Int(max(0, lingerFor) * 1000)
        isLingering = linger > 0
        webView.evaluateJavaScript("hexStop(\(discardPendingBuffer), \(linger))")
    }

    #if targetEnvironment(simulator)
    func evaluate(_ script: String) {
        webView.evaluateJavaScript(script)
    }
    #endif

    /// Takes the web view out of the keyboard, after its content process ended, so it doesn't
    /// stay behind next to the new one the next dictation makes.
    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        isLingering = false
        webView.evaluateJavaScript("hexStop(true)")
        webView.loadHTMLString("", baseURL: nil)
        didStop()
        onEvent = nil
        startWhenLoaded = false
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "hex")
        webView.removeFromSuperview()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        loadedAt = Date().timeIntervalSince1970
        onEvent?(.loaded)
        if startWhenLoaded {
            startWhenLoaded = false
            start(
                microphone: microphone,
                builtInFallback: builtInFallback,
                voiceIsolation: voiceIsolation,
                stallAfter: stallAfter
            )
        }
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoaded = false
        isLingering = false
        didStop()
        onEvent?(.processTerminated)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "started":
            onEvent?(.started(
                sampleRate: (body["rate"] as? Double) ?? 16_000,
                bufferFrames: (body["frames"] as? Double) ?? 1024,
                device: (body["device"] as? String) ?? "unknown",
                steps: CaptureSteps(
                    listedAt: (body["listed"] as? Double).map { $0 / 1000 },
                    openedAt: (body["opened"] as? Double).map { $0 / 1000 },
                    microphoneAt: (body["mic"] as? Double).map { $0 / 1000 },
                    audioAt: (body["audio"] as? Double).map { $0 / 1000 }
                )
            ))
        case "pcm":
            guard let encoded = body["data"] as? String, let data = Data(base64Encoded: encoded) else { return }
            onEvent?(.samples(data, peak: Float((body["peak"] as? Double) ?? 0)))
        case "state":
            onEvent?(.state(KeyboardCapturePageState(
                cause: (body["cause"] as? String) ?? "unknown",
                context: (body["context"] as? String) ?? "unknown",
                muted: (body["muted"] as? Bool) ?? false,
                ended: (body["ended"] as? Bool) ?? false,
                at: ((body["at"] as? Double) ?? 0) / 1000
            )))
        case "capability":
            onEvent?(.capability(KeyboardWebCaptureCapability(
                hasGetUserMedia: (body["mic"] as? Bool) ?? false,
                hasAudioContext: (body["audio"] as? Bool) ?? false
            )))
        case "stopped":
            didStop()
            onEvent?(.stopped)
        case "lingerEnded":
            isLingering = false
            KeyboardCaptureTrace.shared.write("microphone closed: \((body["why"] as? String) ?? "closed")")
            KeyboardProbeLog.shared.write("microphone closed: \((body["why"] as? String) ?? "closed")")
        case "standby":
            // A standby that replaced one opened for another input or option follows that
            // one's lingerEnded: the microphone is open again.
            isLingering = !capturing
            let ms = Int((((body["audio"] as? Double) ?? 0) - ((body["listed"] as? Double) ?? 0)).rounded())
            KeyboardProbeLog.shared.write("microphone open with the keyboard (\(ms) ms) from \((body["device"] as? String) ?? "unknown")")
        case "trace":
            KeyboardCaptureTrace.shared.write("page: \((body["step"] as? String) ?? "unknown")")
        case "error":
            onEvent?(.failed((body["message"] as? String) ?? "unknown"))
        default:
            break
        }
    }

    private static let page = """
    <!doctype html><meta charset="utf-8"><script>
    let ctx, stream, source, node, running = false, generation = 0, revive = null, hasPermissionLabels = false;
    // After a stop asked to linger (`hexStop`), the microphone and context stay open: `lingering`
    // holds what they were opened for and the timer that closes them, and `held` the newest
    // audio since that stop (at most a second), which a start reusing them sends first.
    let lingering = null, held = [], heldSamples = 0, frames = 1024, openedFor = null;
    // A standby open in progress (`hexStandby`), which a start waits for and then reuses.
    // `stops` counts `hexStop` calls: a start or standby that waited through one goes no further.
    let standbyOpening = null, stops = 0;
    // When the processor last handed over audio, and whether the running capture has sent any.
    let heardAt = 0, sentAudio = false;
    // Where the last start found each input (`chosenMicrophone`), so the next one asks for it
    // directly instead of listing the devices first.
    const knownInputs = {};
    // A headset or USB microphone coming or going can change which input a label finds.
    if (navigator.mediaDevices) navigator.mediaDevices.ondevicechange = () => { for (const k in knownInputs) delete knownInputs[k]; };
    // A stop waiting for the buffer the processor still holds (`hexStop`), and its end, which a
    // new start waits for.
    let flushed = null, stopping = null;
    // For opening the microphone again (`heal`): the capture's constraints, when its track went
    // muted, the next try and its back-off, and the state the keyboard last heard (`report`).
    let constraints = null, mutedAt = 0, reopening = false, nextReopen = 0, backoff = 1000, reported = "";
    const post = (m) => webkit.messageHandlers.hex.postMessage(m);
    // Lockdown Mode leaves WebKit without getUserMedia and the Web Audio API, which no keyboard
    // API reports: the keyboard asks here, once per page, and says why a dictation can't start.
    post({ type: "capability", mic: !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia), audio: typeof AudioContext !== "undefined" });
    // Where a start or stop got to, for the keyboard's timing log.
    const trace = (step) => post({ type: "trace", step });
    // WebKit can leave an audio context's promise unanswered: waits at most `ms` for it, and
    // says whether it answered. A failure still throws.
    const within = (promise, ms) => new Promise((resolve, reject) => {
      const timer = setTimeout(() => resolve(false), ms);
      promise.then(() => { clearTimeout(timer); resolve(true); }, (e) => { clearTimeout(timer); reject(e); });
    });
    const release = (s, c) => {
      if (s) s.getTracks().forEach((t) => t.stop());
      if (c) c.close().catch(() => {});
    };
    const base = { channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: false };
    // Labs › Voice isolation: WebKit's own voice processing, like iOS's voice modes.
    const isolated = { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: false };
    // The input named `label`, else (with `builtIn`) the iPhone's own. Labels stay empty
    // until this page has had the microphone once.
    async function chosenMicrophone(label, builtIn) {
      const inputs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === "audioinput");
      const found = (label && inputs.find((d) => d.label === label))
        || (builtIn && inputs.find((d) => /iphone|ipad|built-in/i.test(d.label)));
      return found ? found.deviceId : null;
    }
    const track = () => stream && stream.getAudioTracks()[0];
    // Tells the keyboard the context's state and the track's whenever either changes, so it
    // doesn't take an interrupted capture's silence for the end of the dictation.
    function report(cause) {
      if (!running || !ctx) return;
      const t = track();
      const state = { context: ctx.state, muted: !!(t && t.muted), ended: !t || t.readyState === "ended" };
      const key = state.context + state.muted + state.ended;
      if (key === reported && cause === "check") return;
      reported = key;
      post({ type: "state", cause, ...state, at: Date.now() });
    }
    function listen(t) {
      t.onmute = () => { if (t === track()) mutedAt = Date.now(); if (lingering) endLinger("muted"); report("mute"); };
      t.onunmute = () => report("unmute");
      t.onended = () => { if (lingering) endLinger("ended"); report("ended"); };
    }
    // A lingering microphone is reused only while it is still live, its context running and its
    // audio still coming (a buffer every 64-85 ms): one gone silent is opened again instead.
    function reusable(key) {
      const t = track();
      return !!(lingering && lingering.key === key && ctx && ctx.state === "running" && t && t.readyState === "live" && !t.muted && Date.now() - heardAt < 500);
    }
    // Closes a lingering microphone and its context.
    function endLinger(why) {
      if (!lingering) return;
      clearTimeout(lingering.timer);
      lingering = null;
      held = [];
      heldSamples = 0;
      try { node && node.disconnect(); source && source.disconnect(); } catch (e) {}
      if (stream) stream.getTracks().forEach((t) => t.stop());
      if (ctx) ctx.close().catch(() => {});
      ctx = stream = source = node = constraints = openedFor = null;
      post({ type: "lingerEnded", why: why || "closed" });
    }
    function encode(pcm) {
      const bytes = new Uint8Array(pcm.buffer, pcm.byteOffset, pcm.byteLength);
      let binary = "";
      for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
      return btoa(binary);
    }
    // iOS gives the audio session to other sounds (a notification, an alarm, a call): WebKit
    // interrupts or suspends the context and mutes the track, may end it, and may leave either
    // so once the sound is over; the page then sends nothing. Every 250 ms: resume a context
    // that isn't running, then open the microphone again for a track that ended or stayed muted
    // 3 s, trying again after 1, 2, 4, then every 8 s. The same dictation carries on.
    function heal() {
      if (!running || !ctx) return;
      report("check");
      if (ctx.state !== "running") {
        if (ctx.state !== "closed") ctx.resume().catch(() => {});
        return;
      }
      const t = track();
      const ended = !t || t.readyState === "ended";
      if (!ended && !(t.muted && Date.now() - mutedAt >= 3000)) return;
      if (reopening || Date.now() < nextReopen) return;
      reopen(ended ? "ended" : "muted");
    }
    async function reopen(why) {
      reopening = true;
      const start = generation;
      report("opening the microphone again, track " + why);
      try {
        const s = await navigator.mediaDevices.getUserMedia(constraints);
        if (start !== generation || !running) return release(s);
        const old = stream;
        try { source.disconnect(); } catch (e) {}
        stream = s;
        source = ctx.createMediaStreamSource(s);
        source.connect(node);
        listen(track());
        mutedAt = Date.now();
        if (!track().muted) backoff = 1000;
        release(old);
        report("microphone opened again");
      } catch (error) {
        report("opening the microphone again failed: " + ((error && error.name) || String(error)));
      } finally {
        reopening = false;
        nextReopen = Date.now() + backoff;
        backoff = Math.min(8000, backoff * 2);
      }
    }
    // Mic on with keyboard: opens the microphone without recording, kept open `lingerMs` (or
    // refreshed if it already is), so the next start reuses it.
    async function hexStandby(label, builtIn, voiceIsolation, lingerMs) {
      const entry = stops;
      while (stopping) await stopping;
      if (standbyOpening) await standbyOpening;
      // Stopped meanwhile (the keyboard hiding): it stays closed.
      if (running || stops !== entry) return;
      const key = JSON.stringify([label, !!builtIn, !!voiceIsolation]);
      if (reusable(key)) {
        clearTimeout(lingering.timer);
        lingering.timer = setTimeout(() => endLinger("timeout"), lingerMs);
        return;
      }
      standbyOpening = hexStart(label, builtIn, voiceIsolation, 0, lingerMs, entry);
      try { await standbyOpening; } finally { standbyOpening = null; }
    }
    // A capture that says it is running and sends nothing: the keyboard is told, to try once more
    // with a new page. One another sound interrupted is `heal`'s.
    function watchFirstAudio(start, stallMs) {
      if (!stallMs) return;
      setTimeout(() => {
        const t = track();
        if (start !== generation || !running || sentAudio || !ctx || ctx.state !== "running" || !t || t.muted || t.readyState !== "live") return;
        post({ type: "error", message: "Stalled: no audio from an open microphone" });
      }, stallMs);
    }
    async function hexStart(label, builtIn, voiceIsolation, leadInMs = 0, standbyMs = 0, entry = stops, stallMs = 1500) {
      while (stopping) await stopping;
      if (!standbyMs && standbyOpening) await standbyOpening;
      // A stop while this waited (a slide off the Hex key, the keyboard hiding) ends it here.
      if (running || stops !== entry) return;
      const key = JSON.stringify([label, !!builtIn, !!voiceIsolation]);
      if (reusable(key)) {
        // The microphone is still open from the last dictation: start now, with what it heard
        // just before this start.
        clearTimeout(lingering.timer);
        lingering = null;
        running = true;
        sentAudio = false;
        const start = ++generation;
        trace("reusing the open microphone");
        const now = Date.now();
        post({ type: "started", rate: ctx.sampleRate, frames, device: track().label, listed: now, opened: now, mic: now, audio: now });
        const wanted = Math.floor((leadInMs / 1000) * ctx.sampleRate);
        const chunks = [];
        let total = 0;
        for (let i = held.length - 1; i >= 0 && total < wanted; i--) {
          chunks.unshift(held[i]);
          total += held[i].length;
        }
        held = [];
        heldSamples = 0;
        if (total > 0) {
          const lead = new Int16Array(Math.min(total, wanted));
          let offset = lead.length;
          for (let i = chunks.length - 1; i >= 0 && offset > 0; i--) {
            const c = chunks[i];
            const n = Math.min(c.length, offset);
            lead.set(c.subarray(c.length - n), offset - n);
            offset -= n;
          }
          let peak = 0;
          for (let i = 0; i < lead.length; i++) peak = Math.max(peak, Math.abs(lead[i]) / 0x8000);
          post({ type: "pcm", data: encode(lead), peak });
          sentAudio = true;
        }
        revive = setInterval(heal, 250);
        watchFirstAudio(start, stallMs);
        return;
      }
      endLinger("changed");
      running = true;
      sentAudio = false;
      trace(standbyMs ? "opening the microphone, standby" : "opening the microphone");
      // A hexStop while this start waits (a slide off the Hex key right after touch-down)
      // makes it stale: it releases what it opened instead of going on.
      const start = ++generation;
      const stale = () => start !== generation;
      const audio = voiceIsolation ? isolated : base;
      let s = null, c = null;
      try {
        const choosing = !!label || builtIn;
        const inputKey = JSON.stringify([label, !!builtIn]);
        let id = null;
        // The input the last start found for this choice, asked for directly; if it has gone,
        // look it up as before.
        if (choosing && knownInputs[inputKey]) {
          try {
            s = await navigator.mediaDevices.getUserMedia({ audio: { ...audio, deviceId: { exact: knownInputs[inputKey] } } });
            id = knownInputs[inputKey];
          } catch (e) {
            delete knownInputs[inputKey];
            s = null;
          }
          if (stale()) return release(s);
        }
        if (!s && choosing && hasPermissionLabels) id = await chosenMicrophone(label, builtIn);
        if (stale()) return;
        const listed = Date.now();
        if (!s) s = await navigator.mediaDevices.getUserMedia({ audio: id ? { ...audio, deviceId: { exact: id } } : audio });
        if (stale()) return release(s);
        hasPermissionLabels = true;
        const opened = Date.now();
        const openedTrack = s.getAudioTracks()[0];
        const openedLabel = (openedTrack && openedTrack.label) || "";
        const alreadyMatches = label ? openedLabel === label : (builtIn && /iphone|ipad|built-in/i.test(openedLabel));
        if (choosing && !id && !alreadyMatches) {
          id = await chosenMicrophone(label, builtIn);
          if (stale()) return release(s);
          if (id && openedTrack && openedTrack.getSettings().deviceId !== id) {
            s.getTracks().forEach((t) => t.stop());
            s = await navigator.mediaDevices.getUserMedia({ audio: { ...audio, deviceId: { exact: id } } });
            if (stale()) return release(s);
          }
        }
        const finalTrack = s.getAudioTracks()[0];
        const finalDeviceId = id || (finalTrack && finalTrack.getSettings().deviceId) || null;
        // Kept only for the input asked for: a label that wasn't found falls back to the
        // iPhone's microphone, which mustn't stand in for it once it is plugged in.
        const finalLabel = (finalTrack && finalTrack.label) || "";
        const isChosen = label ? finalLabel === label : /iphone|ipad|built-in/i.test(finalLabel);
        if (choosing && finalDeviceId && isChosen) knownInputs[inputKey] = finalDeviceId;
        const mic = Date.now();
        trace("microphone open");
        try { c = new AudioContext({ sampleRate: 16000 }); } catch (e) { c = new AudioContext(); }
        if (!stallMs) await c.resume();
        else if (!(await within(c.resume(), stallMs)) && c.state !== "running" && !stale()) {
          const stall = new Error("audio context " + c.state);
          stall.name = "Stalled";
          throw stall;
        }
        if (stale()) return release(s, c);
        trace("audio context " + c.state);
        stream = s;
        ctx = c;
        constraints = { audio: finalDeviceId ? { ...audio, deviceId: { ideal: finalDeviceId } } : audio };
        mutedAt = Date.now();
        listen(track());
        c.onstatechange = () => {
          // A context suspended while lingering won't be reused: close the microphone now.
          if (lingering && c === ctx && c.state !== "running") endLinger("suspended");
          report("statechange");
        };
        source = ctx.createMediaStreamSource(stream);
        const bufferFrames = ctx.sampleRate <= 24000 ? 1024 : 4096;
        frames = bufferFrames;
        openedFor = key;
        node = ctx.createScriptProcessor(bufferFrames, 1, 1);
        // The first buffer is still to come: a start right after this may reuse it.
        heardAt = Date.now();
        node.onaudioprocess = (event) => {
          heardAt = Date.now();
          if (!running && !flushed && !lingering) return;
          const input = event.inputBuffer.getChannelData(0);
          const pcm = new Int16Array(input.length);
          let peak = 0;
          for (let i = 0; i < input.length; i++) {
            const s = Math.max(-1, Math.min(1, input[i]));
            peak = Math.max(peak, Math.abs(s));
            pcm[i] = s < 0 ? s * 0x8000 : s * 0x7fff;
          }
          if (!running && !flushed) {
            // Lingering: keep only the newest second for the next start.
            held.push(pcm);
            heldSamples += pcm.length;
            while (held.length > 1 && heldSamples - held[0].length >= ctx.sampleRate) heldSamples -= held.shift().length;
            return;
          }
          post({ type: "pcm", data: encode(pcm), peak });
          sentAudio = true;
          if (flushed) flushed();
        };
        source.connect(node);
        node.connect(ctx.destination);
        if (standbyMs > 0) {
          // Open but not recording: the next start reuses it.
          running = false;
          held = [];
          heldSamples = 0;
          lingering = { key, timer: setTimeout(() => endLinger("timeout"), standbyMs) };
          post({ type: "standby", device: stream.getAudioTracks()[0].label, listed, opened, mic, audio: Date.now() });
          return;
        }
        revive = setInterval(heal, 250);
        post({ type: "started", rate: ctx.sampleRate, frames: bufferFrames, device: stream.getAudioTracks()[0].label, listed, opened, mic, audio: Date.now() });
        watchFirstAudio(start, stallMs);
      } catch (error) {
        if (stale()) return release(s, c);
        running = false;
        // What it opened before taking it on; hexStop releases what it took. A standby that
        // failed after taking it on releases it here: nothing else will stop it.
        if (s !== stream) release(s, c);
        else if (standbyMs) {
          try { node && node.disconnect(); source && source.disconnect(); } catch (e) {}
          if (lingering) { clearTimeout(lingering.timer); lingering = null; }
          release(stream, ctx);
          ctx = stream = source = node = constraints = openedFor = null;
        }
        const message = (error && (error.name + ": " + error.message)) || String(error);
        post(standbyMs ? { type: "lingerEnded", why: "standby failed: " + message } : { type: "error", message });
      }
    }
    // The processor hands audio over 4,096 samples at a time (85 ms at 48 kHz), so at a stop it
    // still holds the end of what was said before the tap: the stop waits for that buffer (at
    // most 250 ms, for a context that went quiet) before it lets the microphone go. A second
    // stop meanwhile (the keyboard hiding) stops at once.
    async function hexStop(discardBuffer = false, lingerMs = 0) {
      generation++;
      stops++;
      const wasRunning = running;
      running = false;
      if (revive) { clearInterval(revive); revive = null; }
      if (flushed) flushed();
      if (!wasRunning && lingering) {
        // Stopping a microphone left open after the last dictation closes it.
        endLinger("stopped");
        post({ type: "stopped" });
        return;
      }
      let done = () => {};
      if (wasRunning) stopping = new Promise((resolve) => (done = resolve));
      if (!discardBuffer && wasRunning && node && ctx && ctx.state === "running") {
        await new Promise((resolve) => {
          const timer = setTimeout(() => flushed && flushed(), 250);
          flushed = () => { clearTimeout(timer); flushed = null; resolve(); };
        });
      }
      const t = track();
      if (lingerMs > 0 && !discardBuffer && wasRunning && ctx && ctx.state === "running" && t && t.readyState === "live" && !t.muted) {
        held = [];
        heldSamples = 0;
        lingering = { key: openedFor, timer: setTimeout(() => endLinger("timeout"), lingerMs) };
        reported = "";
        post({ type: "stopped" });
        stopping = null;
        done();
        return;
      }
      try { node && node.disconnect(); source && source.disconnect(); } catch (e) {}
      if (stream) stream.getTracks().forEach((t) => t.stop());
      // A close WebKit never answers mustn't hold up every start after it (`stopping`).
      if (ctx) { try { if (!(await within(ctx.close(), 250))) trace("audio context didn't close"); } catch (e) {} }
      ctx = stream = source = node = constraints = openedFor = null;
      reopening = false;
      nextReopen = 0;
      backoff = 1000;
      reported = "";
      post({ type: "stopped" });
      if (wasRunning) stopping = null;
      done();
    }
    </script>
    """
}

private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
