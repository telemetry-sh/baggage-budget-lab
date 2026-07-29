# Baggage Budget Lab

Ingress sees a 2.1 KB request. Twelve services later, accumulated distributed
baggage crosses an 8 KB proxy limit.

This interactive lab models the carrying cost of propagation context. A
one-percent deep route fails with HTTP 431 while global request success still
looks healthy—or a blunt size cap keeps the request alive while silently
discarding the exact diagnostic keys needed to explain it.

The deterministic simulation is executable **jq**. A dependency-free Python
HTTP adapter exposes it to a responsive browser workbench where you can tune
traffic, route depth, baggage growth, enrichment rollout, and wire limits.

## Default result

The model runs 500 requests per second for 180 seconds across three routes:

| Route | Traffic | Hops |
| --- | ---: | ---: |
| Catalog | 80% | 3 |
| Bulk export | 19% | 7 |
| Fraud review | 1% | 12 |

An enrichment rollout grows each hop's contribution from 180 to 780 bytes.
The ingress request remains 2,140 bytes, but the deep path would reach 11,500
bytes. Its first rejecting proxy is hop 8.

| Policy | Global success | Deep success | Deep clue coverage | Rejected |
| --- | ---: | ---: | ---: | ---: |
| Append everything | 99.4% | 42.2% | 100% | 520 |
| Drop newest | 100% | 100% | 0% | 0 |
| Arbitrary eviction | 100% | 100% | 62% | 0 |
| Priority-aware budget | 100% | 100% | 100% | 0 |

The alternatives reveal two independent outcomes: whether the request arrives
and whether its decisive context arrives with it.

## Why telemetry matters

An ingress-only header metric cannot see context appended downstream. A trace
that ends at the rejecting proxy does not explain the missing spans after it.
The decisive evidence is the propagation decision at each border:

```text
trace_id
+ route_template
+ hop_index
+ baggage_bytes_in
+ baggage_bytes_out
+ baggage_member_count
+ dropped_keys
+ rejection_point
```

Keeping those fields together lets telemetry.sh distinguish a transport
failure from an instrumentation gap, identify the first component enforcing a
smaller budget, and prove whether a mitigation preserved meaningful context
instead of merely shrinking the carrier.

## Run it

Requirements: jq 1.6 or newer and Python 3.

```bash
make run
```

Open [http://localhost:8080](http://localhost:8080).

Run the model directly:

```bash
jq --null-input \
  --argjson params '{}' \
  --from-file src/model.jq
```

Override any combination of inputs:

```bash
jq --null-input \
  --argjson params '{
    "deep_route_percent": 8,
    "deep_route_hops": 16,
    "bytes_added_per_hop_after": 1200
  }' \
  --from-file src/model.jq
```

Or use the container:

```bash
docker build -t baggage-budget-lab .
docker run --rm -p 8080:8080 baggage-budget-lab
```

## Verify it

The checks cover deterministic output, parameter clamping, alternate
scenarios, the HTTP contract, invalid-input handling, security headers,
JavaScript syntax, and responsive page structure.

```bash
make check
make container-test
```

GitHub Actions runs both the native and production-container suites.

## Standards context

The [W3C Baggage specification](https://www.w3.org/TR/baggage/#limits)
requires platforms to propagate all baggage when the encoded value has at
most 64 members and 8,192 bytes. Above either threshold, implementations may
drop members. That baggage limit is distinct from limits applied to the whole
HTTP field section by an individual proxy or server.

[RFC 6585](https://www.rfc-editor.org/rfc/rfc6585.html#section-5) defines HTTP
431 for requests a server will not process because the header fields are too
large. [OpenTelemetry's baggage guidance](https://opentelemetry.io/docs/concepts/signals/baggage/)
also notes that baggage travels in request headers, is not automatically a
span attribute, and needs deliberate security handling.

The model uses [jq's functional filters](https://jqlang.org/manual/v1.7/) to
make every propagation-policy tradeoff inspectable and repeatable.

## Model boundaries

This is a deterministic teaching model, not a proxy benchmark. It assumes
fixed route shares and models header bytes rather than constructing real
user-controlled baggage. It deliberately does not put secrets or personal
data in propagation context.

Built to demonstrate why per-hop, high-cardinality evidence matters with
[telemetry.sh](https://telemetry.sh).
