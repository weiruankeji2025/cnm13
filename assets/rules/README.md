# 内置规则集（v1.1.1 起）

来源：SagerNet 官方 rule-set 分支，2027-01-01 下载。
- geosite-cn.srs / geosite-category-ads-all.srs：
  https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/
- geoip-cn.srs：
  https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/

SHA256（2027-01-01 版）：
- geosite-cn.srs cab64a7cbfb5e7a176865506d6843a70da5090f2d1a22ec2ea1318725911e672
- geoip-cn.srs d6e50145ad38551756968453daa4477a4b8446870db93d4720fe1a2e5a390592
- geosite-category-ads-all.srs 454f4dbcf11816b496d149a31698c6abbbfb6217a7ae66ad7430794eeb705ab1

三文件共约 108KB。更新方式：发版时重新下载覆盖本目录，
更新上面 SHA256，启动时 app 校验 SRS 魔数后释放到应用目录，
配置以 local 类型 rule_set 引用，启动零网络依赖。
