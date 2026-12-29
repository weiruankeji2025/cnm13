#!/bin/bash
# 本地 VMess e2e：服务端 sing-box + cnm13 客户端配置 + 本地 HTTP。
set -u
SB=${SB:-$HOME/workspace/tools/sing-box/sing-box-1.14.12-linux-amd64/sing-box}
D=/tmp/cnm13-e2e-vmess
mkdir -p $D/www && echo ok > $D/www/index.html
$SB check -c $D/server.json && echo "server check OK"
$SB check -c $D/client.json && echo "client check OK"
$SB check -c $D/bypass.json && echo "bypassCn check OK"
python3 -m http.server 18099 --bind 127.0.0.1 --directory $D/www >/dev/null 2>&1 & HTTP=$!
(cd $D && exec $SB run -c server.json >server.log 2>&1) & S=$!
sleep 1
(cd $D && exec $SB run -c client.json >client.log 2>&1) & C=$!
trap 'kill $HTTP $S $C 2>/dev/null' EXIT
sleep 2
echo "vmess chain http-proxy: $(curl -s --noproxy '*' -m 10 -x http://127.0.0.1:12082 http://127.0.0.1:18099/index.html -w ' [%{http_code}]')"
echo "vmess chain socks5h: $(curl -s --noproxy '*' -m 10 -x socks5h://127.0.0.1:12082 http://127.0.0.1:18099/index.html -w ' [%{http_code}]')"
echo "clash connections: $(curl -s --noproxy '*' -m 5 http://127.0.0.1:19092/connections | head -c 300)"
echo; grep -c ERROR $D/server.log $D/client.log || true
