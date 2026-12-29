set -u
SB=$HOME/workspace/tools/sing-box/sing-box-1.14.12-linux-amd64/sing-box
python3 -m http.server 18099 --bind 127.0.0.1 --directory /tmp/cnm13-e2e >/dev/null 2>&1 & HTTP=$!
(cd /tmp/cnm13-e2e/d && exec $SB run -c direct.json >log 2>&1) & D=$!
sleep 1
(cd /tmp/cnm13-e2e/c && exec $SB run -c chain.json >log 2>&1) & C=$!
trap 'kill $HTTP $D $C 2>/dev/null' EXIT
sleep 2
echo "direct socks->local: $(curl -s --noproxy '*' -m 10 -x socks5h://127.0.0.1:12080 http://127.0.0.1:18099/direct.json -o /dev/null -w %{http_code})"
echo "chain socks->socks-node->local: $(curl -s --noproxy '*' -m 10 -x socks5h://127.0.0.1:12081 http://127.0.0.1:18099/chain.json -o /dev/null -w %{http_code})"
echo "chain http-proxy->local: $(curl -s --noproxy '*' -m 10 -x http://127.0.0.1:12081 http://127.0.0.1:18099/chain.json -o /dev/null -w %{http_code})"
echo "clash version: $(curl -s --noproxy '*' -m 5 http://127.0.0.1:19091/version)"
echo "clash traffic: $(curl -s --noproxy '*' -m 2 http://127.0.0.1:19091/traffic | head -1)"
echo "clash connections: $(curl -s --noproxy '*' -m 5 http://127.0.0.1:19091/connections | head -c 220)"
echo; grep -c ERROR /tmp/cnm13-e2e/d/log /tmp/cnm13-e2e/c/log || true
