# Loaded by hyper-sdk-react.podspec. Keep in sync with the JS copy in
# scripts/write-hyper-sdk-version.js (used for the fully-SPM integration).
#
# HyperSDK versions are published under two spellings:
#   CocoaPods: X.Y.Z  and  X.Y.Z.N        (e.g. 2.2.10, 2.2.10.1)
#   SPM:       X.Y.Z  and  X.Y.Z-rc.N     (e.g. 2.2.10, 2.2.10-rc.1)
# X.Y.Z.N and X.Y.Z-rc.N are the same release (the 2.2.10-rc.1 tag ships the
# 2.2.10.1 binary). It's a patch published *after* X.Y.Z, so the semver
# pre-release ordering (2.2.10-rc.1 < 2.2.10) does not apply.
#
# Either spelling is accepted in hyperSdkIOSVersion. Versions are compared as
# [X, Y, Z, N] (N = 0 when absent) and written in the format of the target
# package manager.

module HyperSdkReactVersion
  PATTERN = /\A\s*v?(\d+)\.(\d+)\.(\d+)(?:(?:\.|-rc\.)(\d+))?\s*\z/

  # Returns [X, Y, Z, N] or nil if the string is not a supported HyperSDK version.
  def self.parse(version)
    match = PATTERN.match(version.to_s)
    match && match.captures.map(&:to_i)
  end

  def self.compare(a, b)
    parse(a) <=> parse(b)
  end

  def self.cocoapods(version)
    x, y, z, n = parse(version)
    n.zero? ? "#{x}.#{y}.#{z}" : "#{x}.#{y}.#{z}.#{n}"
  end

  def self.spm(version)
    x, y, z, n = parse(version)
    n.zero? ? "#{x}.#{y}.#{z}" : "#{x}.#{y}.#{z}-rc.#{n}"
  end
end
