import AVFoundation
import BunnyStreamPlayer
import SwiftUI
import UIKit

/// Full-screen container that hosts the Bunny Stream SDK's SwiftUI player
/// (`BunnyStreamPlayer`) and bridges its `BunnyStreamPlayerController`
/// callbacks to Flutter.
final class BunnyPlayerViewController: UIViewController {
  typealias EventHandler = ([String: Any?]) -> Void
  typealias FinishHandler = (BunnyPlaybackOutcome) -> Void

  private let options: BunnyPlayOptions
  private let onEvent: EventHandler
  private var onFinish: FinishHandler?

  private let playerController = BunnyStreamPlayerController()
  private var hostingController: UIHostingController<BunnyPlayerScreen>?

  private var lastPositionMs: Int?
  private var lastDurationMs: Int?
  private var reachedEnd = false
  private var pendingStartSeconds: TimeInterval?
  private var lastProgressEmit = Date.distantPast
  private var isClosing = false

  private var previousAudioCategory: AVAudioSession.Category?
  private var previousAudioMode: AVAudioSession.Mode?
  private var previousAudioOptions: AVAudioSession.CategoryOptions?

  init(options: BunnyPlayOptions, onEvent: @escaping EventHandler, onFinish: @escaping FinishHandler) {
    self.options = options
    self.onEvent = onEvent
    self.onFinish = onFinish
    if let ms = options.startPositionMs, ms > 0 {
      pendingStartSeconds = TimeInterval(ms) / 1000
      lastPositionMs = ms
    }
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
    modalTransitionStyle = .crossDissolve
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  // MARK: - Lifecycle

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    configureAudioSession()
    bindController()

    let screen = BunnyPlayerScreen(
      options: options,
      controller: playerController,
      onClose: { [weak self] in self?.close() }
    )
    let hosting = UIHostingController(rootView: screen)
    hosting.view.backgroundColor = .black
    addChild(hosting)
    hosting.view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(hosting.view)
    NSLayoutConstraint.activate([
      hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
      hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
    hosting.didMove(toParent: self)
    hostingController = hosting
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    // Covers dismissals not initiated through `close()` (e.g. the host app
    // dismissing the whole presentation stack). Presenting the SDK's own
    // full-screen cover on top of us also triggers viewDidDisappear, but
    // then `isBeingDismissed` is false.
    if isBeingDismissed || presentingViewController == nil {
      finish()
    }
  }

  // MARK: - Appearance / rotation

  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
  }

  override var shouldAutorotate: Bool { true }
  override var prefersStatusBarHidden: Bool { true }
  override var prefersHomeIndicatorAutoHidden: Bool { true }
  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

  // MARK: - Closing

  /// Dismisses the player (and anything the SDK presented on top of it, such
  /// as its own full-screen cover), then reports the outcome.
  func close() {
    guard !isClosing else { return }
    isClosing = true
    playerController.pause()
    if let presenter = presentingViewController {
      presenter.dismiss(animated: true) { [weak self] in self?.finish() }
    } else {
      finish()
    }
  }

  private func finish() {
    guard let onFinish else { return }
    self.onFinish = nil
    isClosing = true
    let outcome = BunnyPlaybackOutcome(
      positionMs: lastPositionMs,
      durationMs: lastDurationMs,
      completed: reachedEnd
    )
    playerController.pause()
    playerController.dispose()
    restoreAudioSession()
    onFinish(outcome)
  }

  // MARK: - SDK controller bridge

  private func bindController() {
    let c = playerController
    c.onReady = { [weak self] snapshot in
      self?.record(snapshot)
      self?.applyStartPositionIfPossible(snapshot)
    }
    c.onPlay = { [weak self] snapshot in
      guard let self else { return }
      self.reachedEnd = false
      self.record(snapshot)
      self.applyStartPositionIfPossible(snapshot)
      self.emit("playing", snapshot)
    }
    c.onPause = { [weak self] snapshot in
      guard let self, !self.isClosing else { return }
      self.record(snapshot)
      self.emit("paused", snapshot)
    }
    c.onProgress = { [weak self] snapshot in
      guard let self else { return }
      self.record(snapshot)
      self.applyStartPositionIfPossible(snapshot)
      let now = Date()
      if snapshot.state == .playing, now.timeIntervalSince(self.lastProgressEmit) >= 1 {
        self.lastProgressEmit = now
        self.emit("progress", snapshot)
      }
    }
    c.onEnd = { [weak self] snapshot in
      guard let self else { return }
      self.reachedEnd = true
      self.record(snapshot)
      if let duration = self.lastDurationMs { self.lastPositionMs = duration }
      self.emit("completed", snapshot)
    }
    c.onError = { [weak self] error in
      self?.onEvent([
        "event": "error",
        "message": Self.describe(error),
        "positionMs": self?.lastPositionMs,
        "durationMs": self?.lastDurationMs,
      ])
    }
  }

  /// Seeks to the requested start position once the media duration is known
  /// (i.e. the item has loaded); seeking earlier can be dropped by AVPlayer.
  private func applyStartPositionIfPossible(_ snapshot: BunnyStreamPlaybackSnapshot) {
    guard let start = pendingStartSeconds else { return }
    guard snapshot.duration.isFinite, snapshot.duration > 0 else { return }
    switch snapshot.state {
    case .idle, .preparing, .failed: return
    default: break
    }
    pendingStartSeconds = nil
    guard start < snapshot.duration - 1 else { return }
    playerController.seek(to: start)
    playerController.play()
  }

  private func record(_ snapshot: BunnyStreamPlaybackSnapshot) {
    // Ignore the 0-position samples that arrive before the start seek lands,
    // so closing early still reports the resume point we were given.
    if pendingStartSeconds == nil, snapshot.position.isFinite, snapshot.position >= 0 {
      lastPositionMs = Int((snapshot.position * 1000).rounded())
    }
    if snapshot.duration.isFinite, snapshot.duration > 0 {
      lastDurationMs = Int((snapshot.duration * 1000).rounded())
    }
  }

  private func emit(_ name: String, _ snapshot: BunnyStreamPlaybackSnapshot) {
    onEvent([
      "event": name,
      "positionMs": lastPositionMs,
      "durationMs": lastDurationMs,
    ])
  }

  private static func describe(_ error: Error) -> String {
    let nsError = error as NSError
    if nsError.domain.contains("BunnyStreamPlayer") || nsError.domain.contains("VideoPlayerError") {
      return String(describing: error)
    }
    return error.localizedDescription
  }

  // MARK: - Audio session

  private func configureAudioSession() {
    let session = AVAudioSession.sharedInstance()
    previousAudioCategory = session.category
    previousAudioMode = session.mode
    previousAudioOptions = session.categoryOptions
    // The SDK also sets this when its player view appears; doing it up front
    // means audio works even with the mute switch on from the first frame.
    try? session.setCategory(.playback, mode: .moviePlayback, options: [])
    try? session.setActive(true)
  }

  private func restoreAudioSession() {
    guard let category = previousAudioCategory else { return }
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(
      category,
      mode: previousAudioMode ?? .default,
      options: previousAudioOptions ?? []
    )
    previousAudioCategory = nil
  }
}

/// SwiftUI content: the SDK player plus a close button and optional title.
struct BunnyPlayerScreen: View {
  let options: BunnyPlayOptions
  let controller: BunnyStreamPlayerController
  let onClose: () -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.black.ignoresSafeArea()

      BunnyStreamPlayer(
        accessKey: options.accessKey,
        videoId: options.videoId,
        libraryId: options.libraryId,
        token: options.token,
        expires: options.expires,
        headers: options.headers,
        controller: controller,
        autoPlay: true
      )
      .ignoresSafeArea()

      HStack(spacing: 12) {
        Button(action: onClose) {
          Image(systemName: "xmark")
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 36, height: 36)
            .background(Circle().fill(Color.black.opacity(0.55)))
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel(Text("Close"))

        if let title = options.title {
          Text(title)
            .font(.headline)
            .foregroundColor(.white)
            .lineLimit(1)
            .shadow(color: .black.opacity(0.6), radius: 2)
        }
      }
      .padding(.horizontal, 8)
      .padding(.top, 4)
    }
    .preferredColorScheme(.dark)
    .statusBarHidden(true)
  }
}
