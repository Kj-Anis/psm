#!/usr/bin/env bash
# ============================================================================
#  Kryptex XMR (Monero / RandomX) CPU miner - one-shot installer
#
#  Target : Debian/Ubuntu x86_64 VPS, normal user (root also works)
#  Does   : installs XMRig static build, verifies SHA-256, writes config,
#           sets up auto-restart (systemd --user + cron @reboot fallback),
#           starts mining and verifies hashrate / accepted shares.
#
#  Usage:
#     bash deploy-kryptex.sh
#     WORKER=rig2 bash deploy-kryptex.sh
#
#  Env overrides:
#     WALLET=...      Kryptex wallet or account username (default below)
#     WORKER=...      worker name (default: sanitized hostname)
#     POOL=host:port  (default xmr.kryptex.network:7029)
#     XMRIG_VER=...   (default 6.27.0)
#     BASE=...        install dir (default $HOME/kryptex-miner)
#     API_PORT=...    local read-only API (default 18080)
#     WAIT_SHARES=... seconds to wait for first accepted share (default 120)
#     DRY_RUN=1       install/config only, do not start or enable
# ============================================================================
set -euo pipefail

WALLET="${WALLET:-krxX28ZGR4}"
WORKER="${WORKER:-$(hostname -s 2>/dev/null || echo rig1)}"
WORKER="$(printf '%s' "$WORKER" | tr -cd 'A-Za-z0-9_-' | cut -c1-32)"
[ -n "$WORKER" ] || WORKER="rig1"
POOL="${POOL:-xmr.kryptex.network:7029}"
XMRIG_VER="${XMRIG_VER:-6.27.0}"
BASE="${BASE:-$HOME/kryptex-miner}"
API_PORT="${API_PORT:-18080}"
WAIT_SHARES="${WAIT_SHARES:-120}"
DRY_RUN="${DRY_RUN:-0}"

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# --- sanity checks -----------------------------------------------------------
[ "$(uname -s)" = "Linux" ] || die "Linux only"
[ "$(uname -m)" = "x86_64" ] || die "this build is x86_64 only (found $(uname -m)); XMRig has no official static arm64 Linux build"
case "$WALLET" in
    ""|*[!A-Za-z0-9._@-]*) die "WALLET contains unsupported characters: '$WALLET'" ;;
esac
case "$POOL" in
    *[!A-Za-z0-9.:_-]*) die "POOL contains unsupported characters: '$POOL'" ;;
esac

MEM_MB="$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo)"
CORES="$(nproc 2>/dev/null || echo 1)"
[ "$MEM_MB" -ge 900 ] || die "need at least ~1 GB RAM (found ${MEM_MB} MB)"

RX_MODE="auto"
if [ "$MEM_MB" -lt 2600 ]; then
    RX_MODE="light"
    warn "only ${MEM_MB} MB RAM: using RandomX light mode (works, but slower)"
fi

# --- downloader --------------------------------------------------------------
DL=""
if command -v curl >/dev/null 2>&1; then DL="curl"
elif command -v wget >/dev/null 2>&1; then DL="wget"
else die "need curl or wget"
fi
fetch() {
    case "$DL" in
        curl) curl -fsSL --retry 3 --connect-timeout 15 -o "$2" "$1" ;;
        wget) wget -q -T 30 -O "$2" "$1" ;;
    esac
}
api_get() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsS --max-time 5 "http://127.0.0.1:${API_PORT}/2/summary"
    else
        wget -q -T 5 -O - "http://127.0.0.1:${API_PORT}/2/summary"
    fi
}

log "Kryptex miner install -> $BASE"
log "login: ${WALLET}/${WORKER}  pool: ${POOL}  cores: ${CORES}  ram: ${MEM_MB} MB  randomx: ${RX_MODE}"

mkdir -p "$BASE/bin" "$BASE/config" "$BASE/logs"

# --- fetch XMRig + verify checksum ------------------------------------------
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
REL="https://github.com/xmrig/xmrig/releases/download/v${XMRIG_VER}"
TARBALL="xmrig-${XMRIG_VER}-linux-static-x64.tar.gz"

log "downloading XMRig ${XMRIG_VER} ..."
fetch "$REL/$TARBALL" "$TMP/$TARBALL"
fetch "$REL/SHA256SUMS" "$TMP/SHA256SUMS"

EXPECTED="$(awk -v f="$TARBALL" '{n=$2; sub(/^\*/,"",n); if (n==f) {print $1; exit}}' "$TMP/SHA256SUMS")"
[ -n "$EXPECTED" ] || die "could not find checksum for $TARBALL"
ACTUAL="$(sha256sum "$TMP/$TARBALL" | awk '{print $1}')"
[ "$EXPECTED" = "$ACTUAL" ] || die "SHA-256 mismatch (expected $EXPECTED, got $ACTUAL)"
log "checksum OK"

tar -xzf "$TMP/$TARBALL" -C "$TMP"
install -m 755 "$TMP/xmrig-${XMRIG_VER}/xmrig" "$BASE/bin/xmrig"
[ "$("$BASE/bin/xmrig" --version 2>/dev/null | head -1)" ] || die "xmrig binary failed to run"
log "xmrig installed: $("$BASE/bin/xmrig" --version 2>/dev/null | head -1)"

# --- credentials -------------------------------------------------------------
umask 077
cat > "$BASE/wallet.env" <<EOF
KRYPTEX_WALLET="$WALLET"
KRYPTEX_WORKER="$WORKER"
KRYPTEX_PASS="x"
EOF
chmod 600 "$BASE/wallet.env"

# --- config template ---------------------------------------------------------
cat > "$BASE/config.template.json" <<'JSON'
{
    "api": { "id": null, "worker-id": null },
    "http": {
        "enabled": true,
        "host": "127.0.0.1",
        "port": __API_PORT__,
        "access-token": null,
        "restricted": true
    },
    "autosave": false,
    "background": false,
    "colors": false,
    "title": true,
    "randomx": {
        "init": -1,
        "init-avx2": -1,
        "mode": "__RX_MODE__",
        "1gb-pages": false,
        "rdmsr": true,
        "wrmsr": true,
        "cache_qos": false,
        "numa": true,
        "scratchpad_prefetch_mode": 1
    },
    "cpu": {
        "enabled": true,
        "huge-pages": true,
        "huge-pages-jit": false,
        "hw-aes": null,
        "priority": null,
        "memory-pool": false,
        "yield": true,
        "max-threads-hint": 100,
        "asm": true,
        "argon2-impl": null,
        "cn/0": false,
        "cn-lite/0": false
    },
    "donate-level": 1,
    "donate-over-proxy": 1,
    "log-file": "logs/xmrig.log",
    "pools": [
        {
            "algo": null,
            "coin": "XMR",
            "url": "__POOL__",
            "user": "__LOGIN__",
            "pass": "__PASS__",
            "rig-id": null,
            "nicehash": false,
            "keepalive": true,
            "enabled": true,
            "tls": false,
            "tls-fingerprint": null,
            "daemon": false,
            "socks5": null,
            "self-select": null,
            "submit-to-origin": false
        }
    ],
    "print-time": 60,
    "health-print-time": 60,
    "dmi": true,
    "retries": 5,
    "retry-pause": 5,
    "syslog": false,
    "tls": {
        "enabled": false,
        "protocols": null,
        "cert": null,
        "cert_key": null,
        "ciphers": null,
        "ciphersuites": null,
        "dhparam": null
    },
    "dns": { "ipv6": false, "ttl": 30 },
    "user-agent": null,
    "verbose": 0,
    "watch": true,
    "pause-on-battery": false,
    "pause-on-active": false
}
JSON

sed -e "s|__POOL__|${POOL}|g" \
    -e "s|__RX_MODE__|${RX_MODE}|g" \
    -e "s|__API_PORT__|${API_PORT}|g" \
    "$BASE/config.template.json" > "$BASE/config.template.json.tmp"
mv "$BASE/config.template.json.tmp" "$BASE/config.template.json"
chmod 644 "$BASE/config.template.json"

# --- supervisor --------------------------------------------------------------
cat > "$BASE/run-miner.sh" <<'EOS'
#!/usr/bin/env bash
# XMRig supervisor: renders credentials into config, restarts on exit.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="$DIR/logs/xmrig.log"
CONSOLE="$DIR/logs/xmrig.console.log"
SUPLOG="$DIR/logs/supervisor.log"
PIDFILE="$DIR/run.pid"

mkdir -p "$DIR/logs" "$DIR/config"
cd "$DIR" || exit 1

exec 9>"$DIR/.miner.lock"
if ! flock -n 9; then
    echo "[supervisor] another instance is already running" >>"$SUPLOG"
    exit 0
fi

# shellcheck disable=SC1091
source "$DIR/wallet.env"

if [ -z "${KRYPTEX_WALLET:-}" ]; then
    echo "[supervisor] ERROR: KRYPTEX_WALLET is empty" >>"$SUPLOG"
    exit 78
fi
LOGIN="${KRYPTEX_WALLET}/${KRYPTEX_WORKER:-rig1}"

sed -e "s|__LOGIN__|${LOGIN}|g" \
    -e "s|__PASS__|${KRYPTEX_PASS:-x}|g" \
    "$DIR/config.template.json" > "$DIR/config/runtime.json" || exit 1
chmod 600 "$DIR/config/runtime.json"

echo $$ >"$PIDFILE"
echo "[supervisor] starting pid=$$ login=$LOGIN" >>"$SUPLOG"

child=""
STOP=0
stop_children() {
    STOP=1
    if [ -n "$child" ] && kill -0 "$child" 2>/dev/null; then
        kill -TERM "$child" 2>/dev/null
    fi
}
trap stop_children TERM INT
cleanup() { rm -f "$PIDFILE"; echo "[supervisor] stopped" >>"$SUPLOG"; }
trap cleanup EXIT

while [ "$STOP" -eq 0 ]; do
    if [ -f "$CONSOLE" ] && [ "$(stat -c%s "$CONSOLE")" -gt 10485760 ]; then
        : >"$CONSOLE"
    fi
    echo "[supervisor] $(date -Is) launching xmrig" >>"$SUPLOG"
    if command -v stdbuf >/dev/null 2>&1; then
        stdbuf -oL -eL "$DIR/bin/xmrig" --config "$DIR/config/runtime.json" --no-color >>"$CONSOLE" 2>&1 &
    else
        "$DIR/bin/xmrig" --config "$DIR/config/runtime.json" --no-color >>"$CONSOLE" 2>&1 &
    fi
    child=$!
    wait "$child"
    rc=$?
    child=""
    [ "$STOP" -eq 1 ] && break
    echo "[supervisor] $(date -Is) xmrig exited rc=$rc; restarting in 10s" >>"$SUPLOG"
    sleep 10 &
    wait $!
done
EOS

cat > "$BASE/start-miner.sh" <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$DIR/logs"
if [ -f "$DIR/run.pid" ] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    echo "miner already running (pid $(cat "$DIR/run.pid"))"
    exit 0
fi
cd "$DIR" || exit 1
setsid nohup "$DIR/run-miner.sh" >>"$DIR/logs/supervisor.log" 2>&1 &
sleep 1
if [ -f "$DIR/run.pid" ] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    echo "miner started (pid $(cat "$DIR/run.pid"))"
else
    echo "miner did not start; see $DIR/logs/supervisor.log"
    tail -n 5 "$DIR/logs/supervisor.log" 2>/dev/null
    exit 1
fi
EOS

cat > "$BASE/stop-miner.sh" <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$DIR/run.pid" ] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    pid="$(cat "$DIR/run.pid")"
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.5
    done
    kill -KILL -- "-$pid" 2>/dev/null || true
    echo "miner stopped"
else
    echo "not running"
fi
rm -f "$DIR/run.pid"
pkill -f "$DIR/bin/xmrig" 2>/dev/null || true
EOS

cat > "$BASE/status.sh" <<'EOS'
#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API="http://127.0.0.1:__API_PORT__/2/summary"
echo "== process =="
if [ -f "$DIR/run.pid" ] && kill -0 "$(cat "$DIR/run.pid")" 2>/dev/null; then
    echo "supervisor running (pid $(cat "$DIR/run.pid"))"
else
    echo "supervisor NOT running"
fi
pgrep -af "$DIR/bin/xmrig" || echo "xmrig process not found"
echo
echo "== pool / hashrate / shares =="
BODY=""
if command -v curl >/dev/null 2>&1; then
    BODY="$(curl -fsS --max-time 5 "$API" 2>/dev/null || true)"
else
    BODY="$(wget -q -T 5 -O - "$API" 2>/dev/null || true)"
fi
if [ -z "$BODY" ]; then
    echo "API unavailable"
else
    if command -v python3 >/dev/null 2>&1; then
        printf '%s' "$BODY" | python3 -c '
import json,sys
d=json.load(sys.stdin); r=d.get("results") or {}; c=d.get("connection") or {}
h=(d.get("hashrate") or {}).get("total") or [0,0,0]; h=(list(h)+[0,0,0])[:3]
g=r.get("shares_good") or 0; t=r.get("shares_total") or 0
print("pool     :", c.get("pool"))
print("algo     :", c.get("algo"))
print("uptime   :", d.get("uptime"), "s")
print("hashrate :", round((h[0] or 0)/1000,1), "kH/s (10s),", round((h[1] or 0)/1000,1), "kH/s (60s)")
print("shares   :", g, "accepted /", t, "total /", t-g, "rejected")
e=r.get("error_log") or []
print("last err :", e[-1] if e else "none")
'
    else
        printf '%s\n' "$BODY"
    fi
fi
echo
echo "== last log lines =="
tail -n 10 "$DIR/logs/xmrig.log" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g'
EOS

sed -i "s|__API_PORT__|${API_PORT}|g" "$BASE/status.sh"
chmod 755 "$BASE/run-miner.sh" "$BASE/start-miner.sh" "$BASE/stop-miner.sh" "$BASE/status.sh"

# --- autostart: systemd user unit (preferred) + cron fallback ----------------
UNIT_DIR="$HOME/.config/systemd/user"
UNIT="$UNIT_DIR/kryptex-miner.service"
mkdir -p "$UNIT_DIR"
cat > "$UNIT" <<EOF
[Unit]
Description=Kryptex XMRig CPU miner (Monero/RandomX)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$BASE
ExecStart=$BASE/run-miner.sh
Restart=on-failure
RestartSec=10
RestartPreventExitStatus=78
Nice=5

[Install]
WantedBy=default.target
EOF

SYSTEMD_OK=0
if command -v systemctl >/dev/null 2>&1; then
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    if systemctl --user show-environment >/dev/null 2>&1; then
        SYSTEMD_OK=1
    fi
fi

if [ "$DRY_RUN" != "1" ]; then
    # cron @reboot is a low-cost fallback for hosts without a live user manager
    if command -v crontab >/dev/null 2>&1; then
        ( crontab -l 2>/dev/null | grep -vF "$BASE/start-miner.sh"; \
          echo "@reboot $BASE/start-miner.sh" ) | crontab - 2>/dev/null \
          || warn "could not install @reboot cron entry"
    fi

    if [ "$SYSTEMD_OK" = "1" ]; then
        log "installing systemd user service"
        systemctl --user daemon-reload || true
        systemctl --user enable kryptex-miner.service || warn "could not enable service"
        systemctl --user restart kryptex-miner.service || warn "could not start service"
        loginctl enable-linger "$USER" >/dev/null 2>&1 || warn "enable-linger failed; cron fallback covers reboot"
    else
        log "systemd --user unavailable, using cron + detached process"
        "$BASE/start-miner.sh"
    fi
else
    log "DRY_RUN=1: skipping service start, enable, and crontab changes"
fi

# --- verification ------------------------------------------------------------
if [ "$DRY_RUN" != "1" ]; then
    log "waiting for miner to come up ..."
    for _ in $(seq 1 30); do
        sleep 5
        if api_get >/dev/null 2>&1; then break; fi
    done

    "$BASE/status.sh" || true

    if [ "$WAIT_SHARES" -gt 0 ]; then
        log "waiting up to ${WAIT_SHARES}s for an accepted share (pool vardiff may take a while) ..."
        deadline=$((SECONDS + WAIT_SHARES))
        while [ "$SECONDS" -lt "$deadline" ]; do
            if api_get 2>/dev/null | grep -Eq '"shares_good": *[1-9]'; then
                log "accepted share observed"
                break
            fi
            sleep 10 &
            wait $!
        done
    fi

    log "done. commands:"
    printf '    %s/status.sh\n    %s/stop-miner.sh\n    %s/start-miner.sh\n' "$BASE" "$BASE" "$BASE"
    printf '    API: http://127.0.0.1:%s/2/summary\n' "$API_PORT"
else
    log "DRY_RUN complete. files written to $BASE"
fi
