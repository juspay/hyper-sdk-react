#!/usr/bin/env node
// Runs as hyper-sdk-react's own `postinstall`. Rewrites the
// `hyperSdkVersion` literal in Package.swift with hyperSdkIOSVersion from
// the consuming app's package.json (found via INIT_CWD, the directory
// `npm install` was originally run from).
const fs = require('fs');
const path = require('path');

// Single source of truth for the base version — also read directly by
// hyper-sdk-react.podspec via package["hyperSdkIOSVersion"].
const ownPackageJson = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'package.json'), 'utf8'));
const BASE_HYPER_SDK_VERSION = ownPackageJson.hyperSdkIOSVersion;

const packageSwiftPath = path.join(__dirname, '..', 'Package.swift');
const versionLinePattern = /var hyperSdkVersion: Version = "[^"]+"/;

// HyperSDK versions are published under two spellings:
//   CocoaPods: X.Y.Z and X.Y.Z.N     (e.g. 2.2.10, 2.2.10.1)
//   SPM:       X.Y.Z and X.Y.Z-rc.N  (e.g. 2.2.10, 2.2.10-rc.1)
// X.Y.Z.N and X.Y.Z-rc.N are the same release, a patch published *after*
// X.Y.Z (so not a semver pre-release). Either spelling is accepted in
// hyperSdkIOSVersion; versions compare as [X, Y, Z, N] and Package.swift gets
// the SPM spelling. Keep in sync with scripts/hyper-sdk-version.rb.
const VERSION_PATTERN = /^\s*v?(\d+)\.(\d+)\.(\d+)(?:(?:\.|-rc\.)(\d+))?\s*$/;

function parseVersion(version) {
  const match = VERSION_PATTERN.exec(String(version));
  return match ? match.slice(1).map((part) => Number(part || 0)) : null;
}

function compareVersions(a, b) {
  const partsA = parseVersion(a);
  const partsB = parseVersion(b);
  for (let i = 0; i < 4; i++) {
    if (partsA[i] !== partsB[i]) return partsA[i] - partsB[i];
  }
  return 0;
}

function toSpmVersion(version) {
  const [x, y, z, n] = parseVersion(version);
  return n === 0 ? `${x}.${y}.${z}` : `${x}.${y}.${z}-rc.${n}`;
}

function resolveEffectiveVersion() {
  try {
    const appDir = process.env.INIT_CWD || process.cwd();
    const appPackageJson = JSON.parse(fs.readFileSync(path.join(appDir, 'package.json'), 'utf8'));
    const overrideVersion = appPackageJson.hyperSdkIOSVersion;
    if (typeof overrideVersion === 'string' && overrideVersion.length > 0) {
      if (!parseVersion(overrideVersion)) {
        console.warn(`[hyper-sdk-react] Ignoring hyperSdkIOSVersion "${overrideVersion}": expected X.Y.Z, X.Y.Z.N or X.Y.Z-rc.N.`);
      } else if (compareVersions(overrideVersion, BASE_HYPER_SDK_VERSION) > 0) {
        return overrideVersion;
      }
    }
  } catch (e) {
    // No app package.json found / unreadable / no override — fall through to base.
  }
  return BASE_HYPER_SDK_VERSION;
}

const effectiveVersion = toSpmVersion(resolveEffectiveVersion());
const packageSwiftContents = fs.readFileSync(packageSwiftPath, 'utf8');
const updatedContents = packageSwiftContents.replace(
  versionLinePattern,
  `var hyperSdkVersion: Version = "${effectiveVersion}"`
);

if (updatedContents !== packageSwiftContents) {
  fs.writeFileSync(packageSwiftPath, updatedContents);
}

// Clean up the old (pre-direct-rewrite) local file, if present from an
// earlier install of this package.
const legacyLocalVersionFile = path.join(__dirname, '..', '.hyper-sdk-version');
if (fs.existsSync(legacyLocalVersionFile)) {
  fs.unlinkSync(legacyLocalVersionFile);
}
