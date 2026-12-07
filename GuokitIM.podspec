# guokit IM iOS 原生客户端 SDK 的 CocoaPods 清单。主分发渠道是 SPM（Package.swift），
# 这份只给 uni-app x 插件用：HBuilderX 只带 SPM 依赖时构建有缺陷（传递依赖找不到），
# 带 CocoaPods 依赖时才正常。不发 trunk，插件 config.json 用 git + tag 直接引本仓库。
# SwiftCentrifuge 在 trunk 上只到 0.9.0，使用方要同时用 git + tag 引 centrifuge-swift 0.11.0。
Pod::Spec.new do |s|
  s.name                  = 'GuokitIM'
  s.module_name           = 'GuokitIM'
  s.version               = '0.31.0'
  s.summary               = 'guokit IM iOS 原生客户端 SDK'
  s.homepage              = 'https://github.com/guokit/guokit-im-sdk'
  s.license               = { :type => 'MIT', :file => 'LICENSE' }
  s.author                = { 'guokit' => 'https://github.com/guokit' }
  # version 是 iOS SDK 版本（GuokitIMInfo.version）；仓库 tag 是整个 SDK 仓的版本，podspec 从 v0.23.0 起才有，source 的 tag 指向含这个 iOS 版本代码的仓库 tag。
  s.source                = { :git => 'https://github.com/guokit/guokit-im-sdk.git', :tag => 'v0.31.0' }
  s.ios.deployment_target = '15.0'
  s.swift_versions        = ['5.0']
  s.source_files          = 'ios/Sources/GuokitIM/**/*.swift'
  s.libraries             = 'sqlite3'
  s.dependency 'SwiftCentrifuge', '0.11.0'
end
