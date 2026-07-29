#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp_dir=$(mktemp -d)
port=${TEST_PORT:-18180}
server_pid=

cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp_dir"
}
trap cleanup EXIT HUP INT TERM

PORT=$port \
JQ=${JQ:-jq} \
MODEL_FILE="$project_dir/src/model.jq" \
PUBLIC_DIR="$project_dir/public" \
${PYTHON:-python3} "$project_dir/bin/server.py" >"$tmp_dir/server.log" 2>&1 &
server_pid=$!

attempt=0
until curl --fail --silent "http://127.0.0.1:$port/health" >"$tmp_dir/health.json"; do
  attempt=$((attempt + 1))
  if [ "$attempt" -ge 40 ]; then
    cat "$tmp_dir/server.log"
    exit 1
  fi
  sleep 0.1
done

jq -e '.runtime == "jq" and .status == "ok"' "$tmp_dir/health.json" >/dev/null

curl --fail --silent \
  -D "$tmp_dir/index.headers" \
  "http://127.0.0.1:$port/" >"$tmp_dir/index.html"
grep -q '<title>Baggage Budget Lab' "$tmp_dir/index.html"
grep -qi '^Content-Security-Policy:' "$tmp_dir/index.headers"
grep -qi '^X-Content-Type-Options: nosniff' "$tmp_dir/index.headers"
grep -qi '^X-Frame-Options: DENY' "$tmp_dir/index.headers"

curl --fail --silent \
  "http://127.0.0.1:$port/api/simulate" >"$tmp_dir/default.json"
jq -e '
  .lab == "baggage-budget"
  and .parameters.deep_route_percent == 1
  and (.strategies | length == 4)
' "$tmp_dir/default.json" >/dev/null

curl --fail --silent \
  "http://127.0.0.1:$port/api/simulate?deep_route_percent=8&deep_route_hops=16" \
  >"$tmp_dir/custom.json"
jq -e '
  .parameters.deep_route_percent == 8
  and .parameters.deep_route_hops == 16
  and .strategies[0].summary.total_rejections > 1000
' "$tmp_dir/custom.json" >/dev/null

curl --fail --silent \
  "http://127.0.0.1:$port/api/simulate?requests_per_second=500%26duration_seconds%3D1" \
  >"$tmp_dir/invalid.json"
jq -e '
  .parameters.requests_per_second == 500
  and .parameters.duration_seconds == 180
' "$tmp_dir/invalid.json" >/dev/null

status=$(
  curl --silent --output "$tmp_dir/not-found.json" --write-out '%{http_code}' \
    "http://127.0.0.1:$port/missing"
)
[ "$status" = "404" ]

status=$(
  curl --silent --request POST --output "$tmp_dir/post.json" --write-out '%{http_code}' \
    "http://127.0.0.1:$port/api/simulate"
)
[ "$status" = "405" ]

curl --fail --silent --head "http://127.0.0.1:$port/app.js" >/dev/null

printf '%s\n' "HTTP contract checks passed"
