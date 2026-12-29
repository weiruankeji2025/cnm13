#!/usr/bin/env ruby
# 把 ios/ 骨架 Swift 文件注入 flutter create 生成的 Runner 工程，
# 并新建 PacketTunnel Network Extension target（未签名实验构建用）。
# 用法（macOS，仓库根目录）：ruby dist/experimental/add_packet_tunnel.rb
# 依赖 xcodeproj gem：gem install xcodeproj（CI 里装）。
#
# 构建 #2 失败修复（2026-12-29）：flutter build ios --no-codesign 报
#   Multiple commands produce '.../Release-iphoneos/.appex'
# 根因：xcodeproj 的 new_target 不写 PRODUCT_NAME，扩展产物名解析为空，
# 产物路径退化成裸 '.appex'，与 Embed App Extensions 的拷贝目标撞车。
# 本版显式写死 PRODUCT_NAME/PRODUCT_MODULE_NAME/WRAPPER_EXTENSION 等
# 全部关键设置，产物固定 PacketTunnel.appex；脚本可重复运行，
# 已存在的 target/依赖/嵌入项会原地修复去重，不再 early-exit 跳过。
require 'xcodeproj'

project_path = 'ios/Runner.xcodeproj'
abort "找不到 #{project_path}，先 flutter create --platforms=ios" unless File.exist?(project_path)
project = Xcodeproj::Project.open(project_path)
runner = project.targets.find { |t| t.name == 'Runner' }
abort '找不到 Runner target' unless runner

ios_group = project.main_group['ios'] || project.main_group.new_group('ios', 'ios')

def add_file(group, path)
  group.files.find { |f| f.path == File.basename(path) } || group.new_file(path)
end

# 往 target 加源文件，已在 Sources 阶段的跳过，避免重复 build file
def add_sources(target, refs)
  existing = target.source_build_phase.files.map(&:file_ref)
  fresh = refs.reject { |r| existing.include?(r) }
  target.add_file_references(fresh) unless fresh.empty?
end

# Runner 侧：CoreChannel/TunnelManager/Shared 常量 + entitlements
runner_group = ios_group['Runner'] || ios_group.new_group('Runner', 'Runner')
add_sources(runner, %w[ios/Runner/CoreChannel.swift ios/Runner/TunnelManager.swift
                       ios/Shared/TunnelConstants.swift].map { |p| add_file(runner_group, p) })
runner.build_configurations.each do |c|
  c.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Runner/Runner.entitlements'
  c.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'org.weiruan.cnm13'
  # Runner 产物名兜底：为空时 Xcode 同样会产出无名 .app
  if c.build_settings['PRODUCT_NAME'].to_s.empty?
    c.build_settings['PRODUCT_NAME'] = '$(TARGET_NAME)'
  end
end

# PacketTunnel 扩展 target（已存在则复用并修复设置）
deploy = runner.build_configurations.first.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] || '13.0'
ext = project.targets.find { |t| t.name == 'PacketTunnel' }
ext ||= project.new_target(:app_extension, 'PacketTunnel', :ios, deploy)
ext_group = ios_group['PacketTunnel'] || ios_group.new_group('PacketTunnel', 'PacketTunnel')
add_sources(ext, %w[ios/PacketTunnel/PacketTunnelProvider.swift
                    ios/PacketTunnel/CoreEngine.swift
                    ios/Shared/TunnelConstants.swift].map { |p| add_file(ext_group, p) })

# 版本号跟 Runner 对齐，Info.plist 里的 $(MARKETING_VERSION) 等才有值
runner_cfg = runner.build_configurations.first.build_settings
marketing = runner_cfg['MARKETING_VERSION'] || '1.0'
build_no = runner_cfg['CURRENT_PROJECT_VERSION'] || '1'

ext.build_configurations.each do |c|
  s = c.build_settings
  # —— 产物命名（#2 失败根因，必须显式写死，不能靠继承）——
  s['PRODUCT_NAME'] = 'PacketTunnel'
  s['PRODUCT_MODULE_NAME'] = 'PacketTunnel'
  s['EXECUTABLE_NAME'] = '$(PRODUCT_NAME)'
  s['WRAPPER_EXTENSION'] = 'appex'
  s['PRODUCT_BUNDLE_PACKAGE_TYPE'] = 'XPC!'
  s['MACH_O_TYPE'] = 'mh_execute'
  # —— 身份与 Info.plist ——
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'org.weiruan.cnm13.PacketTunnel'
  s['INFOPLIST_FILE'] = 'PacketTunnel/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['DEVELOPMENT_LANGUAGE'] = 'en'
  s['MARKETING_VERSION'] = marketing
  s['CURRENT_PROJECT_VERSION'] = build_no
  # —— 签名与扩展约束 ——
  s['CODE_SIGN_ENTITLEMENTS'] = 'PacketTunnel/PacketTunnel.entitlements'
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  s['SKIP_INSTALL'] = 'YES'
  # —— 编译 ——
  s['SWIFT_VERSION'] = '5.0'
  s['CLANG_ENABLE_MODULES'] = 'YES'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = deploy
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['LD_RUNPATH_SEARCH_PATHS'] =
    ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
end

# 产品引用显式命名，确保 Embed 拷贝的是 PacketTunnel.appex 而非无名产物
appex = ext.product_reference
appex.name = 'PacketTunnel.appex'
appex.path = 'PacketTunnel.appex'
appex.explicit_file_type = 'wrapper.app-extension'
appex.include_in_index = '0'

# Runner 依赖扩展（去重）
unless runner.dependencies.any? { |d| d.target == ext }
  runner.add_dependency(ext)
end

# Embed App Extensions：复用已有阶段，同一 appex 只留一条拷贝指令，
# 重复条目正是 "Multiple commands produce" 的另一常见来源
embed = runner.copy_files_build_phases.find { |p| p.name == 'Embed App Extensions' }
embed ||= runner.new_copy_files_build_phase('Embed App Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
embed.dst_path = ''
appex_files = embed.files.select { |f| f.file_ref == appex }
appex_files.drop(1).each { |f| embed.remove_build_file(f) }
if appex_files.empty?
  build_file = embed.add_file_reference(appex)
  build_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
else
  appex_files.first.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end

project.save

# 自检输出：CI 日志里能直接核对产物名不再为空
ext.build_configurations.each do |c|
  s = c.build_settings
  abort "PacketTunnel #{c.name} PRODUCT_NAME 仍为空" if s['PRODUCT_NAME'].to_s.empty?
  puts "PacketTunnel [#{c.name}] PRODUCT_NAME=#{s['PRODUCT_NAME']} " \
       "BUNDLE_ID=#{s['PRODUCT_BUNDLE_IDENTIFIER']} " \
       "INFOPLIST=#{s['INFOPLIST_FILE']} WRAPPER=#{s['WRAPPER_EXTENSION']}"
end
puts "Embed App Extensions 拷贝条目: #{embed.files.count { |f| f.file_ref == appex }}（应为 1）"
puts 'PacketTunnel target 注入完成，产物 PacketTunnel.appex'
