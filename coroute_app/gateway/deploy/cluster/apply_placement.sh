#!/usr/bin/env bash
# v3.57.9 cluster placement applier for the ENTRANCE (vm1; docs/CLUSTER_PLACEMENT.md). Run every 30 s by
# coroute-cluster-apply.timer (root). Fetches the generated Caddy snippets from the local gateway and, when they
# changed, writes /etc/caddy/cluster/{matchers,web,voice}.caddy, validates the whole Caddyfile and reloads Caddy.
# A snippet that does not validate is thrown away and the previous one stays (logged). An empty placement = empty
# snippets = the Caddyfile's own routing (vm2 then vm1), exactly as before the cluster existed.
# Token: /etc/coroute/cluster-applier.env (root 600): CLUSTER_TOKEN=... (same value as the gateway's).
set -euo pipefail
umask 022
DIR=/etc/caddy/cluster
ENVF=/etc/coroute/cluster-applier.env
URL="${CLUSTER_LOCAL_URL:-http://127.0.0.1:3000/api/cluster/caddy}"
[ -r "$ENVF" ] || { echo "[cluster-apply] $ENVF missing" >&2; exit 1; }
# shellcheck disable=SC1090
. "$ENVF"
mkdir -p "$DIR"
for f in matchers web voice; do [ -f "$DIR/$f.caddy" ] || echo "# empty (no placement yet)" > "$DIR/$f.caddy"; done
json="$(curl -fsS --max-time 8 -H "X-Cluster-Token: ${CLUSTER_TOKEN:?}" "$URL")" || { echo "[cluster-apply] gateway did not answer; keeping the current routing" >&2; exit 0; }
hash="$(printf '%s' "$json" | jq -r '.hash // empty')"
[ -n "$hash" ] || { echo "[cluster-apply] bad answer" >&2; exit 0; }
[ -f "$DIR/.hash" ] && [ "$(cat "$DIR/.hash")" = "$hash" ] && exit 0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
bak="$tmp/bak"; mkdir -p "$bak"
cp -a "$DIR"/*.caddy "$bak"/
for f in matchers web voice; do printf '%s' "$json" | jq -r ".$f" > "$DIR/$f.caddy"; done
set +e
( set -a; [ -r /run/coroute/caddy.env ] && . /run/coroute/caddy.env; set +a; caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile ) > "$tmp/validate.log" 2>&1
ok=$?
set -e
if [ "$ok" -ne 0 ]; then
  cp -a "$bak"/*.caddy "$DIR"/
  echo "[cluster-apply] placement $(printf '%s' "$json" | jq -r .version) did NOT validate; kept the previous routing:" >&2
  tail -5 "$tmp/validate.log" >&2
  exit 1
fi
systemctl reload caddy
echo "$hash" > "$DIR/.hash"
echo "[cluster-apply] applied placement version $(printf '%s' "$json" | jq -r .version) ($hash)"
