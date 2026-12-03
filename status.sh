#!/usr/bin/env bash
# Show miner status: process, pool connection, hashrate, accepted shares.
set -uo pipefail
DIR="$HOME/mining"

echo "== process =="
if [[ -f "$DIR/run.pid" ]] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    echo "supervisor running (pid $(cat "$DIR/run.pid"))"
else
    echo "supervisor NOT running"
fi
pgrep -af "$DIR/bin/xmrig" || echo "xmrig process not found"

echo
echo "== pool / hashrate / shares =="
if command -v curl >/dev/null; then
    curl -fsS --max-time 5 http://127.0.0.1:18080/2/summary 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception as e:
    print("API unavailable:", e)
    sys.exit(1)
r = d.get("results") or {}
c = d.get("connection") or {}
h = d.get("hashrate") or {}
total = h.get("total") or [0, 0, 0]
total = (list(total) + [0, 0, 0])[:3]
good = r.get("shares_good") or 0
allsh = r.get("shares_total") or 0
print("pool     :", c.get("pool"))
print("algo     :", c.get("algo"))
print("uptime   :", d.get("uptime"), "s")
print("hashrate :", round((total[0] or 0)/1000, 1), "kH/s (10s),",
      round((total[1] or 0)/1000, 1), "kH/s (60s),",
      round((total[2] or 0)/1000, 1), "kH/s (15m)")
print("shares   :", good, "accepted /", allsh, "total /", allsh-good, "rejected")
errs = r.get("error_log") or []
print("last err :", errs[-1] if errs else "none")
'
else
    echo "curl not available"
fi

echo
echo "== last log lines =="
tail -n 12 "$DIR/logs/xmrig.log" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g'
