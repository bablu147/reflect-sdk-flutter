Pod::Spec.new do |s|
  s.name             = 'reflect_sdk'
  s.version          = '1.7.3'
  s.summary          = 'Reflect MMP SDK for Flutter — mobile attribution, event tracking, deep linking, and SKAN.'
  s.description      = <<-DESC
Reflect SDK Flutter plugin for iOS. Provides mobile attribution, event tracking,
deep linking, and SKAN conversion value management.
                       DESC
  s.homepage         = 'https://github.com/bablu147/reflect-sdk-flutter'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = { 'Retroage Engineering' => 'hello@retroage.dev' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'

  # Apple Privacy Manifest — required by App Store since 1 May 2024.
  # Declares data collected by this SDK (IDFA / IDFV / install_uuid,
  # product interaction, purchase history, server-inferred coarse location)
  # plus required-reason-code declarations (UserDefaults CA92.1, FileTimestamp
  # C617.1). See Classes/PrivacyInfo.xcprivacy for the manifest content.
  s.resource_bundles = {
    'ReflectFlutter' => ['Classes/PrivacyInfo.xcprivacy']
  }

  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'

  s.dependency 'Flutter'
  # Shared, wrapper-agnostic native engine (all SDK logic lives here), published from
  # github.com/bablu147/reflect-ios. Monorepo dev resolves it via a local-path pod in
  # the example Podfile; a published consumer gets it from CocoaPods trunk (or a
  # Podfile :git line). Also consumed by the Unity + RN wrappers.
  s.dependency 'ReflectCore', '~> 1.1'

  s.frameworks = 'UIKit', 'AdSupport', 'StoreKit'
  # AdServices: Apple Search Ads attribution token (iOS 14.3+), the iOS analog
  # of the Android Play Install Referrer. Weak-linked so older OSes are fine.
  # AdAttributionKit is deliberately absent — no source in the core or any
  # wrapper imports it; Reflect handles AAK postbacks server-side only.
  s.weak_frameworks = 'AppTrackingTransparency', 'AdServices'

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
  }
end
