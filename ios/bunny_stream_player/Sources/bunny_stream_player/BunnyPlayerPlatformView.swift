import BunnyStreamPlayer
import Flutter
import SwiftUI
import UIKit

/// Creates the inline player (`bunny_stream_player/player_view`). See doc/player_view_contract.md.
final class BunnyPlayerViewFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "bunny_stream_player/player_view"

  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    // Flutter creates platform views on the platform (main) thread.
    let arguments = args as? [String: Any]
    let messenger = messenger
    return MainActor.assumeIsolated {
      BunnyPlayerPlatformView(frame: frame, viewId: viewId, arguments: arguments, messenger: messenger)
    }
  }
}

/// Inline players that are alive, so the full-screen `play()` API can pause them first.
@MainActor
enum BunnyInlinePlayers {
  private static let views = NSHashTable<BunnyPlayerPlatformView>.weakObjects()

  static func add(_ view: BunnyPlayerPlatformView) { views.add(view) }
  static func remove(_ view: BunnyPlayerPlatformView) { views.remove(view) }
  static func pauseAll() { views.allObjects.forEach { $0.pause() } }
}

/// One inline player: the SDK's SwiftUI `BunnyStreamPlayer` in a `UIHostingController`, inside a
/// container view that also carries the double-tap / swipe overlay, plus a per-view method channel.
///
/// Fullscreen is owned by Dart: the same view is resized to fill the screen, so nothing here is
/// re-created on a layout change. The SDK's fullscreen button is routed back to Dart through the
/// vendored `bunnyFullscreenToggle` hook (see ios/VENDORED.md) instead of opening its own cover.
@MainActor
final class BunnyPlayerPlatformView: NSObject, FlutterPlatformView {
  private let viewId: Int64
  private let channel: FlutterMethodChannel
  private let container = BunnyPlayerContainerView()
  private let model = InlinePlayerModel()
  private let hosting: UIHostingController<InlinePlayerRoot>
  private let overlay: BunnyGestureOverlay
  private let autoPlay: Bool

  private var controller: BunnyStreamPlayerController?
  private var options: BunnyPlayOptions?
  private var isFullscreen: Bool
  private var isDisposed = false
  private var holdsAudioSession = false

  // Per-video state, reset by `load`.
  private var lastPositionMs: Int?
  private var lastDurationMs: Int?
  private var pendingStartSeconds: TimeInterval?
  private var isPlaying = false
  private var readySent = false
  private var completedSent = false
  private var lastProgressEmit = Date.distantPast

  init(frame: CGRect, viewId: Int64, arguments: [String: Any]?, messenger: FlutterBinaryMessenger) {
    self.viewId = viewId
    channel = FlutterMethodChannel(
      name: "bunny_stream_player/player_view_\(viewId)",
      binaryMessenger: messenger
    )
    let args = arguments ?? [:]
    autoPlay = (args["autoPlay"] as? NSNumber)?.boolValue ?? true
    isFullscreen = (args["fullscreen"] as? NSNumber)?.boolValue ?? false
    overlay = BunnyGestureOverlay(options: BunnyGestureOverlay.Options(arguments: args))
    model.isFullscreen = isFullscreen
    hosting = UIHostingController(rootView: InlinePlayerRoot(model: model))
    super.init()

    container.frame = frame
    container.backgroundColor = .black
    container.clipsToBounds = true
    setUpHosting()
    setUpOverlay()
    model.onFullscreenToggle = { [weak self] in self?.requestFullscreenToggle() }
    container.onMoveToWindow = { [weak self] in self?.attachToParentViewController() }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      self.handle(call, result: result)
    }
    BunnyInlinePlayers.add(self)

    if let config = args["config"], !(config is NSNull) {
      if let options = BunnyPlayOptions(arguments: config) {
        load(options)
      } else {
        emitError("Invalid config: libraryId (int) and a non-empty videoId (string) are required.")
      }
    }
  }

  deinit {
    // Normally `dispose` already ran. If Dart never sent it, tear down here; Flutter releases
    // platform views on the main thread.
    MainActor.assumeIsolated { teardown(fromDeinit: true) }
  }

  nonisolated func view() -> UIView {
    MainActor.assumeIsolated { container }
  }

  // MARK: - Setup

  private func setUpHosting() {
    hosting.view.backgroundColor = .black
    if #available(iOS 16.4, *) {
      hosting.safeAreaRegions = []
    }
    hosting.view.frame = container.bounds
    hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.addSubview(hosting.view)
  }

  private func setUpOverlay() {
    overlay.install(on: container)
    overlay.bringRippleToFront()
    overlay.playbackPosition = { [weak self] in self?.seekablePosition() }
    overlay.seek = { [weak self] ms in self?.seek(toMs: ms) }
    overlay.onSeekGesture = { [weak self] totalMs, positionMs in
      // `seek` already set lastPositionMs; positionMs is passed explicitly to be exact.
      self?.emit("seekGesture", extra: ["deltaMs": totalMs, "positionMs": positionMs])
    }
    overlay.allowsSwipe = { [weak self] direction in
      guard let self else { return false }
      return direction == .up ? !self.isFullscreen : self.isFullscreen
    }
    overlay.onSwipe = { [weak self] direction in
      self?.emit(direction == .up ? "fullscreenRequested" : "fullscreenExitRequested")
    }
  }

  /// SwiftUI presents the SDK's settings dialogs from the hosting controller, so it has to be in
  /// the view-controller hierarchy: make it a child of the Flutter view controller showing us.
  private func attachToParentViewController() {
    guard !isDisposed, container.window != nil else { return }
    guard let parent = container.superview?.nearestViewController, hosting.parent !== parent else {
      return
    }
    if hosting.parent != nil {
      hosting.willMove(toParent: nil)
      hosting.removeFromParent()
    }
    parent.addChild(hosting)
    hosting.didMove(toParent: parent)
  }

  // MARK: - Method channel

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if isDisposed {
      result(call.method == "getState" ? ["isPlaying": false] : nil)
      return
    }
    switch call.method {
    case "load":
      guard let options = BunnyPlayOptions(arguments: call.arguments) else {
        result(FlutterError(
          code: "INVALID_ARGUMENTS",
          message: "libraryId (int) and a non-empty videoId (string) are required.",
          details: nil
        ))
        return
      }
      load(options)
      result(nil)
    case "play":
      play()
      result(nil)
    case "pause":
      pause()
      result(nil)
    case "seekTo":
      let args = call.arguments as? [String: Any]
      guard let ms = (args?["positionMs"] as? NSNumber)?.intValue else {
        result(FlutterError(code: "INVALID_ARGUMENTS", message: "positionMs (int) is required.", details: nil))
        return
      }
      seek(toMs: ms)
      result(nil)
    case "getState":
      if let snapshot = controller?.snapshot, readySent {
        record(snapshot)
      }
      result([
        "positionMs": lastPositionMs,
        "durationMs": lastDurationMs,
        "isPlaying": isPlaying,
      ] as [String: Any?])
    case "setFullscreen":
      let args = call.arguments as? [String: Any]
      setFullscreen((args?["fullscreen"] as? NSNumber)?.boolValue ?? false)
      result(nil)
    case "dispose":
      teardown(fromDeinit: false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Playback

  private func load(_ newOptions: BunnyPlayOptions) {
    releaseController()
    overlay.resetSequence()

    options = newOptions
    lastPositionMs = nil
    lastDurationMs = nil
    pendingStartSeconds = nil
    isPlaying = false
    readySent = false
    completedSent = false
    lastProgressEmit = .distantPast
    if let ms = newOptions.startPositionMs, ms > 0 {
      pendingStartSeconds = TimeInterval(ms) / 1000
      lastPositionMs = ms
    }

    if !holdsAudioSession {
      holdsAudioSession = true
      BunnyAudioSession.acquire()
    }

    let controller = BunnyStreamPlayerController()
    self.controller = controller
    bind(controller)
    // A fresh view identity makes SwiftUI build a new SDK player (the SDK view can't change its
    // video in place). The SDK gets `autoPlay: false` and we start playback through the controller
    // instead: the command is queued until the player attaches, and dropped if this controller is
    // disposed first, so a superseded load can never start playing in the background.
    model.session = InlinePlayerModel.Session(options: newOptions, controller: controller)
    // `load` has no autoPlay flag: the creation-time value applies to every load.
    if autoPlay {
      controller.play()
    }
  }

  func play() {
    guard !isDisposed else { return }
    controller?.play()
  }

  func pause() {
    guard !isDisposed else { return }
    controller?.pause()
  }

  private func seek(toMs ms: Int) {
    guard let controller else { return }
    let seconds = TimeInterval(max(0, ms)) / 1000
    if !readySent {
      // Not loaded yet: AVPlayer can drop early seeks, so apply it with the start position.
      pendingStartSeconds = seconds
      lastPositionMs = max(0, ms)
      return
    }
    pendingStartSeconds = nil
    controller.seek(to: seconds)
    lastPositionMs = max(0, ms)
  }

  private func seekablePosition() -> (positionMs: Int, durationMs: Int)? {
    guard readySent, let controller else { return nil }
    record(controller.snapshot)
    guard let duration = lastDurationMs, duration > 0 else { return nil }
    return (lastPositionMs ?? 0, duration)
  }

  /// Dart owns fullscreen: taps and swipes only emit requests, and the icon and swipe direction
  /// change here only. Repeated calls with the same value are no-ops.
  private func setFullscreen(_ fullscreen: Bool) {
    guard fullscreen != isFullscreen else { return }
    isFullscreen = fullscreen
    model.isFullscreen = fullscreen
  }

  private func requestFullscreenToggle() {
    emit(isFullscreen ? "fullscreenExitRequested" : "fullscreenRequested")
  }

  /// Pauses, detaches and drops the current SDK controller. Removing the session from the model
  /// lets SwiftUI tear down the SDK view, which releases its `AVPlayer`.
  private func releaseController() {
    guard let old = controller else { return }
    old.pause()
    old.dispose()
    controller = nil
  }

  private func teardown(fromDeinit: Bool) {
    guard !isDisposed else { return }
    isDisposed = true
    releaseController()
    model.session = nil
    model.onFullscreenToggle = {}
    overlay.uninstall()
    container.onMoveToWindow = nil
    if hosting.parent != nil {
      hosting.willMove(toParent: nil)
      hosting.removeFromParent()
    }
    hosting.view.removeFromSuperview()
    channel.setMethodCallHandler(nil)
    // The weak table drops a deallocated view by itself; don't hand it `self` from deinit.
    if !fromDeinit { BunnyInlinePlayers.remove(self) }
    if holdsAudioSession {
      holdsAudioSession = false
      BunnyAudioSession.release()
    }
  }

  // MARK: - SDK controller bridge

  private func bind(_ c: BunnyStreamPlayerController) {
    c.onReady = { [weak self, weak c] snapshot in
      guard let self, let c, c === self.controller else { return }
      self.handleSnapshot(snapshot)
    }
    c.onPlay = { [weak self, weak c] snapshot in
      guard let self, let c, c === self.controller else { return }
      self.handleSnapshot(snapshot)
      self.isPlaying = true
      self.emit("playing")
    }
    c.onPause = { [weak self, weak c] snapshot in
      guard let self, let c, c === self.controller else { return }
      self.handleSnapshot(snapshot)
      self.isPlaying = false
      self.emit("paused")
    }
    c.onProgress = { [weak self, weak c] snapshot in
      guard let self, let c, c === self.controller else { return }
      self.handleSnapshot(snapshot)
      let now = Date()
      if snapshot.state == .playing, now.timeIntervalSince(self.lastProgressEmit) >= 1 {
        self.lastProgressEmit = now
        self.emit("progress")
      }
    }
    c.onEnd = { [weak self, weak c] snapshot in
      guard let self, let c, c === self.controller else { return }
      self.handleSnapshot(snapshot)
      self.isPlaying = false
      if let duration = self.lastDurationMs { self.lastPositionMs = duration }
      guard !self.completedSent else { return }
      self.completedSent = true
      self.emit("completed")
    }
    c.onError = { [weak self, weak c] error in
      guard let self, let c, c === self.controller else { return }
      self.emitError(BunnyPlayerViewController.describe(error))
    }
  }

  private func handleSnapshot(_ snapshot: BunnyStreamPlaybackSnapshot) {
    record(snapshot)
    if !readySent, let duration = lastDurationMs, duration > 0, Self.isLoaded(snapshot.state) {
      readySent = true
      emit("ready")
    }
    applyStartPositionIfPossible(snapshot)
  }

  private static func isLoaded(_ state: BunnyStreamPlaybackState) -> Bool {
    switch state {
    case .idle, .preparing, .failed: return false
    default: return true
    }
  }

  /// Seeks to the requested start position once the duration is known (the item has loaded);
  /// AVPlayer can drop seeks issued earlier. Same rule as `BunnyPlayerViewController`.
  private func applyStartPositionIfPossible(_ snapshot: BunnyStreamPlaybackSnapshot) {
    guard let start = pendingStartSeconds, let controller else { return }
    guard snapshot.duration.isFinite, snapshot.duration > 0, Self.isLoaded(snapshot.state) else { return }
    pendingStartSeconds = nil
    guard start < snapshot.duration - 1 else { return }
    controller.seek(to: start)
  }

  private func record(_ snapshot: BunnyStreamPlaybackSnapshot) {
    // Ignore the 0-position samples that arrive before the start seek lands.
    if pendingStartSeconds == nil, snapshot.position.isFinite, snapshot.position >= 0 {
      lastPositionMs = Int((snapshot.position * 1000).rounded())
    }
    if snapshot.duration.isFinite, snapshot.duration > 0 {
      lastDurationMs = Int((snapshot.duration * 1000).rounded())
    }
  }

  // MARK: - Events

  private func emitError(_ message: String) {
    emit("error", extra: ["message": message])
  }

  private func emit(_ name: String, extra: [String: Any] = [:]) {
    guard !isDisposed else { return }
    var payload: [String: Any] = ["event": name]
    if let videoId = options?.videoId { payload["videoId"] = videoId }
    if let lastPositionMs { payload["positionMs"] = lastPositionMs }
    if let lastDurationMs { payload["durationMs"] = lastDurationMs }
    for (key, value) in extra { payload[key] = value }
    channel.invokeMethod("event", arguments: payload)
  }
}

// MARK: - Views

/// Hosts the SwiftUI player and the gesture overlay. Reports window changes so the hosting
/// controller can be parented to the Flutter view controller.
final class BunnyPlayerContainerView: UIView {
  var onMoveToWindow: (() -> Void)?

  override func didMoveToWindow() {
    super.didMoveToWindow()
    onMoveToWindow?()
  }
}

private extension UIView {
  var nearestViewController: UIViewController? {
    var responder: UIResponder? = self
    while let current = responder {
      if let controller = current as? UIViewController { return controller }
      responder = current.next
    }
    return nil
  }
}

@MainActor
final class InlinePlayerModel: ObservableObject {
  struct Session: Identifiable {
    let id = UUID()
    let options: BunnyPlayOptions
    let controller: BunnyStreamPlayerController
  }

  @Published var session: Session?
  @Published var isFullscreen = false
  var onFullscreenToggle: () -> Void = {}
}

struct InlinePlayerRoot: View {
  @ObservedObject var model: InlinePlayerModel

  var body: some View {
    ZStack {
      Color.black
      if let session = model.session {
        BunnyStreamPlayer(
          accessKey: session.options.accessKey,
          videoId: session.options.videoId,
          libraryId: session.options.libraryId,
          token: session.options.token,
          expires: session.options.expires,
          headers: session.options.headers,
          controller: session.controller,
          autoPlay: false
        )
        .id(session.id)
      }
    }
    .ignoresSafeArea()
    .bunnyFullscreenToggle(
      BunnyFullscreenToggle(isFullscreen: model.isFullscreen) { model.onFullscreenToggle() }
    )
    .preferredColorScheme(.dark)
  }
}
