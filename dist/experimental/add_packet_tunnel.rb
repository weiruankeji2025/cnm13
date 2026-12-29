#!/usr/bin/env ruby
# 把 ios/ 骨架 Swift 文件注入 flutter create 生成的 Runner 工程，
# 并新建 PacketTunnel Network Extension target（未签名实验构建用）。
# 用法（macOS，仓库根目录）：ruby dist/experimental/add_packet_tunnel.rb
# 依赖 xcodeproj gem：gem install xcodeproj（CI 里装）。
# 注意：本脚本未经 macOS 实跑验证，首次 CI 失败时按日志修，不要假装已验证。
require 'xcodeproj'

project_path = 'ios/Runner.xcodeproj'
abort "找不到 #{project_path}，先 flutter create --platforms=ios" unless File.exist?(project_path)
project = Xcodeproj::Project.open(project_path)
runner = project.targets.find { |t| t.name == 'Runner' }
abort '找不到 Runner target' unless runner

if project.targets.any? { |t| t.name == 'PacketTunnel' }
  puts 'PacketTunnel target 已存在，跳过'
  exit 0
end

ios_group = project.main_group['ios'] || project.main_group.new_group('ios', 'ios')

def add_file(group, path)
  group.files.find { |f| f.path == File.basename(path) } || group.new_file(path)
end

# Runner 侧：CoreChannel/TunnelManager/Shared 常量 + entitlements
runner_group = ios_group['Runner'] || ios_group.new_group('Runner', 'Runner')
%w[ios/Runner/CoreChannel.swift ios/Runner/TunnelManager.swift
   ios/Shared/TunnelConstants.swift].each do |path|
  runner.add_file_references([add_file(runner_group, path)])
end
runner.build_configurations.each do |c|
  c.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Runner/Runner.entitlements'
  c.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'org.weiruan.cnm13'
end

# PacketTunnel 扩展 target
deploy = runner.build_configurations.first.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] || '13.0'
ext = project.new_target(:app_extension, 'PacketTunnel', :ios, deploy)
ext_group = ios_group['PacketTunnel'] || ios_group.new_group('PacketTunnel', 'PacketTunnel')
%w[ios/PacketTunnel/PacketTunnelProvider.swift ios/PacketTunnel/CoreEngine.swift
   ios/Shared/TunnelConstants.swift].each do |path|
  ext.add_file_references([add_file(ext_group, path)])
end
ext.build_configurations.each do |c|
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'org.weiruan.cnm13.PacketTunnel'
  s['INFOPLIST_FILE'] = 'PacketTunnel/Info.plist'
  s['CODE_SIGN_ENTITLEMENTS'] = 'PacketTunnel/PacketTunnel.entitlements'
  s['SWIFT_VERSION'] = '5.0'
  s['SKIP_INSTALL'] = 'YES'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
end

# Runner 依赖扩展并嵌入 .appex
runner.add_dependency(ext)
embed = runner.new_copy_files_build_phase('Embed App Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
appex = ext.product_reference
build_file = embed.add_file_reference(appex)
build_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

project.save
puts 'PacketTunnel target 注入完成'
