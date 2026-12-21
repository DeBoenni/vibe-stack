# Performance checklist

At-a-glance performance checks for reviews and pre-launch gates. Complements the performance
axis of the `code-review-and-quality` skill; budgets and thresholds are recorded in
`CONSTRAINTS.md` (see `constraint-driven-development`). Measure first — optimize only what the
numbers say matters.

## Measure first

- [ ] A baseline exists for the thing you are changing (p50/p95/p99 latency, bundle size, LCP/CLS/INP where applicable) — measured, not assumed
- [ ] The measurement covers the critical user flow, not a synthetic micro-benchmark alone
- [ ] Hot paths are profiled before any optimization (no guessing at the bottleneck)

## Common regressions to check in every change

- [ ] No N+1 query patterns in list/detail paths
- [ ] No unbounded loops or unconstrained data fetching (missing pagination, `SELECT *` on large tables)
- [ ] No synchronous I/O on request paths that should be async
- [ ] No large objects allocated in hot paths; no accidental O(n²) in loops over user data
- [ ] Caching is configured for static assets and repeated queries
- [ ] Database queries on new access paths have appropriate indexes
- [ ] Images are compressed, responsively sized, lazy-loaded where below the fold
- [ ] Bundle size stays within the recorded budget (ratchet: must not grow)

## Web-specific budgets (when the project has a UI)

- [ ] LCP ≤ 2500 ms, CLS ≤ 0.1, INP ≤ 200 ms on the critical flow (Core Web Vitals "good")
- [ ] Latency is tracked as percentiles (p95/p99), never averages alone
- [ ] Third-party scripts are audited for main-thread blocking

## Verification

- [ ] The change was measured before and after on the same workload
- [ ] Any new budget in `CONSTRAINTS.md` names the command that enforces it and was test-fired against a known violation and a clean control
