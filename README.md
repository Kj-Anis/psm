# Kryptex CPU Miner — Setup & Tutorial

A complete guide to this mining setup: what it does, how to use it on this
machine, how to deploy it on a new VPS, and how to fix common problems.

---

## 1. What this does

Mines Monero (XMR) with the CPU using **XMRig** and sends the work to the
**Kryptex** pool (PPS+). Earnings are credited to the Kryptex account
`krxX28ZGR4`, worker name `rig1` on this machine.

- Algorithm: RandomX (`rx/0`), CPU only
- Pool: `xmr.kryptex.network:7029`
- Login format: `<wallet-or-username>/<worker>`
- Expected hashrate here: ~2.5 kH/s on 6 vCPU
- Local read-only API: `http://127.0.0.1:18080/2/summary`

No root/sudo is required. Everything runs as your normal user.

---

## 2. Requirements

| Item | Minimum |
|---|---|
| OS | Debian 11/12 or Ubuntu 20.04+ |
| CPU arch | x86_64 (no official static arm64 build) |
| RAM | 1 GB (light mode), 2.6 GB+ for full-speed mode |
| Disk | ~150 MB |
| Network | outbound TCP 7029 allowed |
| Tools | `curl` or `wget`, `tar` (already on Debian) |

The installer checks these and stops with a clear message if something is
missing.

---

## 3. This machine is already installed

Nothing to install. Use these commands:

```bash
~/mining/status.sh      # is it running? hashrate? shares?
~/mining/stop-miner.sh  # stop
~/mining/start-miner.sh # start again
```

Expected `status.sh` output:

```
== process ==
supervisor running (pid 202361)
202612 /home/suzbgfko/mining/bin/xmrig --config .../runtime.json --no-color

== pool / hashrate / shares ==
pool     : xmr.kryptex.network:7029
algo     : rx/0
uptime   : 775 s
hashrate : 2.5 kH/s (10s), 2.5 kH/s (60s)
shares   : 8 accepted / 8 total / 0 rejected
last err : none
```

What matters: `pool` is set, `hashrate` is above 0, and `rejected` stays at 0.

---

## 4. Install on a new VPS — step by step

### Step 1 — copy the installer

From this machine:

```bash
scp ~/Desktop/kryptex-mining-scripts.zip user@NEW_VPS_IP:~/
```

Or copy just the one file:

```bash
scp ~/mining/deploy-kryptex.sh user@NEW_VPS_IP:~/
```

### Step 2 — log in and unpack

```bash
ssh user@NEW_VPS_IP
unzip kryptex-mining-scripts.zip
```

(If you copied only the script, skip the unzip.)

### Step 3 — run the installer

```bash
bash deploy-kryptex.sh
```

The username is already baked in, so no arguments are needed. To give this
machine its own worker name:

```bash
WORKER=rig2 bash deploy-kryptex.sh
```

### Step 4 — read the output

A successful run looks like this:

```
==> Kryptex miner install -> /home/user/kryptex-miner
==> login: krxX28ZGR4/rig2  pool: xmr.kryptex.network:7029  cores: 4  ram: 4096 MB  randomx: auto
==> downloading XMRig 6.27.0 ...
==> checksum OK
==> xmrig installed: XMRig 6.27.0
==> installing systemd user service
...
==> accepted share observed
```

The installer finishes by printing a status block. If `hashrate` is above 0
and the pool is connected, you are mining.

### Step 5 — verify yourself

```bash
~/kryptex-miner/status.sh
```

### Test without starting (optional)

```bash
DRY_RUN=1 bash deploy-kryptex.sh
```

This downloads and verifies everything and writes all files, but does not
start the miner, enable the service, or touch cron.

---

## 5. Everyday commands

Replace `~/kryptex-miner` with `~/mining` on this machine.

```bash
# status: process, pool, hashrate, accepted/rejected shares
~/kryptex-miner/status.sh

# stop / start
~/kryptex-miner/stop-miner.sh
~/kryptex-miner/start-miner.sh

# follow the live log
tail -f ~/kryptex-miner/logs/xmrig.log

# restart the systemd service
systemctl --user restart kryptex-miner.service

# service health
systemctl --user status kryptex-miner.service

# change the credential later
~/kryptex-miner/set-credential.sh 'krxX28ZGR4'
```

Config lives in `wallet.env` (mode 600). The miner renders
`config/runtime.json` from `config/config.template.json` at every start, so
the credential never appears in `ps`.

---

## 6. Dashboard and what the numbers mean

On the Kryptex dashboard the worker will show:

- **30m hashrate** — a 30-minute average. Right after a start or restart it
  is diluted by the downtime. Example: 7 minutes of mining out of 30 gives
  `2500 × 7/30 ≈ 583 H/s`. It climbs to the real value as time passes.
- **24h hashrate** — stays 0.00 until the worker has a full day of history.
- **Shares `4 / 0 / 0`** — valid / stale / invalid. All-valid is correct.
- **$/day, $/month** — computed from the averaged hashrate, so it rises as
  the 30m average settles.

Nothing is wrong if the dashboard lags the local `status.sh`. The local
number is real-time; the dashboard is an average.

---

## 7. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `supervisor NOT running` | service stopped or wallet empty | `~/kryptex-miner/start-miner.sh`, then check `logs/supervisor.log` |
| `KRYPTEX_WALLET is empty` | credential not set | `~/kryptex-miner/set-credential.sh 'krxX28ZGR4'` |
| API unavailable | miner still starting (RandomX init 4–10 s) | wait 15 s, retry |
| hashrate 0, pool connected | dataset still initializing | wait 10 s |
| `rejected` rising | wrong algo/coin or unstable network | confirm `coin: XMR`, port 7029 |
| `FAILED TO APPLY MSR MOD` | no root | harmless; mining continues |
| `light mode` warning | less than 2.6 GB RAM | expected; slower but works |
| no accepted shares for 10+ min | pool difficulty high / low hashrate | normal on 1–2 vCPU; check `last err` is `none` |
| installer says arm64 | no static build | use an x86_64 VPS |

Useful diagnostics:

```bash
# is the pool reachable?
timeout 5 bash -c 'cat < /dev/null > /dev/tcp/xmr.kryptex.network/7029' \
  && echo "pool reachable" || echo "port blocked"

# raw API
curl -s http://127.0.0.1:18080/2/summary | head -c 500

# last supervisor decisions
tail -20 ~/kryptex-miner/logs/supervisor.log
```

---

## 8. File reference (new VPS layout)

| Path | Purpose |
|---|---|
| `~/kryptex-miner/bin/xmrig` | miner binary |
| `~/kryptex-miner/wallet.env` | credential, mode 600 |
| `~/kryptex-miner/config/config.template.json` | pool/CPU settings |
| `~/kryptex-miner/config/runtime.json` | generated at start, mode 600 |
| `~/kryptex-miner/run-miner.sh` | supervisor + auto-restart |
| `~/kryptex-miner/start-miner.sh` | start detached |
| `~/kryptex-miner/stop-miner.sh` | stop |
| `~/kryptex-miner/status.sh` | status report |
| `~/kryptex-miner/logs/xmrig.log` | miner log |
| `~/kryptex-miner/logs/supervisor.log` | restart history |
| `~/.config/systemd/user/kryptex-miner.service` | autostart unit |

---

## 9. Autostart and reboot behavior

The installer sets up two independent paths:

1. **systemd user service** `kryptex-miner.service` — enabled, restarts on
   failure, and `enable-linger` keeps it alive after logout when permitted.
2. **cron `@reboot`** — starts the miner at boot on hosts without a live
   user manager.

A `flock` singleton prevents two copies from running. If the miner crashes,
the supervisor restarts XMRig after 10 seconds.

---

## 10. Uninstall

```bash
# stop and disable autostart
systemctl --user disable --now kryptex-miner.service 2>/dev/null
crontab -l 2>/dev/null | grep -v 'kryptex-miner/start-miner.sh' | crontab -

# remove files
rm -rf ~/kryptex-miner
rm -f ~/.config/systemd/user/kryptex-miner.service
systemctl --user daemon-reload
```

On this machine the paths are `~/mining` and `/home/suzbgfko/mining/start-miner.sh`.

---

## 11. Limits and honest notes

- **No root = no MSR tuning.** The log shows
  `FAILED TO APPLY MSR MOD, HASHRATE WILL BE LOW`. With root you could gain
  roughly 20–40%, but mining works fine without it.
- **Earnings are small.** 2.5 kH/s is a tiny share of the Monero network —
  on the order of cents per day. That is the hardware limit, not a fault.
- **x86_64 only** for the prebuilt binary.
- **One miner per VPS.** Two would compete for the same cores.
- The Kryptex username is a pool login, not a private key. Treat `wallet.env`
  as private anyway.
