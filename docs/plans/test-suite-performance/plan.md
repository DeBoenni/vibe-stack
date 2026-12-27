# Plan: speed up the vibe-stack test suite (~330 s → target under 60 s)

> **Historical record — executed 2026-12-21.** All phases complete on branch
> `feat/bash-project-surface`. Result: **326 s → 33 s** (10x), 34/34 tests pass.
> Two commits: `6ba1082` (batched spawns + test fixtures), `0fbd7ee` (tar write +
> copy-tree preservation). One deliberate deviation: the renderer stays in awk
> (batched into one process) rather than being rewritten in pure bash — same spawn
> elimination, zero semantic-drift risk, proven by golden `diff -r`. This plan lives
> in `docs/plans/`, which is tracked and public like the rest of the repo.

## 1. Baseline (measured 2026-12-21 on `feat/bash-project-surface`, Windows + Git Bash)

Command: `pwsh -NoProfile -File test/run-tests.ps1` — **34/34 pass**.

- Full suite: **326 s** by per-test stopwatch (a second wall-clock run took 361 s).
  - `test/manifest.tests.ps1`: ~0.2 s (2 tests)
  - `test/skills.tests.ps1`: ~0.3 s (4 tests)
  - `test/templates.tests.ps1`: ~326 s (28 tests)
- Per-test timing shows the split: every pure-PowerShell validation test finishes in
  **under 2 s**; the tests that invoke the render engine take **20–69 s each**:

  | Test (in `test/templates.tests.ps1`) | Time |
  |---|---|
  | engine renders the full install map with defaults only | 33.8 s |
  | dry run validates but writes nothing | 23.2 s |
  | engine refuses re-init without -Force; -Force overwrites (3 full renders) | 69.1 s |
  | multi-line FORBIDDEN_COMMAND_RULES render an enforcing hook | 31.1 s |
  | DENY_PUSH_SAMPLES … rendered guard suite passes with master | 33.7 s |
  | FORBIDDEN_PATTERN_LIST comma-separated patterns | 29.2 s |
  | adopt mode (-Adopt) | 28.6 s |
  | engine auto-discovers the stack root (dry run) | 20.1 s |
  | engine honors VIBE_STACK_ROOT (dry run) | 20.0 s |
  | adopt dry-run | 19.7 s |
  | (smaller control-flow tests) | 0.5–5.3 s each |

- One full engine render (138 files written) = **41 s**; a dry run ≈ 28 s. A single
  `bash -c 'exit 0'` costs ~30–50 ms, so the engine run is **process-spawn-bound**:
  `skills/vibe-stack-init/scripts/render-templates.sh` spawns roughly **750 external
  processes per full render** — one `awk` per rendered file (line 526), `grep`+`cut`
  per render log (531–532), `bash -n` per rendered `.sh` (528), `sha256sum`+`awk`+2×`sed`
  per file for the manifest entries (546–549), and `mkdir`+`cp` per file on write
  (576–578). On Windows/MSYS each spawn costs ~30–50 ms (fork emulation via
  CreateProcess + DLL load + AV scanning). On Linux the same spawns cost ~1–2 ms.
  (On `dev`, where the harness spawns `sh.exe` instead of `bash.exe`, the same suite
  measured 235 s — `bash.exe` spawns are the costlier binary; root cause identical.)

## 2. Branch context: what `feat/bash-project-surface` changes for this plan

- [ADR-002](../../adr/ADR-002-bash-project-surface.md) (accepted 2026-12-21) switches the
  project surface from POSIX sh to **bash** (D1 shebang `#!/usr/bin/env bash`, D2
  `bash .vibe/hooks/<Name>.sh`, D3 bash-idiomatic internals, D5 unchanged invariants:
  LF for `*.sh`, ERE-only regexes, jq-optional JSON parsing, fail-open hooks, pwsh for
  repo-surface tooling). **Target platforms — Windows/Git Bash, Debian, Ubuntu, Fedora —
  all ship bash at zero extra cost; macOS bash 3.2 and bash-less containers are out of
  scope.** So bash 4+ features (associative arrays, `mapfile`, `[[ =~ ]]` + `BASH_REMATCH`,
  `printf -v`) are now available on every supported surface; Git Bash ships bash 5.x.
- Verified: the branch's Phase 2 modernized shell idioms (`[[ ]]`) in the engine but kept
  the per-file subprocess structure listed in section 1 — the performance diagnosis is
  unchanged. The test harness now uses `Find-Bash` / `Invoke-BashArgs` and `bash -n`
  (`test/templates.tests.ps1`); the 20 engine invocations (`Invoke-Bash`) and the test
  list are the same as on `dev`.

## 3. Constraints

- The 34 existing tests are the spec: all must keep passing, and the engine's observable
  behavior must stay identical — same JSON summary shape, same exit codes (0/1/2),
  re-init protection, unresolved-placeholder abort **before any write**, the `bash -n`
  guard on rendered `.sh`, strict JSON unescape, adopt-mode `keep` semantics.
- Project surface is bash (ADR-002): bash 4+ idioms allowed; no POSIX/dash constraint
  anymore. Keep ADR-002 D5 invariants: jq-optional JSON parsing (awk stays for JSON, but
  only a handful of invocations), ERE-only regexes, LF line endings for `*.sh`.

## 4. Phase 1 — Engine: batch the subprocess spawns (`skills/vibe-stack-init/scripts/render-templates.sh`)

1. **Render in one batched awk process** (deviation from the original pure-bash
   plan — same spawn elimination, zero semantic-drift risk).

   > **Amendment (2026-12-21, audit finding L-16):** the prescription below (a pure-bash
   > `BASH_REMATCH` substitution loop) was **not** executed. What shipped is what the
   > heading describes: one batched awk process over `jobs.tsv` with `render.awk` kept,
   > proven byte-identical by golden `diff -r` (see the status header). The original
   > prescription is kept below as the plan record.

   Replace the per-file
   `awk -f render.awk`
   (line 526) with a bash function: load defaults/values/extra into associative arrays,
   then substitute with a `while [[ $text =~ \{\{([A-Z0-9_]+)\}\} ]]` loop
   (`BASH_REMATCH`, fixpoint up to 10 passes) — same semantics as the awk version
   (SEEN/UNRESOLVED collection, `default:` comment extraction, LF forcing for `*.sh`).
   Removes ~28 `awk` + 56 `grep`/`cut` spawns → 0. The `render.awk` heredoc can then be
   dropped or kept only as documentation; JSON parsing still uses `json.awk`, but that
   is already just ~5 invocations per run (map, defaults, stack manifest, values, rendered
   manifest check).
2. **Hash the manifest in one pass.** One `sha256sum` call over all source files (it
   accepts multiple operands; use `xargs -0` if the list is long), piped into one
   awk/bash loop that emits `files.jsonl` in `write.tsv` order, replicating the current
   backslash/quote escaping exactly. Removes ~414 spawns (sha256sum+awk+2×sed per file,
   lines 546–549) → ~2.
3. **Write phase in one shot.** Stage the complete tree under `$work/stage` with final
   relative paths, then a single `tar -C stage -cf - . | tar -C ProjectRoot -xf -`
   (or `cp -r`; keep the per-file loop as a fallback if the tool is missing). Removes
   ~276 spawns (`mkdir`+`cp` per file, 576–578) → 2.
4. **`bash -n` guard in one driver.** Generate a small driver script that loops
   `bash -n` over the staged `*.sh` files and run it once; the abort must still name the
   failing file. Removes ~15 spawns → 1.

Net: ~750 spawns → ~30. Expected on this machine: full render 41 s → ~5 s, dry run
~28 s → ~4 s. This also speeds up real `vibe-stack-init` runs, not just the tests.

## 5. Phase 2 — Tests: stop re-rendering the full map ~11 times (`test/templates.tests.ps1`)

- Add a **minimal-map fixture** (~3 entries: one render + one copy + manifest) built in
  `$tmp2`, and use it for the pure control-flow tests: re-init without `-Force` / with
  `-Force` (currently 3 full renders, 69 s), auto-discovery dry run, `VIBE_STACK_ROOT`
  dry run, adopt dry-run, dry-run-writes-nothing.
- Use a **reduced map** (just the hook under test) for the multi-line-rules test
  (`Guard-Shell-Command.sh`) and the pattern-list test (`Guard-Git-Commit.sh`).
- Keep **full renders only where rendered content is asserted**: the initial render,
  adopt mode (`written >= 100`), and the master-branch test (it executes the rendered
  guard suite end-to-end). 3 full renders instead of 8; small maps instead of 3 full dry
  runs. (Mechanics unchanged by the bash switch — only the harness names differ:
  `Invoke-Bash`, `bash -n`.)

## 6. Phase 3 — Verification

1. Run the suite before and after on this branch; all 34 tests pass; record per-test
   timings with a stopwatch-wrapped runner (the approach used for the baseline above).
2. Golden check: render the full map with the pre-change engine
   (`git show feat/bash-project-surface:skills/vibe-stack-init/scripts/render-templates.sh`)
   and the new one into two temp dirs; `diff -r` must be empty and the JSON summaries
   equal — this is what proves the batched renderer is byte-identical to the per-file one.
3. The master-branch test (running the rendered `test/vibe-config.tests.sh`) serves as an
   end-to-end check of the new engine output.

## 7. Result (actual, measured 2026-12-21)

- Phase 1 alone: ~326 s → ~37 s (batched awk render, one-pass hashing, batched mkdir).
- Phases 1 + 2: **~326 s → ~37 s**.
- Follow-up squeeze (tar staged write + copy-tree preservation): **~37 s → ~33 s**;
  full engine render 41 s → **1.6 s** (26x).
- Golden `diff -r` byte-identical against the pre-change engine for full render and
  adopt mode; JSON summaries, exit codes, and error paths unchanged; 34/34 pass.

## 8. Risks

| Risk | Mitigation |
|---|---|
| Batched awk render differs from per-file render in some edge case (state reset between jobs, escaping, fixpoint order, CRLF) | Golden `diff -r` check against the pre-change engine output; the 34 tests; byte-level LF handling for `*.sh` kept |
| MSYS `tar` / `cp -r` behavior on Git Bash | Per-file copy loop kept as fallback behind a capability check |
| Behavior drift in JSON summary / exit codes / abort-before-write | 34 tests + golden check; invariants listed in section 3 are the checklist |
| Test restructuring loses coverage | Keep 3 full-map renders covering all entry classes; do not touch assertions |
| Bash version differences across targets | Targets all ship bash ≥ 4.4 (Git Bash 5.x); macOS out of scope per ADR-002 |

## 9. Out of scope

Parallelizing the test files, migrating to Pester, changing the `test/run-tests.ps1`
harness, changing what any test asserts, and touching the branch's own decision records
(`docs/adr/ADR-002*`, `docs/plans/bash-project-surface/plan.md`) — this plan was updated
on the branch per request, but those files stay as they are.
