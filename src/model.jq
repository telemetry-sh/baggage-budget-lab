def clamp($value; $minimum; $maximum):
  if $value < $minimum then $minimum
  elif $value > $maximum then $maximum
  else $value
  end;

def integer_param($source; $name; $default; $minimum; $maximum):
  clamp(
    (if ($source[$name] | type) == "number" then $source[$name] else $default end);
    $minimum;
    $maximum
  ) | floor;

def round1:
  (. * 10 | round) / 10;

def rollout_progress($parameters; $second):
  if $second < $parameters.rollout_start_second then 0
  elif $second >= ($parameters.rollout_start_second + $parameters.rollout_seconds) then 1
  else
    ($second - $parameters.rollout_start_second + 1) / $parameters.rollout_seconds
  end;

def first_rejection_hop($parameters; $bytes_per_hop; $route_hops):
  if (
    $parameters.other_header_bytes
    + $parameters.initial_baggage_bytes
    + ($bytes_per_hop * $route_hops)
  ) <= $parameters.proxy_header_limit_bytes then
    null
  else
    (
      (
        (
          $parameters.proxy_header_limit_bytes
          - $parameters.other_header_bytes
          - $parameters.initial_baggage_bytes
        ) / $bytes_per_hop
      ) | floor
    ) + 1
  end;

def route_states($parameters; $second):
  rollout_progress($parameters; $second) as $progress
  | (
      $parameters.bytes_added_per_hop_before
      + (
        (
          $parameters.bytes_added_per_hop_after
          - $parameters.bytes_added_per_hop_before
        ) * $progress
      )
    | round
    ) as $bytes_per_hop
  | [
      {
        id: "shallow",
        name: "catalog",
        percent: (
          100
          - $parameters.batch_route_percent
          - $parameters.deep_route_percent
        ),
        hops: $parameters.shallow_route_hops
      },
      {
        id: "batch",
        name: "bulk export",
        percent: $parameters.batch_route_percent,
        hops: $parameters.batch_route_hops
      },
      {
        id: "deep",
        name: "fraud review",
        percent: $parameters.deep_route_percent,
        hops: $parameters.deep_route_hops
      }
    ]
  | map(
      . as $route
      | (
          $parameters.initial_baggage_bytes
          + ($bytes_per_hop * $route.hops)
        ) as $raw_baggage_bytes
      | (
          $parameters.initial_baggage_members
          + ($parameters.members_added_per_hop * $route.hops)
        ) as $raw_members
      | first_rejection_hop(
          $parameters;
          $bytes_per_hop;
          $route.hops
        ) as $rejection_hop
      | . + {
          bytes_per_hop: $bytes_per_hop,
          raw_baggage_bytes: $raw_baggage_bytes,
          raw_members: $raw_members,
          raw_total_header_bytes: (
            $parameters.other_header_bytes + $raw_baggage_bytes
          ),
          first_rejection_hop: $rejection_hop,
          attempted_total_header_bytes: (
            $parameters.other_header_bytes
            + $parameters.initial_baggage_bytes
            + (
              $bytes_per_hop
              * (if $rejection_hop == null then $route.hops else $rejection_hop end)
            )
          )
        }
    );

def point($parameters; $second; $mode):
  route_states($parameters; $second) as $routes
  | (
      $parameters.proxy_header_limit_bytes
      - $parameters.other_header_bytes
      - $parameters.safety_margin_bytes
    ) as $baggage_budget
  | ($routes | map(select(.id == "deep"))[0]) as $deep
  | (
      if $mode == "unbounded" then
        (
          $routes
          | map(
              if .first_rejection_hop == null then 0
              else (.percent * $parameters.requests_per_second / 100)
              end
            )
          | add
        )
      else 0
      end
    ) as $rejections
  | (
      $routes
      | map(
          . as $route
          | (
              if $mode == "unbounded" then
                $route.attempted_total_header_bytes
              else
                (
                  $parameters.other_header_bytes
                  + ([$route.raw_baggage_bytes, $baggage_budget] | min)
                )
              end
            ) * $route.percent / 100
        )
      | add
      | round
    ) as $weighted_header_bytes
  | (
      $routes
      | map(
          . as $route
          | if $mode == "unbounded" then 0
            elif $route.raw_baggage_bytes <= $baggage_budget then 0
            else
              (
                $route.raw_members
                * (1 - ($baggage_budget / $route.raw_baggage_bytes))
                | ceil
              )
              * $route.percent
              * $parameters.requests_per_second
              / 100
            end
        )
      | add
      | round
    ) as $dropped_members
  | (
      if $mode == "unbounded" or $mode == "priority-budget" then 100
      elif $deep.raw_baggage_bytes <= $baggage_budget then 100
      elif $mode == "drop-newest" then 0
      else
        (100 * $baggage_budget / $deep.raw_baggage_bytes | round)
      end
    ) as $deep_context_coverage
  | {
      second: $second,
      rollout_progress_percent: (100 * rollout_progress($parameters; $second) | round),
      bytes_added_per_hop: $deep.bytes_per_hop,
      weighted_header_bytes: $weighted_header_bytes,
      ingress_header_bytes: (
        $parameters.other_header_bytes + $parameters.initial_baggage_bytes
      ),
      peak_hop_header_bytes: (
        $routes
        | map(
            if $mode == "unbounded" then .attempted_total_header_bytes
            else (
              $parameters.other_header_bytes
              + ([.raw_baggage_bytes, $baggage_budget] | min)
            )
            end
          )
        | max
      ),
      theoretical_deep_header_bytes: $deep.raw_total_header_bytes,
      effective_deep_baggage_bytes: (
        if $mode == "unbounded" then $deep.raw_baggage_bytes
        else ([$deep.raw_baggage_bytes, $baggage_budget] | min)
        end
      ),
      global_success_percent: (
        100 * (1 - ($rejections / $parameters.requests_per_second)) | round1
      ),
      deep_route_success_percent: (
        if $mode == "unbounded" and $deep.first_rejection_hop != null then 0
        else 100
        end
      ),
      deep_context_coverage_percent: $deep_context_coverage,
      rejections_per_second: $rejections,
      dropped_members_per_second: $dropped_members,
      first_rejection_hop: (
        if $mode == "unbounded" then $deep.first_rejection_hop else null end
      ),
      baggage_member_count_deep: $deep.raw_members,
      header_limit_bytes: $parameters.proxy_header_limit_bytes
    };

def strategy(
  $parameters;
  $id;
  $name;
  $label;
  $verdict;
  $color;
  $description
):
  [
    range(0; $parameters.duration_seconds) as $second
    | point($parameters; $second; $id)
  ] as $timeline
  | {
      id: $id,
      name: $name,
      label: $label,
      verdict: $verdict,
      color: $color,
      description: $description,
      summary: {
        total_requests: (
          $parameters.duration_seconds * $parameters.requests_per_second
        ),
        global_success_percent: (
          ($timeline | map(.global_success_percent) | add / length) | round1
        ),
        deep_route_success_percent: (
          ($timeline | map(.deep_route_success_percent) | add / length) | round1
        ),
        minimum_deep_context_coverage_percent: (
          $timeline | map(.deep_context_coverage_percent) | min
        ),
        total_rejections: (
          $timeline | map(.rejections_per_second) | add | round
        ),
        deep_failure_seconds: (
          $timeline
          | map(select(.deep_route_success_percent == 0))
          | length
        ),
        peak_hop_header_bytes: (
          $timeline | map(.peak_hop_header_bytes) | max
        ),
        peak_theoretical_deep_header_bytes: (
          $timeline | map(.theoretical_deep_header_bytes) | max
        ),
        average_wire_header_bytes: (
          $timeline | map(.weighted_header_bytes) | add / length | round
        ),
        total_dropped_members: (
          $timeline | map(.dropped_members_per_second) | add | round
        ),
        final_baggage_members_deep: $timeline[-1].baggage_member_count_deep,
        first_rejection_hop: (
          $timeline
          | map(.first_rejection_hop)
          | map(select(. != null))
          | if length == 0 then null else min end
        )
      },
      timeline: $timeline
    };

($params // {}) as $source
| {
    duration_seconds:
      integer_param($source; "duration_seconds"; 180; 60; 300),
    requests_per_second:
      integer_param($source; "requests_per_second"; 500; 50; 2000),
    deep_route_percent:
      integer_param($source; "deep_route_percent"; 1; 1; 15),
    batch_route_percent:
      integer_param($source; "batch_route_percent"; 19; 5; 40),
    shallow_route_hops:
      integer_param($source; "shallow_route_hops"; 3; 2; 5),
    batch_route_hops:
      integer_param($source; "batch_route_hops"; 7; 4; 9),
    deep_route_hops:
      integer_param($source; "deep_route_hops"; 12; 8; 16),
    initial_baggage_bytes:
      integer_param($source; "initial_baggage_bytes"; 640; 128; 4096),
    initial_baggage_members:
      integer_param($source; "initial_baggage_members"; 8; 1; 32),
    bytes_added_per_hop_before:
      integer_param($source; "bytes_added_per_hop_before"; 180; 20; 1000),
    bytes_added_per_hop_after:
      integer_param($source; "bytes_added_per_hop_after"; 780; 50; 1600),
    members_added_per_hop:
      integer_param($source; "members_added_per_hop"; 4; 1; 12),
    other_header_bytes:
      integer_param($source; "other_header_bytes"; 1500; 256; 4096),
    proxy_header_limit_bytes:
      integer_param($source; "proxy_header_limit_bytes"; 8192; 4096; 16384),
    safety_margin_bytes:
      integer_param($source; "safety_margin_bytes"; 512; 128; 2048),
    rollout_start_second:
      integer_param($source; "rollout_start_second"; 60; 10; 260),
    rollout_seconds:
      integer_param($source; "rollout_seconds"; 30; 5; 60)
  } as $unbounded_parameters
| (
    $unbounded_parameters
    | .other_header_bytes = (
        [
          .other_header_bytes,
          (.proxy_header_limit_bytes - 256)
        ] | min
      )
    | .safety_margin_bytes = (
        [
          .safety_margin_bytes,
          (.proxy_header_limit_bytes - .other_header_bytes - 128)
        ] | min
      )
    | .rollout_start_second = (
        [
          .rollout_start_second,
          (.duration_seconds - 10)
        ] | min
      )
    | .rollout_seconds = (
        [
          .rollout_seconds,
          (.duration_seconds - .rollout_start_second)
        ] | min
      )
  ) as $parameters
| {
    lab: "baggage-budget",
    runtime: "jq",
    model_version: 1,
    parameters: $parameters,
    routes: [
      {
        id: "shallow",
        name: "catalog",
        traffic_percent: (
          100
          - $parameters.batch_route_percent
          - $parameters.deep_route_percent
        ),
        hops: $parameters.shallow_route_hops
      },
      {
        id: "batch",
        name: "bulk export",
        traffic_percent: $parameters.batch_route_percent,
        hops: $parameters.batch_route_hops
      },
      {
        id: "deep",
        name: "fraud review",
        traffic_percent: $parameters.deep_route_percent,
        hops: $parameters.deep_route_hops
      }
    ],
    strategies: [
      strategy(
        $parameters;
        "unbounded";
        "Append everything";
        "no budget";
        "the deep route disappears";
        "#ff5d56";
        "Every service appends local context. The ingress view stays small while a downstream proxy becomes the first place to see an oversized request."
      ),
      strategy(
        $parameters;
        "drop-newest";
        "Drop newest members";
        "tail truncation";
        "the request lives, the clue dies";
        "#f5a524";
        "A hard byte cap keeps requests under the wire limit, but late-hop diagnostic keys are exactly the members discarded first."
      ),
      strategy(
        $parameters;
        "random-eviction";
        "Arbitrary eviction";
        "size only";
        "coverage becomes a lottery";
        "#8b75ff";
        "Eviction preserves the byte budget without expressing which context matters. Deep-route evidence survives only in proportion to spare capacity."
      ),
      strategy(
        $parameters;
        "priority-budget";
        "Priority-aware budget";
        "semantic cap";
        "bounded wire, intact diagnosis";
        "#0a9f72";
        "Critical diagnostic keys reserve space while low-value enrichment is shed before injection. Requests and decisive context both survive."
      )
    ],
    telemetry: {
      blind_spot: "Ingress header size and global request success hide baggage accumulated on rare, deep routes.",
      decisive_signal: "Measure propagation before and after every injection, preserving the route, hop, eviction reason, and rejecting component.",
      join_key: "trace_id + route_template + hop_index + baggage_bytes_in + baggage_bytes_out + baggage_member_count + dropped_keys + rejection_point",
      standards_note: "The W3C Baggage specification requires propagation through 64 members and 8192 bytes, while individual HTTP processors can enforce their own field limits."
    }
  }
