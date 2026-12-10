Pod::Spec.new do |s|
  s.name             = 'taglib_tagger'
  s.version          = '0.1.0'
  s.summary          = 'Cross-platform audio tag reader and writer powered by TagLib 2.x.'
  s.description      = 'Cross-platform audio tag reader and writer powered by TagLib 2.x via dart:ffi.'
  s.homepage         = 'https://github.com/taglib/taglib'
  s.license          = { :type => 'MPL-1.1' }
  s.author           = { 'CyshineMusic' => 'dev@cyshine.music' }

  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.libraries = 'c++', 'z'

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) TAGLIB_STATIC=1',
  }
end
