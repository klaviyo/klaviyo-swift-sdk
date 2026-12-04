# Specs

This folder is a [CocoaPods source](https://guides.cocoapods.org/making/private-cocoapods.html). Each pod has one folder per release: `Specs/<Pod>/<version>/<Pod>.podspec`. It is the only place the podspecs live. There are no podspecs at the repository root.

CocoaPods trunk has been read-only since December 2, 2026, so releases after 5.6.0 are published only here. Releases up to and including 5.6.0 stay on trunk.

## Using it

Add both lines at the top of your Podfile, then keep your existing `pod` lines. The second line is still needed because `AnyCodable-FlightSchool` is on trunk.

```ruby
source 'https://github.com/klaviyo/klaviyo-swift-sdk.git'
source 'https://cdn.cocoapods.org/'
```

A Podfile that is not changed keeps resolving to 5.6.0, with no warning. If your project is already locked, run `pod update KlaviyoSwift KlaviyoSwiftExtension` (and the other Klaviyo pods you use) to move to a newer release.

## How it works with releases

- Each spec's `s.source` is the git tag for its version (`:tag => s.version.to_s`). The tag has to exist before the spec reaches `master`.
- CocoaPods reads this folder only from the repository's default branch. A feature branch cannot be a source.
- `bump-version.sh` adds the new version's folders and leaves older ones in place, so a Podfile pinned to an earlier release keeps resolving. `scripts/check-version.sh` fails if any of the five specs is missing or has a different version.
- After the legacy window (the May 2027 release), this folder is frozen, not deleted. Deleting it would leave Podfiles that still list the source with nothing to resolve.

## What stays working after the root podspecs were removed

Tested with CocoaPods on a local copy of this repository laid out like `master` after the move (no root podspecs, `Specs/` present), with a 5.6.0 tag taken from GitHub and a 5.7.0 tag on the new layout:

| Podfile | Result |
|---|---|
| `pod 'KlaviyoSwift', '5.6.0'` (trunk, an existing customer) | Works. With a cold CocoaPods cache it clones the `5.6.0` git tag and installs full sources. It does not read `master`. |
| `:git => <repo>, :tag => '5.6.0'` | Works. The 5.6.0 tag still contains its own root podspecs. |
| The two `source` lines above and `pod 'KlaviyoSwift', '5.6.0'` | Works. 5.6.0 is not in `Specs/`, so it resolves from trunk. |
| The two `source` lines above and the five pods pinned to a newer release | Works when the tag exists. All five pods install with their sources. |
| `:git => <repo>, :tag => '<a release after 5.6.0>'` | **Fails**: "Unable to find a specification for 'KlaviyoCore'". Those tags have no root podspecs. Use the `source` lines. |
| `:git => <repo>` with no ref, `:branch`, or `:commit` | **Fails** with the same message. `master` has no root podspecs. |
| `:path` to a checkout | **Fails**: "No podspec found". Pointing `:path` at a `Specs/<Pod>/<version>` folder installs an empty pod. Use `:podspec` with a spec whose `s.source` points at the branch or commit you want. |

Not tested: a `:git` pod pointed at the real GitHub remote after this lands (the test used a `file://` copy), other CocoaPods versions, and Xcode builds of the installed pods in this repository (the five pods installed with their full sources only).
