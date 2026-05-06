Pod::Spec.new do |s|
  s.name             = 'reflect_sdk'
  s.version          = '1.0.0'
  s.summary          = 'Reflect MMP SDK for Flutter — mobile attribution, event tracking, deep linking, and SKAN.'
  s.description      = <<-DESC
Reflect SDK Flutter plugin for iOS. Provides mobile attribution, event tracking,
deep linking, and SKAN conversion value management.
                       DESC
  s.homepage         = 'https://reflect.bablu147147.workers.dev'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = { 'Retroage Engineering' => 'hello@retroage.dev' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'

  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'

  s.dependency 'Flutter'

  s.frameworks = 'UIKit', 'AdSupport', 'StoreKit'
  s.weak_frameworks = 'AppTrackingTransparency', 'AdAttributionKit'

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
  }
end
