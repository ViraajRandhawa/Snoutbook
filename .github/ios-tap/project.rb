# Makes the Xcode project for TapTests.swift: a UI test on its own, so the app's
# project needs no second target. Usage: ruby project.rb <folder of TapTests.swift>
require 'xcodeproj'

dir = File.expand_path(ARGV.fetch(0))
project = Xcodeproj::Project.new(File.join(dir, 'Tap.xcodeproj'))
target = project.new_target(:ui_test_bundle, 'Tap', :ios, '16.0')
target.add_file_references([project.new_file(File.join(dir, 'TapTests.swift'))])
target.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.snoutbook.taptests', 'GENERATE_INFOPLIST_FILE' => 'YES',
    'SWIFT_VERSION' => '5.0', 'CODE_SIGNING_ALLOWED' => 'NO'
  )
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_test_target(target)
scheme.save_as(project.path, 'Tap')
