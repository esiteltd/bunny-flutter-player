import Flutter
import UIKit

/// Flutter entry point. Presents the Bunny Stream SDK's native SwiftUI player
/// full-screen and completes the pending `play` result when it is dismissed, and
/// registers the inline player platform view (`bunny_stream_player/player_view`).
public class BunnyStreamPlayerPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private var eventSink: FlutterEventSink?
  private var playerViewController: BunnyPlayerViewController?
  private var pendingResult: FlutterResult?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = BunnyStreamPlayerPlugin()
    let channel = FlutterMethodChannel(
      name: "bunny_stream_player",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: channel)
    let events = FlutterEventChannel(
      name: "bunny_stream_player/events",
      binaryMessenger: registrar.messenger()
    )
    events.setStreamHandler(instance)
    registrar.register(
      BunnyPlayerViewFactory(messenger: registrar.messenger()),
      withId: BunnyPlayerViewFactory.viewType
    )
  }

  // MARK: - MethodChannel

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Flutter delivers platform-channel calls on the main thread.
    switch call.method {
    case "play":
      play(arguments: call.arguments, result: result)
    case "dismiss":
      playerViewController?.close()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func play(arguments: Any?, result: @escaping FlutterResult) {
    if playerViewController != nil || pendingResult != nil {
      result(FlutterError(
        code: "ALREADY_PLAYING",
        message: "A Bunny Stream player is already being shown.",
        details: nil
      ))
      return
    }
    guard let options = BunnyPlayOptions(arguments: arguments) else {
      result(FlutterError(
        code: "INVALID_ARGUMENTS",
        message: "libraryId (int) and a non-empty videoId (string) are required.",
        details: nil
      ))
      return
    }
    guard let presenter = Self.topViewController() else {
      result(FlutterError(
        code: "NO_UI",
        message: "No view controller is available to present the player from.",
        details: nil
      ))
      return
    }

    // Only one player should be audible: pause any inline view first.
    MainActor.assumeIsolated { BunnyInlinePlayers.pauseAll() }

    let videoId = options.videoId
    let controller = BunnyPlayerViewController(
      options: options,
      gestures: BunnyGestureOverlay.Options(arguments: arguments as? [String: Any] ?? [:]),
      onEvent: { [weak self] event in
        self?.emit(event, videoId: videoId)
      },
      onFinish: { [weak self] outcome in
        self?.finish(outcome, videoId: videoId)
      }
    )
    pendingResult = result
    playerViewController = controller
    presenter.present(controller, animated: true) { [weak self] in
      self?.emit(["event": "opened"], videoId: videoId)
    }
  }

  private func finish(_ outcome: BunnyPlaybackOutcome, videoId: String) {
    playerViewController = nil
    emit(
      [
        "event": "closed",
        "positionMs": outcome.positionMs,
        "durationMs": outcome.durationMs,
      ],
      videoId: videoId
    )
    let result = pendingResult
    pendingResult = nil
    result?([
      "positionMs": outcome.positionMs,
      "durationMs": outcome.durationMs,
      "completed": outcome.completed,
    ] as [String: Any?])
  }

  private func emit(_ event: [String: Any?], videoId: String) {
    guard let sink = eventSink else { return }
    var payload: [String: Any] = ["videoId": videoId]
    for (key, value) in event {
      if let value { payload[key] = value }
    }
    sink(payload)
  }

  // MARK: - EventChannel

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    eventSink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  // MARK: - Presentation helpers

  private static func keyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let ordered =
      scenes.filter { $0.activationState == .foregroundActive }
      + scenes.filter { $0.activationState != .foregroundActive }
    for scene in ordered {
      if let window = scene.windows.first(where: { $0.isKeyWindow }) { return window }
    }
    return ordered.first?.windows.first
  }

  private static func topViewController() -> UIViewController? {
    var top = keyWindow()?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }
}

/// Parsed `play` arguments (see lib/src/bunny_player_config.dart `toMap`).
struct BunnyPlayOptions {
  let libraryId: Int
  let videoId: String
  let accessKey: String?
  let token: String?
  let expires: Int64?
  let headers: [String: String]?
  let startPositionMs: Int?
  let title: String?

  init?(arguments: Any?) {
    guard let args = arguments as? [String: Any] else { return nil }
    guard let libraryId = (args["libraryId"] as? NSNumber)?.intValue,
      let videoId = args["videoId"] as? String,
      !videoId.isEmpty
    else { return nil }

    self.libraryId = libraryId
    self.videoId = videoId
    self.accessKey = Self.nonEmpty(args["accessKey"])
    self.token = Self.nonEmpty(args["token"])
    self.expires = (args["expires"] as? NSNumber)?.int64Value
    self.startPositionMs = (args["startPositionMs"] as? NSNumber)?.intValue
    self.title = Self.nonEmpty(args["title"])

    var headers = (args["headers"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
    if let referer = Self.nonEmpty(args["referer"]) {
      headers["Referer"] = referer
    }
    self.headers = headers.isEmpty ? nil : headers
  }

  private static func nonEmpty(_ value: Any?) -> String? {
    guard let string = value as? String, !string.isEmpty else { return nil }
    return string
  }
}

/// What the player screen reports back when it closes.
struct BunnyPlaybackOutcome {
  let positionMs: Int?
  let durationMs: Int?
  let completed: Bool
}
