#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
model_file="$project_dir/src/model.jq"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

run_model() {
  params=$1
  output=$2
  jq --null-input --compact-output \
    --argjson params "$params" \
    --from-file "$model_file" > "$output"
}

run_model '{}' "$tmp_dir/default-a.json"
run_model '{}' "$tmp_dir/default-b.json"
cmp "$tmp_dir/default-a.json" "$tmp_dir/default-b.json"

jq -e '
  .lab == "baggage-budget"
  and .runtime == "jq"
  and .model_version == 1
  and .parameters.duration_seconds == 180
  and .parameters.requests_per_second == 500
  and (.routes | length == 3)
  and (.strategies | length == 4)
  and ([.strategies[].timeline | length] | all(. == 180))
  and (.strategies[0].id == "unbounded")
  and (.strategies[0].summary.global_success_percent == 99.4)
  and (.strategies[0].summary.deep_route_success_percent == 42.2)
  and (.strategies[0].summary.total_rejections == 520)
  and (.strategies[0].summary.first_rejection_hop == 8)
  and (.strategies[0].summary.peak_theoretical_deep_header_bytes == 11500)
  and (.strategies[1].summary.minimum_deep_context_coverage_percent == 0)
  and (.strategies[2].summary.minimum_deep_context_coverage_percent == 62)
  and (.strategies[3].summary.global_success_percent == 100)
  and (.strategies[3].summary.minimum_deep_context_coverage_percent == 100)
  and (.telemetry.join_key | contains("baggage_bytes_out"))
' "$tmp_dir/default-a.json" >/dev/null

run_model \
  '{"deep_route_percent":8,"deep_route_hops":16,"bytes_added_per_hop_after":1200}' \
  "$tmp_dir/heavy.json"

jq -e '
  .parameters.deep_route_percent == 8
  and .parameters.deep_route_hops == 16
  and .parameters.bytes_added_per_hop_after == 1200
  and .strategies[0].summary.total_rejections > 5000
  and .strategies[0].summary.global_success_percent < 95
  and .strategies[3].summary.global_success_percent == 100
  and .strategies[3].summary.minimum_deep_context_coverage_percent == 100
' "$tmp_dir/heavy.json" >/dev/null

run_model \
  '{"duration_seconds":1,"requests_per_second":999999,"deep_route_percent":99,"batch_route_percent":0,"initial_baggage_bytes":0,"other_header_bytes":999999,"proxy_header_limit_bytes":1,"safety_margin_bytes":999999,"rollout_start_second":999}' \
  "$tmp_dir/clamped.json"

jq -e '
  .parameters.duration_seconds == 60
  and .parameters.requests_per_second == 2000
  and .parameters.deep_route_percent == 15
  and .parameters.batch_route_percent == 5
  and .parameters.initial_baggage_bytes == 128
  and .parameters.proxy_header_limit_bytes == 4096
  and .parameters.other_header_bytes == 3840
  and .parameters.safety_margin_bytes == 128
  and .parameters.rollout_start_second == 50
  and ([.strategies[].timeline | length] | all(. == 60))
' "$tmp_dir/clamped.json" >/dev/null

run_model \
  '{"duration_seconds":"oops","requests_per_second":null}' \
  "$tmp_dir/types.json"

jq -e '
  .parameters.duration_seconds == 180
  and .parameters.requests_per_second == 500
' "$tmp_dir/types.json" >/dev/null

printf '%s\n' "jq model checks passed"
