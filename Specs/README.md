# Specs

This folder is a [CocoaPods source](https://guides.cocoapods.org/making/private-cocoapods.html). Each pod has one folder per release: `Specs/<Pod>/<version>/<Pod>.podspec`.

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
- Each release adds a new version folder and leaves older ones in place, so a Podfile pinned to an earlier release keeps resolving.
- After the legacy window (the May 2027 release), this folder is frozen, not deleted. Deleting it would leave Podfiles that still list the source with nothing to resolve.
