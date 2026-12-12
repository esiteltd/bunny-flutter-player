#
# CocoaPods is NOT supported for this plugin.
#
# The plugin depends on the official Bunny Stream iOS SDK
# (https://github.com/BunnyWay/bunny-stream-ios), which is distributed only via
# Swift Package Manager. Enable SPM for your Flutter app instead:
#
#   flutter config --enable-swift-package-manager
#
# This podspec exists so `pod install` fails with a clear message rather than
# producing a build that cannot resolve `import BunnyStreamPlayer`.
#
Pod::Spec.new do |s|
  s.name             = 'bunny_stream_player'
  s.version          = '0.0.1'
  s.summary          = 'Native Bunny Stream player for Flutter (Swift Package Manager only on iOS).'
  s.description      = <<-DESC
Presents the Bunny Stream iOS SDK player full-screen. Requires Swift Package Manager.
                       DESC
  s.homepage         = 'https://github.com/BunnyWay/bunny-stream-ios'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'bunny_stream_player' => 'noreply@example.com' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '15.0'
  s.swift_version    = '5.0'

  raise Pod::Informative, <<~MSG
    bunny_stream_player: CocoaPods is not supported on iOS because the Bunny Stream
    iOS SDK is only available through Swift Package Manager.
    Run `flutter config --enable-swift-package-manager` and rebuild your app.
  MSG
end
