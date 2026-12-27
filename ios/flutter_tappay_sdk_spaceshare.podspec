#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint flutter_tappay_sdk_spaceshare.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'flutter_tappay_sdk_spaceshare'
  s.version          = '0.5.0'
  s.summary          = 'TapPay credit card and Apple Pay integration for Flutter on iOS.'
  s.description      = <<-DESC
Uses the bundled TapPay iOS SDK to generate card and Apple Pay primes for server-side payment.
                       DESC
  s.homepage         = 'https://github.com/WeiHuangTaiwan/flutter_tappay_sdk_spaceshare'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'SpaceShare Limited'
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '11.0'

  s.vendored_frameworks = 'TPDirect.xcframework'
  s.resources = 'TPDirectResource/**/*'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
