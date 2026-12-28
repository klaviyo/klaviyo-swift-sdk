#!/bin/bash
# bump-version.sh - Update SDK version across all files in the repository
#
# Usage:
#   ./bump-version.sh [version]
#
# If version is not provided, the script will prompt for it.

set -e

# In-place sed that works with both BSD (macOS) and GNU (Linux) sed.
sed_inplace() {
  local file="${@: -1}"
  sed -i.bak "$@" && rm -f "$file.bak"
}

# File paths
VERSION_SWIFT="Sources/KlaviyoCore/Utils/Version.swift"

# Extract current version from Version.swift
currentVersion=$(grep '__klaviyoSwiftVersion' "$VERSION_SWIFT" | sed 's/.*"\(.*\)"/\1/')

if [[ -z "$currentVersion" ]]; then
  echo "Error: Could not extract current version from $VERSION_SWIFT"
  exit 1
fi

# Get new version from argument or prompt
if [[ -z "$1" ]]; then
  echo "Current version: $currentVersion"
  read -rp "Enter new version: " newVersion
else
  newVersion="$1"
fi

# Validate input
if [[ -z "$newVersion" ]]; then
  echo "Error: Version cannot be empty"
  exit 1
fi

if [[ "$newVersion" == "$currentVersion" ]]; then
  echo "Version is already $currentVersion - nothing to do"
  exit 0
fi

PODS="KlaviyoCore KlaviyoSwift KlaviyoSwiftExtension KlaviyoForms KlaviyoLocation KlaviyoFoundation KlaviyoInboxCore KlaviyoInbox KlaviyoInboxExtension"

# Preflight: confirm the repo is consistent at the current version and the new version's folders are free,
# before any file is changed, so a failed bump never leaves a half-bumped repo. The first check is the
# same scripts/check-version.sh the release workflows run, so the report reads the same way.
# GITHUB_ENV is cleared so the preflight does not set the release workflows' Slack variables.
if ! GITHUB_ENV="" bash scripts/check-version.sh "$currentVersion"; then
  echo ""
  echo "❌ Cannot bump $currentVersion -> $newVersion: the repo is not consistent at $currentVersion. Nothing was changed."
  echo "Version.swift says $currentVersion and the nine podspecs must be at Specs/<Pod>/$currentVersion/."
  echo "Specs/KlaviyoSwift currently holds: $(find Specs/KlaviyoSwift -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sed 's|.*/||' | tr '\n' ' ')"
  exit 1
fi

existing=""
for pod in $PODS; do
  if [[ -e "Specs/$pod/$newVersion" ]]; then
    existing="$existing\n❌ Specs/$pod/$newVersion already exists"
  fi
done
if [[ -n "$existing" ]]; then
  echo -e "❌ Cannot bump to $newVersion: its podspec folders already exist. Nothing was changed.$existing"
  exit 1
fi

echo "Bumping version: $currentVersion -> $newVersion"
echo ""

# 1. Update Version.swift
echo "Updating $VERSION_SWIFT..."
sed_inplace "s/__klaviyoSwiftVersion = \"$currentVersion\"/__klaviyoSwiftVersion = \"$newVersion\"/" "$VERSION_SWIFT"

# 2. Add the new version's podspecs under Specs/<Pod>/<version>/ and leave the old version in place,
#    because a Podfile pinned to an earlier release must keep resolving. The podspec is copied from the
#    current version's folder, then the version and the Klaviyo dependency pins are rewritten.
echo "Updating podspecs..."
for pod in $PODS; do
  from="Specs/$pod/$currentVersion/$pod.podspec"
  to_dir="Specs/$pod/$newVersion"
  mkdir -p "$to_dir"
  cp "$from" "$to_dir/$pod.podspec"
done

for pod in $PODS; do
  podspec="Specs/$pod/$newVersion/$pod.podspec"
  sed_inplace "s/s.version          = \"$currentVersion\"/s.version          = \"$newVersion\"/" "$podspec"
  # matches any s.dependency 'Klaviyo<Module>', '~> <version>' pin
  sed_inplace "s/'Klaviyo\([A-Za-z]*\)', '~> $currentVersion'/'Klaviyo\1', '~> $newVersion'/g" "$podspec"
done

# 3. Update test files/snapshots with hardcoded versions
echo "Updating test files..."

# NetworkSessionTests.swift
sed_inplace "s/klaviyo-swift\/$currentVersion/klaviyo-swift\/$newVersion/g" "Tests/KlaviyoCoreTests/NetworkSessionTests.swift"

echo "Updating test snapshots..."

escapedCurrent="${currentVersion//./\\.}"

while IFS= read -r snapshot; do
  sed_inplace -E "s/(^|[^0-9.])$escapedCurrent($|[^0-9.])/\1$newVersion\2/g" "$snapshot"
done < <(find Tests -type d -name __Snapshots__ -exec grep -rlF "$currentVersion" {} + 2>/dev/null)

# 4. Update example app Podfile
EXAMPLE_PODFILE="Examples/KlaviyoSwiftExamples/CocoapodsExample/Podfile"
if [[ -f "$EXAMPLE_PODFILE" ]]; then
  echo "Updating $EXAMPLE_PODFILE..."
  # Update version-pinned pod references
  sed_inplace "s/'KlaviyoSwift', '$currentVersion'/'KlaviyoSwift', '$newVersion'/g" "$EXAMPLE_PODFILE"
  sed_inplace "s/'KlaviyoForms', '$currentVersion'/'KlaviyoForms', '$newVersion'/g" "$EXAMPLE_PODFILE"
  sed_inplace "s/'KlaviyoSwiftExtension', '$currentVersion'/'KlaviyoSwiftExtension', '$newVersion'/g" "$EXAMPLE_PODFILE"
  sed_inplace "s/'KlaviyoLocation', '$currentVersion'/'KlaviyoLocation', '$newVersion'/g" "$EXAMPLE_PODFILE"
  sed_inplace "s/'KlaviyoInbox', '$currentVersion'/'KlaviyoInbox', '$newVersion'/g" "$EXAMPLE_PODFILE"
  sed_inplace "s/'KlaviyoInboxExtension', '$currentVersion'/'KlaviyoInboxExtension', '$newVersion'/g" "$EXAMPLE_PODFILE"
fi

# 5. Update example app project marketing versions
echo "Updating example app project versions..."

COCOAPODS_PROJECT="Examples/KlaviyoSwiftExamples/CocoapodsExample/CocoapodsExample.xcodeproj/project.pbxproj"
if [[ -f "$COCOAPODS_PROJECT" ]]; then
  sed_inplace "s/MARKETING_VERSION = $currentVersion;/MARKETING_VERSION = $newVersion;/g" "$COCOAPODS_PROJECT"
fi

SPM_PROJECT="Examples/KlaviyoSwiftExamples/SPMExample/SPMExample.xcodeproj/project.pbxproj"
if [[ -f "$SPM_PROJECT" ]]; then
  sed_inplace "s/MARKETING_VERSION = $currentVersion;/MARKETING_VERSION = $newVersion;/g" "$SPM_PROJECT"
fi

echo ""
echo "✅ Version bumped from $currentVersion to $newVersion"
