# Testing patterns reference

Quick reference of this project's testing patterns, illustrating the universal principles from
the `test-driven-development` skill (Arrange-Act-Assert, naming, mock discipline,
anti-patterns). The syntax is specific to the project's runner; the principles transfer to any
ecosystem.

## How this project tests


- **Runner and version:** `pwsh 7+ (PowerShell 7, #Requires -Version 7.0) running the dependency-free runner test/run-tests.ps1, which runs the test/*.tests.ps1 group files (no Pester, no modules; parallel by default — one pwsh per group file, `-Serial` dot-sources all in one process)`. Pin the version explicitly — a bare
  `invoke-the-suite` may load the newest installed version, which may not be supported.
- **Suite command:** `pwsh -NoProfile -File test/run-tests.ps1` — run each suite pass in a fresh process.
- **Test files:** `*.Tests.*` under `test/`.
- **Fixtures:** inputs live under test/. Tests resolve them relative to the test
  file's own directory — never by walking up to the repo root. Fixtures stay **synthetic** —
  never real personal data.

## Test structure (Arrange-Act-Assert)

- One shared setup block per test file (at file top level) that loads the code under test, so
  every `Describe`-style block in the file sees it. A setup block inside a group is visible
  only within that group; never put two setup blocks in one group — merge them into one.
- Per-test setup/teardown for isolated state (fresh temp dir per test, cleaned up afterwards).

```
Describe '<unit under test>' {
  It '<expected behavior in plain English>' {
    # Arrange → Act → Assert
  }
}
```

## Naming

Pattern: `It '<expected behavior in plain English>'` — every test name reads like a
specification.

## Mocking / test doubles

```
Mock (replace) only at boundaries:     Don't mock:
├── File system (use temp dirs)        ├── Internal helper functions
├── The input data (synthetic fixtures)  ├── Pure data transforms
└── Time (fixed timestamps)            └── The framework/libraries themselves — use the real ones
```

Prefer real implementations over fakes. Only isolate the file system (temp output dirs) so
tests are repeatable and never touch the project's output directory.

## What to cover

| Scenario | Example |
|----------|---------|
| Happy path | Valid input produces expected output |
| Empty input | Empty string, empty array, null, undefined |
| Boundary values | Min, max, zero, negative |
| Error paths | Invalid input, missing files, timeouts — clean error + non-zero exit |
| Concurrency | Rapid repeated calls, out-of-order responses |
| Output safety | Output path is always under the output dir; inputs never modified |

## Test anti-patterns

| Anti-Pattern | Problem | Better approach |
|---|---|---|
| Testing implementation details | Breaks on refactor | Assert on outputs (files written, exit codes, return values) |
| Shared mutable state between tests | Tests pollute each other | Fresh temp state per test |
| Testing the framework itself | Wastes time, not your bug | Use the real thing; assert only on what your code controls |
| Skipping tests to get green | Hides real bugs | Fix or delete the test |
| Overly broad assertions everywhere | Doesn't catch regressions | Assert the specific expected value |
| No error-path tests | Swallowed errors, false confidence | Every `throw` in the code has a failure test |
| Manual-only verification | Doesn't persist | Anything verified by hand once goes into a test |

## Test evidence

Never claim that tests pass unless the command was actually executed.

For every recorded test run, capture at least:

- Toolchain version (runtime, runner)
- Exact command executed
- Passed / Failed / Skipped counts
- Whether the command completed successfully

Do not infer test results from code inspection or from previous runs.
If the test suite cannot be executed, record that explicitly instead of reporting it as green.

## One suite run at a time

Run one full suite per machine (or per git worktree) at a time. Test fixtures use GUID-unique
temporary paths, so two runs never collide on files — but the suite contains timing-sensitive
tests (signal handling, process-tree enumeration, truncation windows), and two runs under load
push those past their margins, producing failures that do not reproduce on a quiet machine.
When a run must happen while another is active, expect and re-check timing failures; do not
"fix" them.
