#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
image_name="baggage-budget-lab:test"
container_name="baggage-budget-lab-test-$$"
port=${CONTAINER_PORT:-18181}
started=0

cleanup() {
  if [ "$started" -eq 1 ]; then
    docker rm --force "$container_name" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT HUP INT TERM

docker build --tag "$image_name" "$project_dir"
docker run --detach --name "$container_name" --publish "$port:8080" "$image_name" >/dev/null
started=1

attempt=0
until curl --fail --silent "http://127.0.0.1:$port/health" >/dev/null; do
  attempt=$((attempt + 1))
  if [ "$attempt" -ge 50 ]; then
    docker logs "$container_name"
    exit 1
  fi
  sleep 0.2
done

curl --fail --silent "http://127.0.0.1:$port/" | grep -q 'Baggage Budget Lab'
curl --fail --silent \
  "http://127.0.0.1:$port/api/simulate?deep_route_percent=8" \
  | jq -e '
      .runtime == "jq"
      and .parameters.deep_route_percent == 8
      and (.strategies | length == 4)
    ' >/dev/null

docker inspect --format '{{.Config.User}}' "$container_name" | grep -qx 'lab'

printf '%s\n' "Container checks passed"
