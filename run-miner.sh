#!/usr/bin/env bash
# Supervisor: runs XMRig and restarts it if it exits. Singleton via flock.
set -uo pipefail

DIR="$HOME/mining"
LOG="$DIR/logs/xmrig.log"
CONSOLE="$DIR/logs/xmrig.console.log"
SUPLOG="$DIR/logs/supervisor.log"
PIDFILE="$DIR/run.pid"
LOCK="$DIR/.miner.lock"

mkdir -p "$DIR/logs"
cd "$DIR" || exit 1

# Singleton lock: only one supervisor may run.
exec 9>"$LOCK"
if ! flock -n 9; then
    echo "[supervisor] another instance is already running; exiting" >>"$SUPLOG"
    exit 0
fi

# shellcheck disable=SC1091
source "$DIR/wallet.env"

if [[ -z "${KRYPTEX_WALLET:-}" || "${KRYPTEX_WALLET}" == *PLACEHOLDER* ]]; then
    echo "[supervisor] ERROR: KRYPTEX_WALLET is empty in $DIR/wallet.env" >>"$SUPLOG"
    echo "[supervisor] Set it to your Kryptex XMR wallet address or Kryptex account username." >>"$SUPLOG"
    exit 78
fi

LOGIN="${KRYPTEX_WALLET}/${KRYPTEX_WORKER:-rig1}"

# Render the runtime config with credentials baked in (keeps them out of argv).
python3 - "$DIR/config/config.template.json" "$DIR/config/runtime.json" "$LOGIN" "${KRYPTEX_PASS:-x}" <<'PY'
import json, sys
src, dst, login, pw = sys.argv[1:5]
d = json.load(open(src))
d["pools"][0]["user"] = login
d["pools"][0]["pass"] = pw
json.dump(d, open(dst, "w"), indent=4)
PY

if [[ ! -s "$DIR/config/runtime.json" ]]; then
    echo "[supervisor] ERROR: failed to render runtime config" >>"$SUPLOG"
    exit 1
fi
chmod 600 "$DIR/config/runtime.json"

echo $$ >"$PIDFILE"
echo "[supervisor] starting pid=$$ login=$LOGIN" >>"$SUPLOG"

child=""
STOP=0
stop_children() {
    STOP=1
    if [[ -n "$child" ]] && kill -0 "$child" 2>/dev/null; then
        kill -TERM "$child" 2>/dev/null
    fi
}
trap stop_children TERM INT
cleanup() {
    rm -f "$PIDFILE"
    echo "[supervisor] stopped" >>"$SUPLOG"
}
trap cleanup EXIT

while (( STOP == 0 )); do
    # Keep the console capture from growing without bound.
    if [[ -f "$CONSOLE" ]] && (( $(stat -c%s "$CONSOLE") > 10485760 )); then
        : >"$CONSOLE"
    fi

    echo "[supervisor] $(date -Is) launching xmrig" >>"$SUPLOG"
    "$DIR/bin/xmrig" --config "$DIR/config/runtime.json" --no-color >>"$CONSOLE" 2>&1 &
    child=$!
    wait "$child"
    rc=$?
    child=""

    (( STOP == 1 )) && break
    echo "[supervisor] $(date -Is) xmrig exited rc=$rc; restarting in 10s" >>"$SUPLOG"
    sleep 10 &
    wait $!
done
