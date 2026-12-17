platform :ios, '18.6'
use_frameworks!

target 'optiTAG' do
  pod 'onnxruntime-objc', '1.24.2'
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    next unless target.name == 'onnxruntime-objc'

    # ONNX Runtime 1.24.2 uses quoted includes in its public framework headers.
    target.build_configurations.each do |config|
      config.build_settings['ENABLE_MODULE_VERIFIER'] = 'NO'
    end
  end
end
