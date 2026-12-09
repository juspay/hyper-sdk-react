# Loaded by hyper-sdk-react.podspec.
#
# HyperSDK 2.2.10+ ships as a Swift package (https://github.com/juspay/hypersdk-ios)
# made of *dynamic* binary frameworks plus a small Swift source target
# (HyperSDKDependencies). The podspec declares it with React Native's
# `spm_dependency`, which attaches the package to the hyper-sdk-react pod
# target. That gives the pod the headers, makes Xcode copy the frameworks
# into BUILT_PRODUCTS_DIR before the pod compiles, and merges
# HyperSDKDependencies into libhyper-sdk-react.a.
#
# Because the pod is a static library, nothing links the dynamic frameworks or
# embeds them in the app. Linking the SPM product into the app as well would
# duplicate HyperSDKDependencies, so instead:
#   - the podspec adds `-framework "HyperSDK"` to the app via user_target_xcconfig;
#   - this file hooks into React Native's SPM post_install step and adds a
#     script phase to every app target using hyper-sdk-react that embeds and
#     signs those frameworks plus every @rpath framework they load.
# Clients don't need to change their Podfile. When the app goes back to the
# CocoaPods HyperSDK (< 2.2.10), the same hook removes the phase again.

module HyperSdkReactSPM
  URL = "https://github.com/juspay/hypersdk-ios.git".freeze
  PRODUCT = "HyperSDK".freeze
  # Frameworks of the HyperSDK product that the app links directly.
  # JuspaySafeBrowser isn't a load command of HyperSDK (it is looked up at
  # runtime), so it has to be linked explicitly. Airborne and HyperCore are
  # picked up from HyperSDK's @rpath load commands by the embed script.
  LINKED_FRAMEWORKS = %w[HyperSDK JuspaySafeBrowser].freeze
  POD_NAME = "hyper-sdk-react".freeze
  PHASE_NAME = "[hyper-sdk-react] Embed HyperSDK frameworks".freeze
  APP_PRODUCT_TYPE = "com.apple.product-type.application".freeze

  # Mirrors what CocoaPods' "[CP] Embed Pods Frameworks" script does: copy
  # each framework without headers or modules, then sign it with the app's
  # identity.
  EMBED_SCRIPT = <<~'SH'
    set -e
    set -u
    set -o pipefail

    SRC_DIR="${BUILT_PRODUCTS_DIR}"
    DEST_DIR="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
    ROOTS="__LINKED_FRAMEWORKS__"

    for root in ${ROOTS}; do
      if [ ! -d "${SRC_DIR}/${root}.framework" ]; then
        echo "error: ${root}.framework not found in ${SRC_DIR}. Resolve Swift packages (File > Packages > Resolve Package Versions) and run pod install again."
        exit 1
      fi
    done
    mkdir -p "${DEST_DIR}"

    # Breadth-first walk over @rpath/<Name>.framework load commands, limited to
    # frameworks that the Swift package placed in BUILT_PRODUCTS_DIR.
    queue="${ROOTS}"
    seen=" "
    while [ -n "${queue}" ]; do
      name="${queue%% *}"
      if [ "${queue}" = "${name}" ]; then queue=""; else queue="${queue#* }"; fi
      case "${seen}" in *" ${name} "*) continue ;; esac
      seen="${seen}${name} "

      fw="${SRC_DIR}/${name}.framework"
      binary="${fw}/${name}"
      [ -f "${binary}" ] || continue

      echo "Embedding ${name}.framework"
      rsync -a --delete --links --filter "- CVS/" --filter "- .svn/" --filter "- .git/" --filter "- .hg/" \
        --filter "- Headers" --filter "- PrivateHeaders" --filter "- Modules" "${fw}" "${DEST_DIR}"

      if [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] && [ "${CODE_SIGNING_REQUIRED:-}" != "NO" ] && [ "${CODE_SIGNING_ALLOWED:-}" != "NO" ]; then
        /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" ${OTHER_CODE_SIGN_FLAGS:-} \
          --preserve-metadata=identifier,entitlements "${DEST_DIR}/${name}.framework"
      fi

      for dep in $(/usr/bin/otool -L "${binary}" | sed -n 's#^[[:space:]]*@rpath/\([^/]*\)\.framework/.*#\1#p'); do
        queue="${queue:+${queue} }${dep}"
      done
    done
  SH
    .sub("__LINKED_FRAMEWORKS__", LINKED_FRAMEWORKS.join(" ")).freeze

  # nil => HyperSDK comes from CocoaPods; otherwise the exact SPM version.
  @version = nil

  class << self
    attr_accessor :version

    def apply(installer)
      installer.aggregate_targets
        .select { |at| at.pod_targets.any? { |pt| pt.name == POD_NAME } }
        .group_by(&:user_project)
        .each do |project, aggregate_targets|
          next if project.nil?
          targets = aggregate_targets.flat_map(&:user_targets).uniq
          # Only apps embed frameworks. Hosted test bundles load them from the app.
          app_targets = targets.select { |t| t.respond_to?(:product_type) && t.product_type == APP_PRODUCT_TYPE }
          changed = version ? add_embed_phase(app_targets) : remove_embed_phase(targets)
          project.save if changed
        end
    end

    private

    def add_embed_phase(targets)
      changed = false
      targets.each do |target|
        phase = target.shell_script_build_phases.find { |p| p.name == PHASE_NAME }
        if phase.nil?
          phase = target.new_shell_script_build_phase(PHASE_NAME)
          changed = true
          log("Added '#{PHASE_NAME}' to #{target.name} (HyperSDK #{version} via Swift Package Manager)")
        end
        if phase.shell_script != EMBED_SCRIPT || !phase.always_out_of_date
          phase.shell_path = "/bin/sh"
          phase.shell_script = EMBED_SCRIPT
          phase.show_env_vars_in_log = "0"
          # The framework list is only known at build time, so the phase can't
          # declare outputs for dependency analysis.
          phase.always_out_of_date = "1"
          changed = true
        end
      end
      changed
    end

    def remove_embed_phase(targets)
      changed = false
      targets.each do |target|
        target.shell_script_build_phases.select { |p| p.name == PHASE_NAME }.each do |phase|
          phase.remove_from_project
          changed = true
          log("Removed '#{PHASE_NAME}' from #{target.name} (using the HyperSDK pod)")
        end
      end
      changed
    end

    def log(msg)
      ::Pod::UI.puts "[hyper-sdk-react] #{msg}".green
    end
  end

  # Prepended to React Native's SPMManager (scripts/cocoapods/spm.rb), whose
  # apply_on_post_install runs inside react_native_post_install.
  module PostInstallHook
    def apply_on_post_install(installer)
      super
      HyperSdkReactSPM.apply(installer)
    end

    private

    # RN warns that a static pod using a Swift package "might cause linker
    # errors". That doesn't apply to hyper-sdk-react: the app links and embeds
    # HyperSDK itself (see above), so drop that one warning. Warnings for
    # other pods are kept.
    def log_warning(msg)
      return if msg.to_s.start_with?("Pod #{HyperSdkReactSPM::POD_NAME} is using swift package")
      super
    end
  end

  def self.install_hook
    return true if @hook_installed
    return false unless defined?(::SPMManager) && ::SPMManager.method_defined?(:apply_on_post_install)
    ::SPMManager.prepend(PostInstallHook)
    @hook_installed = true
  end
end
