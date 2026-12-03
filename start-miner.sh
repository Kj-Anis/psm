#!/usr/bin/env bash
# Start the miner supervisor detached (own session/process group).
set -uo pipefail
DIR="$HOME/mining"
mkdir -p "$DIR/logs"

if [[ -f "$DIR/run.pid" ]] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    echo "miner already running (pid $(cat "$DIR/run.pid"))"
    exit 0
fi

cd "$DIR" || exit 1
setsid nohup "$DIR/run-miner.sh" >>"$DIR/logs/supervisor.log" 2>&1 &
sleep 1

if [[ -f "$DIR/run.pid" ]] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    echo "miner started (pid $(cat "$DIR/run.pid"))"
else
    echo "miner did not start; see $DIR/logs/supervisor.log"
    tail -n 5 "$DIR/logs/supervisor.log" 2>/dev/null
    exit 1
fi
