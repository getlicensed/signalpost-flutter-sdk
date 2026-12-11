Pod::Spec.new do |s|
  s.name             = 'signalpost_flutter'
  s.version          = '0.5.0'
  s.summary          = 'Push notifications for Flutter apps on Signalpost.'
  s.description      = <<-DESC
Registers the device with APNs, reports notification permission, and delivers
foreground, background and tap events to the signalpost_flutter Dart package.
                       DESC
  s.homepage         = 'https://github.com/getlicensed/signalpost-flutter-sdk'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'Signalpost'
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*', 'ServiceExtension/SignalpostReceipts.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.frameworks       = 'UserNotifications', 'SafariServices'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  s.resource_bundles = { 'signalpost_flutter_privacy' => ['Resources/PrivacyInfo.xcprivacy'] }
end
