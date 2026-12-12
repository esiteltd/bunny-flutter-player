import AVFoundation

/// Reference-counted playback audio session shared by every player the plugin shows (inline views
/// and the full-screen player). The first holder saves the app's category and switches to
/// `.playback` / `.moviePlayback` (so audio plays with the mute switch on, as the SDK itself does
/// when its view appears); the last one to leave restores what the app had.
@MainActor
enum BunnyAudioSession {
  private static var holders = 0
  private static var previousCategory: AVAudioSession.Category?
  private static var previousMode: AVAudioSession.Mode?
  private static var previousOptions: AVAudioSession.CategoryOptions?

  static func acquire() {
    holders += 1
    guard holders == 1 else { return }
    let session = AVAudioSession.sharedInstance()
    previousCategory = session.category
    previousMode = session.mode
    previousOptions = session.categoryOptions
    try? session.setCategory(.playback, mode: .moviePlayback, options: [])
    try? session.setActive(true)
  }

  static func release() {
    guard holders > 0 else { return }
    holders -= 1
    guard holders == 0, let category = previousCategory else { return }
    try? AVAudioSession.sharedInstance().setCategory(
      category,
      mode: previousMode ?? .default,
      options: previousOptions ?? []
    )
    previousCategory = nil
    previousMode = nil
    previousOptions = nil
  }
}
