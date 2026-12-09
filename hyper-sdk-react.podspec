require "json"

package = JSON.parse(File.read(File.join(__dir__, "package.json")))

rn_minor_version = 0
rn_major_version = 0
  [
  '../react-native/package.json',
  '../../react-native/package.json',
  '../../../react-native/package.json',
  ].each do |relative_path|
  if rn_minor_version == 0
    rn_package_json_path = File.join(__dir__, relative_path)
    if File.exist?(rn_package_json_path)
      begin
        package1  = JSON.parse(File.read(rn_package_json_path))
        version = package1 ['version']
        if version == '*' || version.include?('*')
          rn_minor_version = 80
          rn_major_version = 0
        else
          version_parts = version.split('.')
          rn_major_version = version_parts[0].to_i
          rn_minor_version = version_parts[1].to_i
        end
        break
      rescue => e
      end
    end
  end
  end

#Fallback - search in common locations
if rn_minor_version == 0
 common_paths = [
   File.expand_path('../node_modules/react-native/package.json', Dir.pwd),
   File.expand_path('example/node_modules/react-native/package.json', __dir__),
   File.expand_path('node_modules/react-native/package.json', Dir.pwd),
   File.expand_path('../../node_modules/react-native/package.json', __dir__),
 ]
  common_paths.each do |path|
   if File.exist?(path)
     begin
       package1  = JSON.parse(File.read(path))
       version = package1 ['version']
       if version == '*' || version.include?('*')
         rn_minor_version = 80
         rn_major_version = 0
       else
         version_parts = version.split('.')
         rn_major_version = version_parts[0].to_i
         rn_minor_version = version_parts[1].to_i
       end
       break
     rescue => e
     end
   end
 end
end

# Fallback if still not found
if rn_minor_version == 0
  rn_minor_version = 77
  rn_major_version = 0
end
puts ("Found react native minor version as #{rn_major_version}.#{rn_minor_version}").yellow

folly_compiler_flags = '-DFOLLY_NO_CONFIG -DFOLLY_MOBILE=1 -DFOLLY_USE_LIBCPP=1 -DFOLLY_CFG_NO_COROUTINES=1 -Wno-comma -Wno-shorten-64-to-32'

# hyperSdkIOSVersion accepts both X.Y.Z.N (CocoaPods) and X.Y.Z-rc.N (SPM)
# spellings; see scripts/hyper-sdk-version.rb.
require_relative "scripts/hyper-sdk-version"

hyper_sdk_version = package["hyperSdkIOSVersion"]

# The consuming app's package.json (hyperSdkIOSVersion, useHyperSdkSPM).
apps_package = {}
begin
 package_json_path = File.expand_path(File.join(__dir__, "../../package.json"))
 apps_package = JSON.parse(File.read(package_json_path)) if File.exist?(package_json_path)
rescue => e
 puts ("An error occurred while reading the app's package.json. #{e.message}").red
end

begin
 if apps_package["hyperSdkIOSVersion"]
   override_version = apps_package["hyperSdkIOSVersion"].to_s
   if HyperSdkReactVersion.parse(override_version).nil?
     puts ("Ignoring the overriden SDK version present in package.json (#{override_version}): expected X.Y.Z, X.Y.Z.N or X.Y.Z-rc.N.").red
   elsif HyperSdkReactVersion.compare(override_version, hyper_sdk_version) > 0
     hyper_sdk_version = override_version
   elsif HyperSdkReactVersion.compare(override_version, hyper_sdk_version) < 0
     puts ("Ignoring the overriden SDK version present in package.json (#{override_version}) as there is a newer version present in the SDK (#{hyper_sdk_version}).").yellow
   end
 end
rescue => e
 puts ("An error occurred while overrding the IOS SDK Version. #{e.message}").red
end

puts ("HyperSDK Version: #{hyper_sdk_version}")

# HyperSDK can be consumed from Swift Package Manager
# (https://github.com/juspay/hypersdk-ios) even in CocoaPods apps, via React
# Native's `spm_dependency` helper (RN 0.75+).
#
# SPM is used when either:
#   - the app sets "useHyperSdkSPM": true in package.json (releases up to
#     2.2.10.1 are on both CocoaPods and SPM, so the app chooses), or
#   - the version is 2.2.10.2 or above, which is published only on SPM.
require_relative "scripts/hyper-sdk-spm"
hyper_sdk_spm_only_min_version = "2.2.10.2"
hyper_sdk_spm_url = HyperSdkReactSPM::URL
# Spelling each package manager publishes the release under.
hyper_sdk_pod_version = HyperSdkReactVersion.cocoapods(hyper_sdk_version)
hyper_sdk_spm_version = HyperSdkReactVersion.spm(hyper_sdk_version)

spm_flag = apps_package["useHyperSdkSPM"]
spm_requested = spm_flag == true || spm_flag.to_s.strip.downcase == "true"
spm_required = HyperSdkReactVersion.compare(hyper_sdk_version, hyper_sdk_spm_only_min_version) >= 0
if spm_required && (spm_flag == false || spm_flag.to_s.strip.downcase == "false")
  puts ("useHyperSdkSPM is false, but HyperSDK #{hyper_sdk_version} is only available via Swift Package Manager. Using Swift Package Manager.").yellow
end
use_spm_hypersdk = spm_requested || spm_required

spm_unavailable_reason =
  if !use_spm_hypersdk
    nil
  elsif !respond_to?(:spm_dependency, true)
    "it needs React Native 0.75+ (spm_dependency)"
  elsif !HyperSdkReactSPM.install_hook
    "hyper-sdk-react couldn't hook into React Native's SPM post_install step"
  end

if spm_unavailable_reason
  if spm_required
    raise "HyperSDK #{hyper_sdk_version} is only available via Swift Package Manager, but #{spm_unavailable_reason}. Upgrade React Native or use HyperSDK 2.2.10.1 or below"
  end
  puts ("useHyperSdkSPM is set, but Swift Package Manager can't be used: #{spm_unavailable_reason}. Falling back to the HyperSDK pod.").yellow
  use_spm_hypersdk = false
end

# Hook into RN's SPM post_install step: links the package into the app target
# in SPM mode, and removes it again when falling back to the HyperSDK pod.
if HyperSdkReactSPM.install_hook
  HyperSdkReactSPM.version = use_spm_hypersdk ? hyper_sdk_spm_version : nil
end

puts ("HyperSDK source: #{use_spm_hypersdk ? "Swift Package Manager (#{hyper_sdk_spm_version})" : "CocoaPods (#{hyper_sdk_pod_version})"}")

# Prepare source files based on RN version
source_files_array = ["ios/**/*.{h,m,mm,swift}"]
exclude_files = []

if rn_minor_version >= 78 || (rn_major_version > 0)
 source_files_array << "ios/latest/**/*.{h,m,mm,swift}"
 exclude_files << "ios/rn77/**/*"
else
 source_files_array << "ios/rn77/**/*.{h,m,mm,swift}"
 exclude_files << "ios/latest/**/*"
end

Pod::Spec.new do |s|
 s.name         = "hyper-sdk-react"
 s.version      = package["version"]
 s.summary      = package["description"]
 s.homepage     = package["homepage"]
 s.license      = package["license"]
 s.authors      = package["author"]

 s.platforms    = { :ios => "12.0" }
 s.source       = { :git => "https://github.com/juspay/hyper-sdk-react.git", :tag => "v#{s.version}" }

 s.static_framework = true
 s.compiler_flags = folly_compiler_flags
 s.pod_target_xcconfig = { "CLANG_CXX_LANGUAGE_STANDARD" => "c++20" }
 s.source_files = source_files_array

 # Set exclude files
 s.exclude_files = exclude_files

 s.dependency "React-Core"
 s.dependency "React-RCTAppDelegate"
 if use_spm_hypersdk
   spm_dependency(s,
     url: hyper_sdk_spm_url,
     requirement: { kind: "exactVersion", version: hyper_sdk_spm_version },
     products: [HyperSdkReactSPM::PRODUCT]
   )
   # The pod is static and can't link HyperSDK's dynamic frameworks itself;
   # the app links them here and embeds them via scripts/hyper-sdk-spm.rb.
   s.user_target_xcconfig = {
     "OTHER_LDFLAGS" => (["$(inherited)"] + HyperSdkReactSPM::LINKED_FRAMEWORKS.map { |f| "-framework \"#{f}\"" }).join(" ")
   }
 else
   s.dependency "HyperSDK", hyper_sdk_pod_version
 end
end
