import UIKit

/// YouTube-style gestures layered over the SDK's SwiftUI player, shared by the inline platform view
/// and the full-screen `BunnyPlayerViewController`.
///
/// * Double tap on the left or right 35% seeks back or forward by `seekStepMs`, with a ripple arc
///   and an "N seconds" label. Double taps within `accumulationWindow` of each other on the same
///   side stack (10, 20, 30 …).
/// * A clearly vertical swipe reports `.up` or `.down` (only directions `allowsSwipe` accepts).
///
/// The recognizers sit on the host view, an ancestor of the SDK's hosting view, so they never
/// block the SDK's own controls: the double-tap recognizer doesn't cancel or delay touches and
/// recognizes simultaneously with SwiftUI's gestures, and nothing is made to wait for it to fail.
/// The top control row (fullscreen and close buttons) and the bottom control area (seek bar,
/// buttons) are excluded.
@MainActor
final class BunnyGestureOverlay: NSObject, UIGestureRecognizerDelegate {
  enum Swipe { case up, down }

  struct Options {
    var doubleTapSeek = true
    var seekStepMs = 10_000
    var swipeGestures = true

    init() {}

    /// Reads `doubleTapSeek`, `seekStepMs` and `swipeGestures` from creation / play arguments.
    init(arguments: [String: Any]) {
      doubleTapSeek = (arguments["doubleTapSeek"] as? NSNumber)?.boolValue ?? true
      swipeGestures = (arguments["swipeGestures"] as? NSNumber)?.boolValue ?? true
      if let step = (arguments["seekStepMs"] as? NSNumber)?.intValue, step > 0 {
        seekStepMs = step
      }
    }
  }

  /// Seconds after a double tap in which another one adds to the running total.
  static let accumulationWindow: TimeInterval = 0.7

  var options: Options

  /// Current position and duration in ms, or `nil` when the video isn't seekable yet.
  var playbackPosition: () -> (positionMs: Int, durationMs: Int)? = { nil }
  /// Seeks to an absolute position in ms.
  var seek: (Int) -> Void = { _ in }
  /// Called after each double-tap seek with the running total of the current streak, as actually
  /// applied (clamped at 0 / the duration), and the position seeked to, both in ms.
  var onSeekGesture: (_ totalDeltaMs: Int, _ positionMs: Int) -> Void = { _, _ in }
  var allowsSwipe: (Swipe) -> Bool = { _ in false }
  var onSwipe: (Swipe) -> Void = { _ in }

  private weak var hostView: UIView?
  private let rippleView = BunnySeekRippleView()
  private let doubleTap = UITapGestureRecognizer()
  private let pan = UIPanGestureRecognizer()

  /// Position when the first tap of the current double tap touched down. SDK buttons under the
  /// finger (its ±10 s skip buttons) may already have moved playback by the time the double tap is
  /// recognized; seeking to an absolute target computed from here undoes that.
  private var positionAtFirstTap: (positionMs: Int, durationMs: Int)?
  private var lastTapTouchTime: TimeInterval = 0
  private var sequence: SeekSequence?

  private struct SeekSequence {
    let forward: Bool
    let baseMs: Int
    var totalMs: Int
    var targetMs: Int
    var lastTapAt: Date
  }

  /// Height of the SDK's top control row and bottom controls (seek bar plus button row), excluding
  /// any safe-area padding the SDK adds when the player is edge to edge.
  private static let topControlsHeight: CGFloat = 52
  private static let bottomControlsHeight: CGFloat = 80
  private static let sideZoneFraction: CGFloat = 0.35

  init(options: Options) {
    self.options = options
    super.init()
    doubleTap.numberOfTapsRequired = 2
    doubleTap.cancelsTouchesInView = false
    doubleTap.delaysTouchesBegan = false
    doubleTap.delaysTouchesEnded = false
    doubleTap.delegate = self
    doubleTap.addTarget(self, action: #selector(handleDoubleTap(_:)))

    pan.maximumNumberOfTouches = 1
    pan.delaysTouchesBegan = false
    pan.delaysTouchesEnded = false
    pan.delegate = self
    pan.addTarget(self, action: #selector(handlePan(_:)))

    rippleView.isUserInteractionEnabled = false
  }

  /// Adds the recognizers and the (non-interactive) ripple view to `view`. Call
  /// ``bringRippleToFront()`` after adding content above it.
  func install(on view: UIView) {
    hostView = view
    view.addGestureRecognizer(doubleTap)
    view.addGestureRecognizer(pan)
    rippleView.frame = view.bounds
    rippleView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(rippleView)
  }

  func bringRippleToFront() {
    rippleView.superview?.bringSubviewToFront(rippleView)
  }

  func uninstall() {
    hostView?.removeGestureRecognizer(doubleTap)
    hostView?.removeGestureRecognizer(pan)
    rippleView.removeFromSuperview()
    hostView = nil
    resetSequence()
  }

  /// Forgets any running double-tap total (e.g. when a new video is loaded).
  func resetSequence() {
    sequence = nil
    positionAtFirstTap = nil
    rippleView.hideImmediately()
  }

  // MARK: - Geometry

  /// The vertical band where gestures may start: below the top controls, above the bottom ones.
  private func activeBand(in view: UIView) -> (top: CGFloat, bottom: CGFloat) {
    var top = Self.topControlsHeight
    var bottom = view.bounds.height - Self.bottomControlsHeight
    // Mirror the SDK: when the player reaches a window edge, its controls move in by the window's
    // safe-area inset on that edge.
    if let window = view.window {
      let frame = view.convert(view.bounds, to: window)
      if frame.minY <= window.bounds.minY + 1 { top += window.safeAreaInsets.top }
      if frame.maxY >= window.bounds.maxY - 1 { bottom -= window.safeAreaInsets.bottom }
    }
    return (top, bottom)
  }

  private func sideZone(at point: CGPoint, in view: UIView) -> Bool? {
    let width = view.bounds.width
    guard width > 0 else { return nil }
    if point.x <= width * Self.sideZoneFraction { return false }
    if point.x >= width * (1 - Self.sideZoneFraction) { return true }
    return nil
  }

  // MARK: - UIGestureRecognizerDelegate

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard let view = hostView else { return false }
    let point = touch.location(in: view)
    let band = activeBand(in: view)
    let inBand = point.y >= band.top && point.y <= band.bottom

    if gestureRecognizer === doubleTap {
      guard options.doubleTapSeek, inBand, sideZone(at: point, in: view) != nil else { return false }
      // A touch well after the previous one starts a new double tap: remember where playback was.
      if touch.timestamp - lastTapTouchTime > 0.5 {
        positionAtFirstTap = playbackPosition()
      }
      lastTapTouchTime = touch.timestamp
      return true
    }
    if gestureRecognizer === pan {
      // Never start on the seek bar or bottom buttons.
      return options.swipeGestures && point.y <= band.bottom
    }
    return true
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer === pan, let view = hostView else { return true }
    let velocity = pan.velocity(in: view)
    // Clearly vertical only, so horizontal drags (seek bar, scrubbing) are untouched.
    guard abs(velocity.y) > 2 * abs(velocity.x), abs(velocity.y) > 50 else { return false }
    return allowsSwipe(velocity.y < 0 ? .up : .down)
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    // The SDK's single-tap (controls toggle, buttons) must keep working alongside the double tap.
    gestureRecognizer === doubleTap
  }

  // MARK: - Actions

  @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
    guard recognizer.state == .ended, let view = hostView else { return }
    let point = recognizer.location(in: view)
    guard let forward = sideZone(at: point, in: view) else { return }

    let now = Date()
    let step = max(1, options.seekStepMs)
    if var running = sequence, running.forward == forward,
      now.timeIntervalSince(running.lastTapAt) <= Self.accumulationWindow,
      let duration = playbackPosition()?.durationMs
    {
      running.totalMs += step
      running.lastTapAt = now
      let target = Self.clamp(running.baseMs + (forward ? running.totalMs : -running.totalMs), duration)
      let changed = target != running.targetMs
      running.targetMs = target
      sequence = running
      apply(target: target, total: target - running.baseMs, notify: changed)
    } else {
      guard let start = positionAtFirstTap ?? playbackPosition(), start.durationMs > 0 else { return }
      let target = Self.clamp(start.positionMs + (forward ? step : -step), start.durationMs)
      sequence = SeekSequence(
        forward: forward,
        baseMs: start.positionMs,
        totalMs: step,
        targetMs: target,
        lastTapAt: now
      )
      apply(target: target, total: target - start.positionMs, notify: target != start.positionMs)
    }
    positionAtFirstTap = nil
    rippleView.show(forward: forward, at: point, seconds: (sequence?.totalMs ?? step) / 1000)
  }

  private func apply(target: Int, total: Int, notify: Bool) {
    // Next run-loop turn, so this lands after any SDK skip-button action from the same touches.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.seek(target)
      if notify { self.onSeekGesture(total, target) }
    }
  }

  @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
    guard recognizer.state == .ended, let view = hostView else { return }
    let translation = recognizer.translation(in: view)
    let velocity = recognizer.velocity(in: view)
    guard abs(translation.y) > abs(translation.x) else { return }
    let direction: Swipe
    if translation.y < -40 || (translation.y < -10 && velocity.y < -600) {
      direction = .up
    } else if translation.y > 40 || (translation.y > 10 && velocity.y > 600) {
      direction = .down
    } else {
      return
    }
    guard allowsSwipe(direction) else { return }
    onSwipe(direction)
  }

  private static func clamp(_ ms: Int, _ durationMs: Int) -> Int {
    max(0, min(ms, durationMs))
  }
}

// MARK: - Ripple

/// The YouTube-like feedback: a translucent arc on the tapped side, an expanding circle at the
/// finger, three animated chevrons and an "N seconds" label.
final class BunnySeekRippleView: UIView {
  private let left = SideView(forward: false)
  private let right = SideView(forward: true)

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    clipsToBounds = true
    addSubview(left)
    addSubview(right)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let width = (bounds.width * 0.4).rounded()
    left.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
    right.frame = CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
  }

  func show(forward: Bool, at point: CGPoint, seconds: Int) {
    let side = forward ? right : left
    (forward ? left : right).hide(animated: false)
    side.show(at: convert(point, to: side), seconds: seconds)
  }

  func hideImmediately() {
    left.hide(animated: false)
    right.hide(animated: false)
  }

  private final class SideView: UIView {
    private let forward: Bool
    private let arcLayer = CAShapeLayer()
    private let rippleContainer = CALayer()
    private let maskLayer = CAShapeLayer()
    private let arrows: [UIImageView]
    private let label = UILabel()
    private let stack: UIStackView
    private var hideWorkItem: DispatchWorkItem?

    init(forward: Bool) {
      self.forward = forward
      let config = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
      let symbol = forward ? "arrowtriangle.right.fill" : "arrowtriangle.left.fill"
      arrows = (0..<3).map { _ in
        let view = UIImageView(image: UIImage(systemName: symbol, withConfiguration: config))
        view.tintColor = .white
        view.alpha = 0.3
        return view
      }
      let arrowRow = UIStackView(arrangedSubviews: forward ? arrows : arrows.reversed())
      arrowRow.axis = .horizontal
      arrowRow.spacing = 0
      stack = UIStackView(arrangedSubviews: [arrowRow, label])
      super.init(frame: .zero)

      isUserInteractionEnabled = false
      alpha = 0
      clipsToBounds = true

      arcLayer.fillColor = UIColor.white.withAlphaComponent(0.14).cgColor
      layer.addSublayer(arcLayer)
      rippleContainer.mask = maskLayer
      layer.addSublayer(rippleContainer)

      label.font = .systemFont(ofSize: 12, weight: .semibold)
      label.textColor = .white
      label.layer.shadowColor = UIColor.black.cgColor
      label.layer.shadowOpacity = 0.4
      label.layer.shadowRadius = 2
      label.layer.shadowOffset = .zero
      stack.axis = .vertical
      stack.alignment = .center
      stack.spacing = 4
      addSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      let path = arcPath().cgPath
      arcLayer.frame = bounds
      arcLayer.path = path
      rippleContainer.frame = bounds
      maskLayer.frame = bounds
      maskLayer.path = path
      let size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
      // Centered in the visible part of the arc, slightly toward the outer edge.
      let centerX = forward ? bounds.width * 0.58 : bounds.width * 0.42
      stack.frame = CGRect(
        x: centerX - size.width / 2,
        y: bounds.midY - size.height / 2,
        width: size.width,
        height: size.height
      )
    }

    /// The tapped side of the screen with a convex inner edge, like a large circle cut by the edge.
    private func arcPath() -> UIBezierPath {
      let w = bounds.width
      let h = bounds.height
      let bulge = min(w * 0.25, 48)
      let path = UIBezierPath()
      if forward {
        path.move(to: CGPoint(x: w, y: 0))
        path.addLine(to: CGPoint(x: bulge, y: 0))
        path.addQuadCurve(to: CGPoint(x: bulge, y: h), controlPoint: CGPoint(x: -bulge, y: h / 2))
        path.addLine(to: CGPoint(x: w, y: h))
      } else {
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: w - bulge, y: 0))
        path.addQuadCurve(to: CGPoint(x: w - bulge, y: h), controlPoint: CGPoint(x: w + bulge, y: h / 2))
        path.addLine(to: CGPoint(x: 0, y: h))
      }
      path.close()
      return path
    }

    func show(at point: CGPoint, seconds: Int) {
      label.text = seconds == 1 ? "1 second" : "\(seconds) seconds"
      setNeedsLayout()
      layoutIfNeeded()

      hideWorkItem?.cancel()
      layer.removeAllAnimations()
      if alpha < 1 {
        UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState]) { self.alpha = 1 }
      }
      addTouchRipple(at: point)
      animateArrows()

      let work = DispatchWorkItem { [weak self] in self?.hide(animated: true) }
      hideWorkItem = work
      DispatchQueue.main.asyncAfter(
        deadline: .now() + BunnyGestureOverlay.accumulationWindow,
        execute: work
      )
    }

    func hide(animated: Bool) {
      hideWorkItem?.cancel()
      hideWorkItem = nil
      guard animated else {
        layer.removeAllAnimations()
        alpha = 0
        return
      }
      UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState]) { self.alpha = 0 }
    }

    private func addTouchRipple(at point: CGPoint) {
      let radius = max(bounds.width, bounds.height) * 0.6
      let circle = CAShapeLayer()
      circle.path = UIBezierPath(
        ovalIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
      ).cgPath
      circle.position = point
      circle.fillColor = UIColor.white.withAlphaComponent(0.22).cgColor
      circle.opacity = 0
      rippleContainer.addSublayer(circle)

      let scale = CABasicAnimation(keyPath: "transform.scale")
      scale.fromValue = 0.05
      scale.toValue = 1
      let fade = CAKeyframeAnimation(keyPath: "opacity")
      fade.values = [1, 1, 0]
      fade.keyTimes = [0, 0.6, 1]
      let group = CAAnimationGroup()
      group.animations = [scale, fade]
      group.duration = 0.5
      group.timingFunction = CAMediaTimingFunction(name: .easeOut)
      CATransaction.begin()
      CATransaction.setCompletionBlock { circle.removeFromSuperlayer() }
      circle.add(group, forKey: "ripple")
      CATransaction.commit()
    }

    private func animateArrows() {
      for (index, arrow) in arrows.enumerated() {
        arrow.layer.removeAllAnimations()
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [0.3, 1, 0.3]
        pulse.keyTimes = [0, 0.5, 1]
        pulse.duration = 0.45
        pulse.beginTime = CACurrentMediaTime() + Double(index) * 0.12
        pulse.fillMode = .backwards
        arrow.layer.add(pulse, forKey: "pulse")
      }
    }
  }
}
