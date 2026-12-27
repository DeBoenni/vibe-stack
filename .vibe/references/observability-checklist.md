# Observability checklist

At-a-glance version of the `observability-and-instrumentation` verification list, including the
pre-launch instrumentation gate referenced by `shipping-and-launch`.

## Logs

- [ ] Every log line is a structured event (JSON) with a stable event name and machine-readable fields — no string interpolation
- [ ] A correlation/request ID is on every line, span, and outbound call
- [ ] Every log sink written by more than one entry point carries an entry-point field set where the run starts
- [ ] No secrets, tokens, or unredacted PII in any log line (spot-check actual output, not just the code)

## Metrics

- [ ] RED (rate, errors, duration) on every new endpoint and external dependency; USE for resources
- [ ] Label sets are small and bounded — never user IDs, raw URLs, or error text as labels
- [ ] Latency is a histogram; p95/p99 are queryable

## Tracing

- [ ] OpenTelemetry (or equivalent) propagates context across every async boundary
- [ ] One request can be followed end-to-end without broken spans

## Alerts and runbooks

- [ ] Every new alert is symptom-based (users feel it), actionable, has a threshold + duration, and uses only page/ticket severities
- [ ] Every alert links to a runbook in `docs/runbooks/<alert-name>.md` (what it means, first check, escalation)
- [ ] Each new alert was test-fired once and reached the right channel

## Pre-launch gate

- [ ] An induced failure in staging was located via telemetry alone, without reading the source
- [ ] Dashboards exist for the on-call questions written down for this feature
