#!/usr/bin/env bash
# Set the Kryptex login, then start the miner and show status.
# Usage: ./set-credential.sh 'wallet-or-username'
set -euo pipefail
DIR="$HOME/mining"

cred="${1:-}"
if [[ -z "$cred" ]]; then
    read -r -p "Kryptex XMR wallet address or account username: " cred
fi

# Pool login is "<credential>/<worker>", so the credential itself must not
# contain a slash or whitespace.
if [[ -z "$cred" ]]; then
    echo "error: empty credential" >&2
    exit 1
fi
if [[ "$cred" == */* || "$cred" =~ [[:space:]] ]]; then
    echo "error: credential must not contain '/' or whitespace" >&2
    exit 1
fi

python3 - "$DIR/wallet.env" "$cred" <<'PY'
import re, sys
path, cred = sys.argv[1], sys.argv[2]
text = open(path).read()
line = 'KRYPTEX_WALLET="%s"' % cred.replace('\\', '\\\\').replace('"', '\\"')
if re.search(r'^KRYPTEX_WALLET=.*$', text, re.M):
    text = re.sub(r'^KRYPTEX_WALLET=.*$', line, text, count=1, flags=re.M)
else:
    text += line + "\n"
open(path, 'w').write(text)
PY
chmod 600 "$DIR/wallet.env"
echo "credential saved to $DIR/wallet.env"

"$DIR/start-miner.sh"
sleep 20
"$DIR/status.sh"
