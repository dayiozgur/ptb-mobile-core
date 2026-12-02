#
# Native half of protoolbag_core (certificate-chain probe for pinning, jailbreak heuristics).
#
Pod::Spec.new do |s|
  s.name             = 'protoolbag_core'
  s.version          = '1.3.0'
  s.summary          = 'Native security helpers of the Protoolbag mobile core.'
  s.description      = <<-DESC
Certificate-chain SPKI probe (pinning) and jailbreak heuristics for protoolbag_core.
                       DESC
  s.homepage         = 'https://github.com/ozgurprotoolbag/protoolbag-mobile-core'
  s.license          = { :type => 'Proprietary' }
  s.author           = { 'Protoolbag' => 'security@protoolbag.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency       'Flutter'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
end
