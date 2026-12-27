# Hook run benchmark — D3 spawn reduction (plan Task 3.2)

**Verdict: the D3 win is real and measured, but the plan's under-100 ms target is NOT met on
this machine.** One `Guard-Shell-Command` run (default render, allow payload) went from
**195.7 ms to 131.2 ms median** (median of 5 alternating runs per side, ranges non-overlapping)
after Task 3.1 eliminated the `dirname` and `cat` spawns that this benchmark exercises (the
`sed` removal shows in the protected-dirs row; the `grep`/`head` removals live in
Session-Context, which this hook benchmark does not exercise). The remaining time is bounded by
process creation that Task 3.1 cannot remove: jq startup (~57 ms) plus bash startup (~25 ms)
plus ~50 ms of script work. All numbers measured 2026-12-23 on Windows + Git Bash
(bash 5.3.20, jq 1.8.2, git 2.56.1, 20 cores, no competing processes from the measuring
session; MSYS `/proc/loadavg` is synthetic on Windows, so sides were interleaved A/B,A/B,… so
drift favors neither).

## Claim tested

"One guard-hook run on Git Bash is under 100 ms (plan Task 3.2 target) after the Task 3.1
spawn elimination." **Result: missed** — 131.2 ms median. The D3 comparison itself (pre vs post
Task 3.1) is a measurable win; the absolute target was a hypothesis and is recorded as missed
with the limiter named (plan section 10 risk row: targets are hypotheses until measured).

## Method (benchmark-checklist)

- Both sides are **freshly rendered** projects: pre = `git archive de41b1d` (pre-Task-3.1)
  extracted to a temp dir and rendered with its own engine; post = HEAD `d09c6da` rendered with
  the current engine. The repo's own `.vibe/` dogfood copies are stale by design (human
  decision 2026-12-23) and were NOT measured.
- Render commands (project roots pre-created with `mkdir -p`):
  `bash <src>/skills/vibe-stack-init/scripts/render-templates.sh -StackRoot <src> -ProjectRoot
  <proj> -Map <src>/skills/vibe-stack-init/references/install-map.json` — plus `-Values
  <values>` with `{"PROTECTED_DIR_LIST": "C:/protected"}` for the protected-dirs variant.
- Hook: rendered `.vibe/hooks/Guard-Shell-Command.sh`. Payloads on stdin via file redirect,
  verbatim: allow = `{"tool_input":{"command":"git status"}}`; deny =
  `{"tool_input":{"command":"git push --force origin main"}}`. Timing: `EPOCHREALTIME` (bash
  builtin, no spawn) brackets each single hook run; the ms conversion runs outside the timed
  region. The hook process spawn itself is inside the timed region, matching production (Vibe
  spawns the hook per event).
- 5 alternating runs per side (pre, post, pre, post, …) after one unrecorded warmup run per
  side. Median and range reported; the pre/post gap (64.5 ms) is far larger than the
  run-to-run variation within either side. Limiter probes: 10 runs each, median and range.
- Correctness (checklist Q4/Q7): verified once per side (not re-checked on every timed run) —
  the deny payload produced exactly one deny and the allow payload produced no deny, so the
  timed runs do real parse + match work.

## Results

| Measurement | Pre-3.1 (de41b1d) | Post-3.1 (d09c6da) | Delta |
|---|---|---|---|
| Default render, allow payload, median of 5 | 195.7 ms (range 182.5–204.3) | 131.2 ms (range 130.3–141.2) | −64.5 ms (−33%) |
| Protected-dirs render (`PROTECTED_DIR_LIST=C:/protected`), allow payload, median of 5 | 275.4 ms (range 260.0–295.3) | 183.6 ms (range 180.2–196.9) | −91.8 ms (−33%) |
| Deny payload, post side only, median of 5 | — | 108.0 ms (range 104.2–116.4) | deny exits the rule loop early |

Raw runs (ms), default render allow payload — pre: 195.7, 185.9, 198.1, 204.3, 182.5;
post: 136.6, 130.3, 130.4, 141.2, 131.2. Protected-dirs — pre: 295.3, 275.4, 260.0, 286.8,
261.7; post: 180.2, 183.6, 196.9, 184.8, 182.4. Deny payload post: 116.4, 114.0, 108.0, 104.2,
107.4.

Delta decomposition (default render): the 64.5 ms win ≈ the two removed spawns — `dirname`
(median 23.0 ms) + `cat` heredoc read (median 31.9 ms), both measured below — plus ~10 ms of
reduced script work (builtin source line and builtin heredoc read instead of spawn+exec).

## Limiter (checklist Q1) — why 100 ms was not reachable

Measured on the same machine, 10 runs each, median and range:

| Probe | Median | Range |
|---|---|---|
| `bash -c true` (process creation only) | 24.8 ms | 23.9–25.7 |
| empty bash script (startup + exit) | 24.8 ms | 24.4–25.2 |
| `jq` alone (`printf '{}' \| jq -e -j '1'`) | 57.0 ms | 51.2–73.4 |
| `dirname` spawn (old source line) | 23.0 ms | 22.2–23.5 |
| `cat` heredoc read (old guard templates) | 31.9 ms | 31.2–33.5 |
| `sed` pipeline (old `regex_escape` form) | 37.6 ms | 29.4–46.0 |

The post-3.1 hook run spawns exactly two processes: the hook's bash (~25 ms) and the single
jq call inside `json_load` (~57 ms). That is ~82 ms of pure process creation before any script
work; the remaining ~50 ms is `json_load` program construction + `mapfile` transfer + the rule
loop. The 100 ms target left only ~18 ms of script-work budget after process creation, which
the JSON extraction and rule matching cannot fit into. Removing the jq spawn would mean
abandoning jq — a decided human decision (plan section 12 decision 1, ADR-008 D1) — so the
target is recorded as missed with the limiter named, not silently re-baselined.

Protected-dirs attribution (review-corrected decomposition): post-prot minus post = 52.4 ms is
the rule-loop work the five protected-dir rules add on **both** sides (ERE matching; note
`re_match_i` wraps each match in a `( shopt -s nocasematch; [[ =~ ]] )` subshell, so per-match
fork overhead is included) — it is not spawns. pre-prot minus pre = 79.7 ms is that same
rule-loop work plus the one removed `sed` spawn: by difference ~27 ms, against a standalone
`sed` pipeline median of 37.6 ms (range 29.4–46.0) — same order, the gap within this machine's
run-to-run variation. Cross-check (consistency, not independent confirmation — the match is
approximate: the in-context sed cost by difference runs below its standalone probe median,
which partly cancels the ~10 ms script-work term in the default-render decomposition):
pre-prot minus post-prot = 91.8 ms ≈ the three removed
spawns (`dirname` 23.0 + `cat` 31.9 + `sed` 37.6 = 92.5 ms measured medians).

## Context and caveats

- The plan section 3 baseline (~300 ms per hook run, 10–13 spawns) was measured 2026-12-22
  with **jq absent** (awk fallback path) and predates audit slices 8/10/11; it is not directly
  comparable. The honest before for the D3 win is the pre-3.1 render measured here (195.7 ms).
- Single machine, Windows + Git Bash only. The Debian (mawk) run remains outstanding (no Linux
  host available); on Linux the same spawns cost 1–2 ms (plan section 3), so the absolute
  numbers here are Windows-specific while the spawn-count reduction is platform-independent.
- Spawn count per default-render Guard-Shell-Command run: pre-3.1 = bash + dirname + jq + cat
  (heredoc) = 4 processes (~137 ms of measured process creation, medians summed); post-3.1 =
  bash + jq = 2 processes (~82 ms). With one protected dir, pre-3.1 adds one `sed` pipeline
  (~38 ms); post-3.1 adds none.
