#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint gobely_media_cache.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'gobely_media_cache'
  s.version          = '0.1.0'
  s.summary          = 'Native persistent media cache for Gobely.'
  s.description      = <<-DESC
Persistent HLS caching and native playback for the Gobely feed.
                       DESC
  s.homepage         = 'https://gobely.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Gobely' => 'engineering@gobely.com' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.dependency 'KTVHTTPCache', '~> 3.1.0'
  s.platform = :ios, '13.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'gobely_media_cache_privacy' => ['Resources/PrivacyInfo.xcprivacy']}
end
