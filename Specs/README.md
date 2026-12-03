# Specs (SPIKE, MAGE-1867)

Experimental CocoaPods spec tree so this repo can act as a CocoaPods `source` for the legacy install path (MAGE-1866).

Not for release. Do not merge without the decisions listed in the PR description.

```ruby
source 'https://github.com/klaviyo/klaviyo-swift-sdk.git'
source 'https://cdn.cocoapods.org/'
```

Each spec's `s.source` points at the `5.7.0` git tag, which does not exist yet.
