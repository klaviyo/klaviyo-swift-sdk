#!/usr/bin/env bash
# Verifies the legacy CocoaPods path for a klaviyo-swift-sdk release.
# Installs the release through the CocoapodsExample app, whose Podfile is the customer shape (the
# two source lines and exact pins), asserts all nine Klaviyo pods resolved to exactly the release
# version (never the frozen trunk 5.6.0), and builds the app with its notification service extension.
#
# Usage: scripts/pods-verify.sh <version> [--ref <git-ref>] [work-dir]
#
# Two modes:
#
#   After publishing (no --ref). <version> is an existing tag. The specs are read from a checkout
#   of that tag, not from the default branch, because at release time the tag exists before
#   Specs/ reaches master. This proves the specs at the tag are correct. It does not prove the
#   public `source 'https://github.com/klaviyo/klaviyo-swift-sdk.git'` line resolves; that needs
#   the specs on master and is checked after the release is promoted.
#
#   Before publishing (--ref). <version> has no tag yet, and <git-ref> is the commit to release.
#   The script makes a local repository from that commit with <version> as a local tag and tells
#   git to serve it in place of the public GitHub URL, for this script's commands only. The
#   Podfile then uses the same two public source lines a customer writes, and the specs' own
#   `s.source` (the public URL at tag <version>) resolves to the local tag. Nothing is pushed.
set -euo pipefail

VERSION="${1:?usage: pods-verify.sh <version> [--ref <git-ref>] [work-dir]}"
shift
REF=""
if [ "${1:-}" = "--ref" ]; then
  REF="${2:?--ref needs a git ref}"
  shift 2
fi
WORK_DIR="${1:-$(mktemp -d)}"
PUBLIC_URL="https://github.com/klaviyo/klaviyo-swift-sdk.git"
REPO_URL="${PODS_VERIFY_REPO_URL:-$PUBLIC_URL}"
PODS=(KlaviyoCore KlaviyoSwift KlaviyoForms KlaviyoLocation KlaviyoSwiftExtension KlaviyoFoundation KlaviyoInboxCore KlaviyoInbox KlaviyoInboxExtension)
TAG="$VERSION" # specs/tags carry the full version, including a prerelease suffix

mkdir -p "$WORK_DIR"
cd "$WORK_DIR"
WORK_DIR="$(pwd -P)" # absolute, so the file:// URLs below resolve for a relative work-dir argument

# --- 1. A source repo for the specs.
echo "::group::Prepare specs source for $VERSION${REF:+ at $REF}"
rm -rf specs-src specs-source.git cp-home
if [ -n "$REF" ]; then
  # Before publishing: the commit to release, with a local tag standing in for the future one.
  git init --quiet specs-src
  git -C specs-src remote add origin "$REPO_URL"
  git -C specs-src fetch --quiet --depth 1 origin "$REF"
  git -C specs-src checkout --quiet -b master FETCH_HEAD
  git -C specs-src tag "$TAG"
else
  # After publishing: only the tag, so default-branch rules don't matter.
  git clone --quiet --depth 1 --branch "$TAG" "$REPO_URL" specs-src
  # CocoaPods reads the checked-out branch of a source clone, so make one branch the default.
  git -C specs-src checkout --quiet -b master 2>/dev/null || git -C specs-src checkout --quiet master
fi
test -d specs-src/Specs || { echo "::error::$TAG has no Specs/ directory"; exit 1; }
if ls specs-src/*.podspec >/dev/null 2>&1; then echo "note: root podspecs still present at $TAG"; fi
for pod in "${PODS[@]}"; do
  spec="specs-src/Specs/$pod/$VERSION/$pod.podspec"
  test -f "$spec" || { echo "::error::missing $spec"; exit 1; }
done
git clone --quiet --bare specs-src specs-source.git
if [ -n "$REF" ]; then
  # Serve the local repository wherever CocoaPods or git asks for the public URL, for this run only,
  # and keep CocoaPods' cache and spec repos out of the machine's own.
  export GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0="url.file://$WORK_DIR/specs-source.git.insteadOf"
  export GIT_CONFIG_VALUE_0="$PUBLIC_URL"
  export CP_HOME_DIR="$WORK_DIR/cp-home"
  SPECS_SOURCE="$PUBLIC_URL"
else
  SPECS_SOURCE="file://$WORK_DIR/specs-source.git"
fi
echo "::endgroup::"

# --- 2. The customer-shape app: CocoapodsExample, taken from the same commit or tag as the specs.
#        bump-version.sh rewrites its pins each release, so a stale example fails here too.
#        The example reads sibling folders (Shared/), so the whole examples folder is copied.
EXAMPLES_SRC="specs-src/Examples/KlaviyoSwiftExamples"
test -f "$EXAMPLES_SRC/CocoapodsExample/Podfile" || { echo "::error::$TAG has no $EXAMPLES_SRC/CocoapodsExample/Podfile"; exit 1; }
rm -rf examples && cp -R "$EXAMPLES_SRC" examples
cd examples/CocoapodsExample
stale=$(grep -E "^[[:space:]]*pod[[:space:]]+'Klaviyo[A-Za-z]*'" Podfile | grep -v "'$VERSION'" || true)
if [ -n "$stale" ]; then
  echo "::error::CocoapodsExample/Podfile is not pinned to $VERSION (bump-version.sh should have updated it):"
  echo "$stale"
  exit 1
fi
# After publishing, the first source line points at the tag checkout instead of the public URL.
if [ "$SPECS_SOURCE" != "$PUBLIC_URL" ]; then
  sed -i.bak "s#^source '$PUBLIC_URL'#source '$SPECS_SOURCE'#" Podfile && rm Podfile.bak
fi
rm -f Podfile.lock

echo "::group::pod install"
cat Podfile
pod install --repo-update
echo "::endgroup::"

# --- 3. Assert every Klaviyo pod is exactly the release version. A silent fallback to the
#        frozen trunk 5.6.0 would pass `pod install` and fail later, so check the lockfile.
echo "::group::Check resolved versions"
fail=0
for pod in "${PODS[@]}"; do
  resolved=$(sed -n -E "s/^  - $pod \(([^)]+)\).*/\1/p" Podfile.lock | head -1)
  if [ "$resolved" != "$VERSION" ]; then
    echo "::error::$pod resolved to '${resolved:-nothing}', expected $VERSION"
    fail=1
  else
    echo "$pod $resolved"
  fi
done
[ "$fail" = 0 ] || exit 1
echo "::endgroup::"

# --- 4. Build the app. The extension is embedded in it, so a missing .appex means it did not build.
echo "::group::xcodebuild (iOS Simulator)"
xcodebuild build \
  -workspace CocoapodsExample.xcworkspace \
  -scheme CocoapodsExample \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$WORK_DIR/DerivedData" \
  CODE_SIGNING_ALLOWED=NO
echo "::endgroup::"
appex=$(find "$WORK_DIR/DerivedData/Build/Products" -name '*.appex' -path '*PlugIns*' | head -1)
test -n "$appex" || { echo "::error::the notification service extension was not built or embedded"; exit 1; }

echo "✅ klaviyo-swift-sdk $VERSION${REF:+ ($REF)} installed through the legacy CocoaPods source and built for iOS Simulator"
