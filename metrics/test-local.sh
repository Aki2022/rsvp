#!/bin/bash
# No remote bindings, secrets, or application data. Never reuse a developer database.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'if [[ -n "${server:-}" ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi' EXIT
export WRANGLER_SEND_METRICS=false
cp worker.mjs schema.sql test-worker.mjs "$work/"
cd "$work"
cat > wrangler.toml <<'TOML'
name = "rsvp-local-check"
main = "test-worker.mjs"
compatibility_date = "2025-06-01"
workers_dev = false
[[d1_databases]]
binding = "DB"
database_name = "synthetic"
database_id = "00000000-0000-0000-0000-000000000000"
TOML
wrangler d1 execute synthetic --local --file schema.sql >setup.log 2>&1 || { tail -10 setup.log; exit 1; }
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
wrangler dev --local --ip 127.0.0.1 --port "$port" --show-interactive-dev-session=false >dev.log 2>&1 &
server=$!
for i in {1..60}; do
    if curl --silent --fail "http://127.0.0.1:$port/ready" | grep -qx 'rsvp-local-check'; then
        result=$(curl -sS --max-time 30 -X POST "http://127.0.0.1:$port/check")
        echo "$result"
        [[ "$result" == "PASS" ]]
        exit
    fi
    kill -0 "$server" 2>/dev/null || break
    sleep 0.5
done
tail -12 dev.log
exit 1
