Pod::Spec.new do |s|
  s.name = 'bass_player'
  s.version = '0.1.0'
  s.summary = 'BASS playback for CyShineMusic.'
  s.homepage = 'https://github.com/KevinllBin/CyShineMusic'
  s.author = 'CyShineMusic'
  s.license = { :type => 'See the bundled BASS and add-on licenses' }
  s.source = { :path => '.' }
  s.platform = :ios, '15.0'
  s.dependency 'Flutter'
  s.source_files = 'Classes/**/*.{h,m}'
  s.public_header_files = 'Classes/BassPlayerPlugin.h'
  s.vendored_frameworks = 'Vendor/*.framework'
  s.resources = 'Vendor/*.txt'
  s.frameworks = 'Network'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'HEADER_SEARCH_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/Vendor"',
    'FRAMEWORK_SEARCH_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/Vendor"',
    'OTHER_LDFLAGS' => '$(inherited) -framework bass -framework bass_fx',
  }
end
