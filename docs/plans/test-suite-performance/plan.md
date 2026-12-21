# Plan: speed up the vibe-stack test suite (235 s → target under 60 s)

> **Status: draft (2026-12-21).** Measured and diagnosed; no code changed yet. Phase 1 is
> deliberately not started. This plan lives in `docs/plans/`, which is tracked and public
> like the rest of the repo.

## 1. Baseline (measured 2026-12-21, Windows + Git Bash, `pwsh -NoProfile -File test/run-tests.ps1`)

- Full suite: **235 s (3 min 55 s), 34/34 pass**.
  - `test/manifest.tests.ps1`: ~0.2 s (2 tests)
  - `test/skills.tests.ps1`: ~0.3 s (4 tests)
  - `test/templates.tests.ps1`: ~234 s (28 tests)
- Per-test timing shows the split: every pure-PowerShell validation test finishes in **under
  1 s**; the tests that invoke the render engine take **22–64 s each**:

  | Test | Time |
  |---|---|
  | engine renders the full install map with defaults only | 31.8 s |
  | dry run validates but writes nothing | 22.5 s |
  | engine refuses re-init without -Force; -Force overwrites (3 full renders) | 64.2 s |
  | multi-line FORBIDDEN_COMMAND_RULES render an enforcing hook | 35.0 s |
  | engine auto-discovers the stack root (dry run) | 23.4 s |
  | engine honors VIBE_STACK_ROOT (dry run) | 22.5 s |
  | adopt mode (-Adopt) | 34.0 s |
  | adopt dry-run | 23.5 s |
  | master-branch rendered guard suite + pattern-list test | ~30 s each |

  (Per-test numbers were taken while a second full run was executing, so they are slightly
  inflated; the clean total is 235 s.)
- One full engine render (138 files written) = **42 s**; a dry run = **28 s**. A single
  `sh -c 'exit 0'` costs ~30 ms, so the engine run is **process-spawn-bound**:
  `skills/vibe-stack-init/scripts/render-templates.sh` spawns roughly **750 external
  processes per full render** — one `awk` per rendered file (28), `grep`+`cut` per render
  log, `sh -n` per rendered `.sh`, `sha256sum`+`awk`+2×`sed` per file for the manifest
  entries (138), and `mkdir`+`cp` per file on write (138). On Windows/MSYS each spawn
  costs ~30–50 ms (fork emulation via CreateProcess + DLL load + AV scanning). On Linux
  the same spawns cost ~1–2 ms, which is why the suite feels slow specifically on Windows.

## 2. Constraints

- The 34 existing tests are the spec: all must keep passing, and the engine's observable
  behavior must stay identical — same JSON summary shape, same exit codes (0/1/2),
  re-init protection, unresolved-placeholder abort **before any write**, the `sh -n`
  guard on rendered `.sh`, strict JSON unescape, adopt-mode `keep` semantics.
- The engine stays POSIX sh + POSIX awk (dash-safe, no bashisms; must run on Git Bash,
  Linux `/bin/sh`, macOS). No gawk-only constructs — e.g. clear arrays with
  `split("", arr)`, not whole-array `delete arr`.

## 3. Phase 1 — Engine: batch the subprocess spawns (`skills/vibe-stack-init/scripts/render-templates.sh`)

1. **One awk process renders all ops.** Change `render.awk` to take a jobs file
   (`template <TAB> output <TAB> LF-flag` per line) and loop per file internally, appending
   all `SEEN`/`UNRESOLVED` lines to one log. ~84 spawns → 1.
2. **Hash the manifest in one pass.** One `sha256sum` call over all source files (it
   accepts multiple operands), piped into one awk that joins on path and emits
   `files.jsonl` in `write.tsv` order, replicating the current backslash/quote escaping
   exactly. ~414 spawns → 2.
3. **Write phase in one shot.** Stage the complete tree under `$work/stage` with final
   relative paths, then a single
   `tar -C stage -cf - . | tar -C ProjectRoot -xf -` (or `cp -r`; keep the per-file loop as
   a fallback if the tool is missing). ~276 spawns → 2.
4. **`sh -n` guard in one driver.** Generate a small driver script that loops `sh -n` over
   the staged `*.sh` files and run it once; the abort must still name the failing file.
   ~15 spawns → 1.

Net: ~750 spawns → ~30. Expected on this machine: full render 42 s → ~5 s, dry run
28 s → ~4 s. This also speeds up real `vibe-stack-init` runs, not just the tests.

## 4. Phase 2 — Tests: stop re-rendering the full map ~11 times (`test/templates.tests.ps1`)

- Add a **minimal-map fixture** (~3 entries: one render + one copy + manifest) built in
  `$tmp2`, and use it for the pure control-flow tests: re-init without `-Force` / with
  `-Force` (currently 3 full renders, 64 s), auto-discovery dry run, `VIBE_STACK_ROOT`
  dry run, adopt dry-run, dry-run-writes-nothing.
- Use a **reduced map** (just the hook under test) for the multi-line-rules test
  (`Guard-Shell-Command.sh`) and the pattern-list test (`Guard-Git-Commit.sh`).
- Keep **full renders only where rendered content is asserted**: the initial render,
  adopt mode (`written >= 100`), and the master-branch test (it executes the rendered
  guard suite end-to-end). 3 full renders instead of 8; small maps instead of 3 full dry
  runs.

## 5. Phase 3 — Verification

1. Run the suite before and after; all 34 tests pass; record per-test timings with a
   stopwatch-wrapped runner (the approach used for the baseline above).
2. Golden check: render the full map with the old engine (`git show HEAD:...`) and the
   new one into two temp dirs; `diff -r` must be empty and the JSON summaries equal.
3. The master-branch test (running the rendered `test/vibe-config.tests.sh`) serves as an
   end-to-end check of the new engine output.

## 6. Expected result

- Phase 1 alone: ~235 s → ~120 s.
- Phases 1 + 2: **~235 s → roughly 25–40 s**.

## 7. Risks

| Risk | Mitigation |
|---|---|
| awk portability (macOS BSD awk) | POSIX-only constructs; BSD awk cannot be tested in this environment — flag for a manual check on a Mac |
| MSYS `tar` / `cp -r` behavior on Git Bash | Keep the per-file copy loop as a fallback behind a capability check |
| Behavior drift in the engine | 34 tests + `diff -r` golden check against the old engine output |
| Test restructuring loses coverage | Keep 3 full-map renders covering all entry classes; do not touch assertions |

## 8. Out of scope

Parallelizing the test files, migrating to Pester, changing the `test/run-tests.ps1`
harness, changing what any test asserts.
