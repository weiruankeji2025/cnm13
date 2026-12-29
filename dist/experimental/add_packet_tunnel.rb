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
#
# 构建 #3 失败修复（2026-12-29）：input file cannot be found，路径
#   ios/ios/PacketTunnel/... 多拼一层。根因：工程在 ios/Runner.xcodeproj，
#   main_group 的 SOURCE_ROOT 已是 ios/，旧版又在 main_group 下建 path='ios'
#   的组、文件引用还传全路径 'ios/PacketTunnel/xxx.swift'，相对组路径叠加
#   成 ios/ios/...。本版组直接挂 main_group（Runner/PacketTunnel/Shared，
#   path 只写目录名），文件引用只传 basename；注入前核磁盘文件存在，
#   保存后逐个打印 real_path 并断言存在，路径再错 CI 日志直接可见。
require 'xcodeproj'

# 构建 #9 失败修复：PBXSourcesBuildPhase/PBXFrameworksBuildPhase/
# PBXResourcesBuildPhase 等阶段类在 xcodeproj 里没有 name 属性
# （只有 ShellScript/CopyFiles 阶段有），对全部 build_phases 直接
# 调 p.name 会 NoMethodError。统一走守卫，无 name 的阶段返回空串。
def phase_name(phase)
  phase.respond_to?(:name) ? phase.name.to_s : ''
end

project_path = 'ios/Runner.xcodeproj'
abort "找不到 #{project_path}，先 flutter create --platforms=ios" unless File.exist?(project_path)
project = Xcodeproj::Project.open(project_path)
runner = project.targets.find { |t| t.name == 'Runner' }
abort '找不到 Runner target' unless runner

# main_group 的 SOURCE_ROOT 就是 ios/（工程在 ios/Runner.xcodeproj），
# 组 path 只写相对 ios/ 的目录名，绝不能再拼 'ios'，否则 ios/ios/...
def ensure_group(project, name)
  project.main_group[name] || project.main_group.new_group(name, name)
end

# 文件引用只传 basename，目录由所在组 path 提供
def add_file(group, basename)
  group.files.find { |f| f.path == basename } || group.new_file(basename)
end

# 构建 #4 失败修复：Xcode 找不到 ios/Runner/Runner.entitlements。
# entitlements 不再依赖骨架恢复，缺失时按引用路径自动生成
# （Runner 与 PacketTunnel 内容一致：packet-tunnel-provider + App Group），
# workflow 里也显式生成一份，双保险。
ENTITLEMENTS = <<~PLIST
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
  <plist version="1.0">
  <dict>
  \t<key>com.apple.developer.networking.networkextension</key>
  \t<array>
  \t\t<string>packet-tunnel-provider</string>
  \t</array>
  \t<key>com.apple.security.application-groups</key>
  \t<array>
  \t\t<string>group.org.weiruan.cnm13</string>
  \t</array>
  </dict>
  </plist>
PLIST
%w[ios/Runner/Runner.entitlements
   ios/PacketTunnel/PacketTunnel.entitlements].each do |p|
  next if File.exist?(p) && !File.zero?(p)

  require 'fileutils'
  FileUtils.mkdir_p(File.dirname(p))
  File.write(p, ENTITLEMENTS)
  puts "已自动生成缺失的 #{p}"
end

# 注入前先核磁盘文件真在（相对仓库根），缺文件直接报清缺哪个
%w[ios/Runner/CoreChannel.swift ios/Runner/TunnelManager.swift
   ios/Runner/Runner.entitlements
   ios/PacketTunnel/PacketTunnelProvider.swift
   ios/PacketTunnel/CoreEngine.swift
   ios/PacketTunnel/Info.plist
   ios/PacketTunnel/PacketTunnel.entitlements
   ios/Shared/TunnelConstants.swift].each do |p|
  abort "骨架文件不存在: #{p}，先恢复 ios/ 骨架再注入" unless File.exist?(p)
end

# 往 target 加源文件，已在 Sources 阶段的跳过，避免重复 build file
def add_sources(target, refs)
  existing = target.source_build_phase.files.map(&:file_ref)
  fresh = refs.reject { |r| existing.include?(r) }
  target.add_file_references(fresh) unless fresh.empty?
end

# Runner 侧：CoreChannel/TunnelManager/Shared 常量 + entitlements
runner_group = ensure_group(project, 'Runner')
shared_group = ensure_group(project, 'Shared')
tunnel_constants = add_file(shared_group, 'TunnelConstants.swift')
add_sources(runner, [add_file(runner_group, 'CoreChannel.swift'),
                     add_file(runner_group, 'TunnelManager.swift'),
                     tunnel_constants])
# entitlements 加文件引用（不进 Sources），Xcode 工程里可见可定位
add_file(runner_group, 'Runner.entitlements')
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
ext_group = ensure_group(project, 'PacketTunnel')
add_sources(ext, [add_file(ext_group, 'PacketTunnelProvider.swift'),
                  add_file(ext_group, 'CoreEngine.swift'),
                  tunnel_constants])
add_file(ext_group, 'PacketTunnel.entitlements')
add_file(ext_group, 'Info.plist')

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

# Runner 依赖扩展（去重）。方向只能 Runner -> PacketTunnel，
# 扩展绝不能反过来依赖 Runner，否则与 Embed 拷贝成环。
unless runner.dependencies.any? { |d| d.target == ext }
  runner.add_dependency(ext)
end

# 构建 #5 失败修复：Runner 与 PacketTunnel 因 CocoaPods
# [CP] Embed Pods Frameworks 循环依赖（Cycle inside Runner）。
# 三道防线：
# 1) 扩展 target 不许依赖 Runner（pod 集成/重复运行可能带入）；
# 2) 扩展不许挂 Runner 的 pods：剥掉扩展上的 [CP] 脚本阶段与
#    Pods_Runner/Pods_PacketTunnel 链接，扩展只用系统框架；
# 3) Embed App Extensions 阶段排到 Copy Bundle Resources 之后、
#    [CP] Embed Pods Frameworks 之前（Xcode 15+ 已知环的解法），
#    不能留在阶段列表末尾。本脚本在 pod install 后会再跑一遍，
#    那时 [CP] 阶段已存在，重排/剥离才真正生效。
ext.dependencies.dup.each do |d|
  next unless d.target == runner

  d.remove_from_project
  puts '已移除 PacketTunnel -> Runner 的反向依赖'
end
ext.shell_script_build_phases.dup.each do |p|
  next unless phase_name(p).start_with?('[CP]')

  p.remove_from_project
  puts "已移除 PacketTunnel 上的 CocoaPods 阶段: #{phase_name(p)}"
end
ext.frameworks_build_phase.files.dup.each do |bf|
  ref_name = bf.file_ref ? (bf.file_ref.path || bf.file_ref.name).to_s : ''
  next unless ref_name.include?('Pods_Runner') || ref_name.include?('Pods_PacketTunnel')

  ext.frameworks_build_phase.remove_build_file(bf)
  puts "已移除 PacketTunnel 链接的 pods 框架: #{ref_name}"
end

# Embed App Extensions：复用已有阶段，同一 appex 只留一条拷贝指令，
# 重复条目正是 "Multiple commands produce" 的另一常见来源
embed = runner.copy_files_build_phases.find { |p| phase_name(p) == 'Embed App Extensions' }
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

# Embed App Extensions 阶段重排：紧跟 Copy Bundle Resources 之后，
# 且必须在 [CP] Embed Pods Frameworks / Thin Binary 之前。
phases = runner.build_phases.to_a
phases.delete(embed)
resources = runner.resources_build_phase
anchor = resources ? phases.index(resources) : nil
cp_idx = phases.index { |p| phase_name(p).include?('[CP] Embed Pods Frameworks') }
insert_at = anchor ? anchor + 1 : (cp_idx || phases.length)
insert_at = [insert_at, cp_idx].min if cp_idx
runner.build_phases.clear
phases.insert(insert_at, embed)
phases.each { |p| runner.build_phases << p }
puts "Runner 构建阶段顺序: #{runner.build_phases.map { |p| phase_name(p).empty? ? p.class.name.split('::').last : phase_name(p) }.join(' -> ')}"

project.save

# 自检输出：CI 日志里能直接核对产物名不再为空
ext.build_configurations.each do |c|
  s = c.build_settings
  abort "PacketTunnel #{c.name} PRODUCT_NAME 仍为空" if s['PRODUCT_NAME'].to_s.empty?
  puts "PacketTunnel [#{c.name}] PRODUCT_NAME=#{s['PRODUCT_NAME']} " \
       "BUNDLE_ID=#{s['PRODUCT_BUNDLE_IDENTIFIER']} " \
       "INFOPLIST=#{s['INFOPLIST_FILE']} WRAPPER=#{s['WRAPPER_EXTENSION']}"
end
# 源文件引用逐个核 real_path 真存在（#3 的 ios/ios/... 在这步就会暴露）
[runner, ext].each do |t|
  t.source_build_phase.files.each do |bf|
    ref = bf.file_ref
    next unless ref
    real = ref.real_path.to_s
    puts "#{t.name} 源文件: #{ref.path} -> #{real}"
    abort "#{t.name} 源文件引用指向不存在的路径: #{real}" unless File.exist?(real)
  end
end
abort 'PacketTunnel 仍依赖 Runner，循环依赖未除' if ext.dependencies.any? { |d| d.target == runner }
cp_on_ext = ext.shell_script_build_phases.select { |p| phase_name(p).start_with?('[CP]') }
abort "PacketTunnel 仍挂 CocoaPods 阶段: #{cp_on_ext.map { |p| phase_name(p) }.join(', ')}" unless cp_on_ext.empty?
puts "Embed App Extensions 拷贝条目: #{embed.files.count { |f| f.file_ref == appex }}（应为 1）"
puts 'PacketTunnel target 注入完成，产物 PacketTunnel.appex'
