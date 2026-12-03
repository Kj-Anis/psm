#!/usr/bin/env bash
# Stop the miner supervisor and its XMRig child.
set -uo pipefail
DIR="$HOME/mining"

if [[ ! -f "$DIR/run.pid" ]]; then
    pkill -f "$DIR/bin/xmrig" 2>/dev/null
    echo "not running"
    exit 0
fi

pid="$(cat "$DIR/run.pid")"
if kill -0 "$pid" 2>/dev/null; then
    # Supervisor is its own process-group leader (started via setsid).
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.5
    done
    kill -KILL -- "-$pid" 2>/dev/null || true
    echo "miner stopped"
else
    echo "stale pidfile"
fi
rm -f "$DIR/run.pid"
pkill -f "$DIR/bin/xmrig" 2>/dev/null || true
exit 0
