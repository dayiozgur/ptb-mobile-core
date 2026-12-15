# Shared by the seven app Podfiles (<app>/ios/Podfile). See docs/release/XCODE-CLOUD.md.
#
# Google's ML Kit pods (GoogleMLKit 9.0.0: MLKit*, MLImage) ship an arm64 slice for devices and
# an x86_64 slice for the simulator, and exclude arm64 from simulator builds. Xcode 26+ on Apple
# Silicon has no x86_64 simulator, so a simulator build (Xcode Cloud "Test - iOS", local
# `flutter run` on a simulator) cannot link.
#
# google_mlkit_commons (>= 0.12.0) ships an opt-in helper that relabels the arm64 slice
# (LC_BUILD_VERSION platform iOS <-> iOS Simulator) per build and drops the arm64 exclusion.
# We keep that helper OFF by default, so device / archive / release builds are untouched
# (no extra build phase, vendored binaries not modified), and turn it on only when
#   PTB_MLKIT_SIM_ARM64=1
# is set for `pod install`:
#   - Xcode Cloud: tool/ci/xcode-cloud-post-clone.sh sets it for test actions only.
#   - Local simulator: cd <app>/ios && PTB_MLKIT_SIM_ARM64=1 pod install
#   - Back to device builds: cd <app>/ios && pod install   (restores the iOS label below)

require 'fileutils'

PTB_MLKIT_SIM_ENV = 'PTB_MLKIT_SIM_ARM64'.freeze
PTB_MLKIT_STATE_DIR = 'MLKitAppleSiliconSimulator'.freeze

def ptb_mlkit_simulator_patch(installer)
  pods_dir = File.expand_path(installer.sandbox.root.to_s)
  scripts_dir = File.join(File.dirname(pods_dir), '.symlinks', 'plugins',
                          'google_mlkit_commons', 'ios', 'scripts')
  state_dir = File.join(pods_dir, PTB_MLKIT_STATE_DIR)

  if ENV[PTB_MLKIT_SIM_ENV] == '1'
    helper = File.join(scripts_dir, 'apple_silicon_simulator.rb')
    unless File.exist?(helper)
      raise "[ptb] #{PTB_MLKIT_SIM_ENV}=1 but #{helper} is missing " \
            '(google_mlkit_commons >= 0.12.0 is required; run flutter pub get first)'
    end
    require helper
    mlkit_apple_silicon_simulator_patch(installer)
    Pod::UI.puts "[ptb] ML Kit arm64 simulator support ON (#{PTB_MLKIT_SIM_ENV}=1)."
  elsif File.directory?(state_dir)
    # An earlier install had the helper on and a simulator build may have relabelled the
    # vendored binaries. This install has no per-build relabel phase, so put the device
    # label back once; otherwise a device build would fail to link.
    patcher = File.join(scripts_dir, 'patch_arm64_simulator.py')
    ok = system('/usr/bin/env', 'python3', patcher, '--platform', 'iphoneos',
                '--pods-root', pods_dir)
    raise '[ptb] could not restore the ML Kit device slice; delete ios/Pods and run pod install' unless ok
    FileUtils.rm_rf(state_dir)
    Pod::UI.puts '[ptb] ML Kit arm64 simulator support OFF (device label restored).'
  end
end
