Pod::Spec.new do |s|
  s.name             = "KlaviyoContentExtension"
  s.version          = "5.6.0"
  s.summary          = "Display Klaviyo carousel push notifications in a Notification Content Extension"

  s.description      = <<-DESC
                          Renders Klaviyo carousel push notifications as swipeable cards. Use it in a Notification Content Extension target. Written in Swift.
                       DESC

  s.homepage         = "https://github.com/klaviyo/klaviyo-swift-sdk"
  s.license          = { :type => "MIT", :file => "LICENSE" }
  s.author           = { "Mobile @ Klaviyo" => "mobile@klaviyo.com" }
  s.source           = { :git => "https://github.com/klaviyo/klaviyo-swift-sdk.git", :tag => s.version.to_s }
  s.swift_version = '5.7'
  s.platform = :ios
  s.ios.deployment_target = '13.0'
  s.source_files = 'Sources/KlaviyoContentExtension/**/*.swift'
  s.frameworks = 'UserNotifications', 'UserNotificationsUI', 'SwiftUI'
  s.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '-package-name KlaviyoSwiftExtension' }
  s.dependency     'KlaviyoSwiftExtension', '~> 5.6.0'
end
