# Protected-dir matching: repo-root-aware target resolution

> **Status: DRAFT (2026-12-24).** Companion plan:
> [../plans/bash-project-surface/root-aware-target-resolution/plan.md](../plans/bash-project-surface/root-aware-target-resolution/plan.md).
> Base: HEAD `b0cddc8` (dogfood `.vibe/` re-rendered to stack 0.6.0 in that commit).
> Nothing in this document is decided; every recommendation is a proposal awaiting a human
> decision record, per the repo's residual-acceptance process (ADR-007 D3, cp -D… precedent
> 2026-12-22).

## 1. Question

Should the guard-shell protected-dir rule distinguish the protected **root** directory
(`references/`, from `PROTECTED_DIR_LIST`) from **same-named deeper directories**
(`.vibe/references/`, `skills/*/references/`), and if so, how — given that ADR-007 already
prototyped and rejected text anchoring?

## 2. Measured baseline (2026-12-24, live rendered hook at `b0cddc8`)

Probe matrix run against `.vibe/hooks/Guard-Shell-Command.sh` (the 0.6.0 render), payloads
built with `jq -n --arg` so every payload is valid JSON (an earlier probe artifact — a
malformed payload fails open per the documented hook contract — was re-run and discarded):

| Vector | Command | Today |
|---|---|---|
| root write, relative | `cp /tmp/x references/y` | DENY |
| root write, ./-prefixed | `cp /tmp/x ./references/y` | DENY |
| root write, absolute MSYS | `cp /tmp/x /c/…/vibe-stack/references/y` | DENY |
| root write, dotdot segment | `cp /tmp/x foo/../references/y` | DENY |
| root write, double dotdot | `cp /tmp/x sub/../../references/y` | DENY |
| root write, case variant | `cp /tmp/x REFERENCES/y` | DENY |
| root write, quoted target | `cp /tmp/x "references/y"` | DENY |
| root write, backslash separator | `cp /tmp/x references\y` | DENY |
| root write, echo redirect | `echo hi > references/y` | DENY |
| root write, rm / cp -t / tee | `rm references/y` etc. | DENY |
| **deeper same-named** | `cp /tmp/x .vibe/references/y` | **DENY (residual)** |
| **deeper same-named** | `cp /tmp/x skills/vibe-stack-init/references/y` | **DENY (residual)** |
| **deeper, absolute** | `cp /tmp/x /c/…/vibe-stack/.vibe/references/y` | **DENY (residual)** |
| **deeper, echo / rm / cp -t / quoted** | 4 more vectors | **DENY (residual)** |
| **outside project** | `cp /tmp/x ~/references/y` | **DENY (residual)** |
| read from root protected | `cp references/y /tmp/x` | ALLOW |
| read from deeper | `cp .vibe/references/y /tmp/x` | ALLOW |
| unrelated write / git status | `cp /tmp/x /tmp/y`, `git status` | ALLOW |

Summary: root writes DENY across every spelling (10/10); deeper same-named writes DENY
(6/6) — the ADR-007 D3 residual; the residual also bites **outside the project**
(`~/references/y`); reads and unrelated commands ALLOW.

Live impact: the residual fired during the 0.6.0 dogfood re-render on 2026-12-24 — a
legitimate `cp` into `.vibe/references/` was denied by the session's own pre-tool hook.

## 3. Record trail (what is already decided)

- **ADR-006 D4** — the deny matrix is defense-in-depth, not a security boundary; residuals
  are documented, and closing them "needs shell-lexer fidelity whose false-positive
  trade-offs are rejected"; "a human decision to fund lexer-grade normalization would be a
  new slice" (docs/adr/ADR-006-deny-matrix-semantics.md, D4 and Alternatives).
- **ADR-007 D3** — "a same-named deeper directory in target position still denies …
  over-denial, accepted: path-start anchoring was prototyped and rejected because it opens
  an absolute-path bypass (`cp x /c/repo/references/y` would ALLOW) that the rule text
  cannot close without repo-root knowledge" (docs/adr/ADR-007-protected-dir-write-targets.md).
  Alternatives Considered: anchoring "trades over-denial for an absolute-path bypass; the
  fail-closed direction is preferred for a write-protection rule, and closing it properly
  needs repo-root-aware matching — a larger change, not funded here."
- **Audit doc** — slice 1 found the false positive (any-position match, incl. reads from
  `skills/vibe-stack-init/references/`); slice 8 (2026-12-22) fixed the verb/target
  semantics only (docs/analyses/bash-project-surface-audit.md, slice-1 residual and
  "Fix status — slice 8"). Rollout note (slice 8): rendered hooks are project-owned —
  already-rendered projects keep the old rule until re-rendered with explicit human
  authorization.
- **Simplification (0.6.0)** — out of scope for matching semantics; it set the perf
  baseline this work must respect: one hook run 126 ms median, external spawns eliminated
  from hot paths (at most the jq call plus git where needed) —
  docs/plans/bash-project-surface/bash-surface-simplification/plan.md, Task 3.1 record.

## 4. Findings

- **F1 (measured).** The residual over-denies 6/6 deeper same-named write vectors and 1
  outside-project vector (`~/references/y`). It is fail-closed: no protected write is
  allowed by it.
- **F2 (recorded).** Naive root-anchoring (`(^|[[:space:]]|\./)DIR[/\]`) opens an
  absolute-path bypass — measured today: the absolute-under-root vector DENYs only because
  the match is any-position. Any fix must keep that vector DENY.
- **F3 (recorded).** Fail-closed is the preferred direction for a write-protection rule
  (ADR-007); every new ALLOW residual requires an explicit, recorded human acceptance
  (cp -D… precedent, 2026-12-22) before merge.
- **F4 (recorded).** Perf budget: 126 ms median per hook run with hot-path spawns
  eliminated. Per-operand `realpath` spawns would regress this; normalization must be
  bash-builtin or batched, and any spawn increase must be measured against the baseline
  (benchmark-checklist).
- **F5 (measured).** Windows path forms: backslash separator and case variants DENY today
  (case-insensitive matching via `re_match_i`). A prefix-compare fix must preserve both —
  bash string comparison is case-sensitive, so case folding (or `nocasematch`) is required
  on Windows.
- **F6 (measured + inference).** Dot-segment bypass: `foo/../references/y` DENYs today
  only via the any-position match. Purely textual root-anchoring would ALLOW it — a real
  write into the protected dir. Resolution must collapse dot segments textually or fail
  closed on targets it cannot normalize.
- **F7 (inference, unmeasured).** Symlinked intermediate directories are invisible to
  textual resolution (`link -> references`, then `cp x link/y`). Candidate accepted
  residual, or fund filesystem resolution (F4 cost).

## 5. Options considered

| Option | Shape | Bypass surface (fail-open) | Over-denial surface | Spawn cost |
|---|---|---|---|---|
| A. Status quo | any-position text match (ADR-007 D3) | none measured | deeper same-named dirs, outside-project paths (F1) | none |
| B. Root-anchored text patterns | `^(\./)?DIR/` + `^$PWD/DIR/` (MSYS + Windows forms) | dot segments (F6), `~`, symlinks (F7), unlisted absolute forms | much reduced | none |
| C. Resolve-then-compare | bash-builtin dot-segment collapse against `$PWD`, prefix-compare to `$PWD/DIR`, fail closed on un-normalizable targets | symlinks (F7) only | minimal (un-normalizable → deny) | none (builtins) |
| D. Filesystem resolution | `realpath -m` per target operand, prefix-compare | none known | minimal | per-operand spawn — regresses F4 |
| E. Hybrid | C as base + one batched `realpath -m` hardening pass, measured | symlinks closed if the batch is affordable | minimal | one spawn per hook run, must fit F4 |

Option B alone is the trap ADR-007 already mapped: it looks cheap and quietly trades
over-denial for the dot-segment/absolute bypasses (F2, F6). Option D is semantically
cleanest and perf-hostile (F4). Option A is the recorded acceptance.

## 6. Recommendation (proposal — not decided)

**Option C as the base shape**, with E's batched `realpath` hardening evaluated in the
plan's Phase 0 prototype and adopted only if it fits the F4 budget. Rationale: C closes
the measured residual (F1) and the dot-segment bypass (F6) with zero spawns, keeps the
fail-closed direction (F3) via deny-on-un-normalizable, and leaves exactly one candidate
residual (F7, symlinks) for explicit human acceptance. Helper placement (generic
`stack/hooks/lib.sh` with a `declare -F` fail-open guard per the M-1 `normalize_cmd`
precedent, vs template-inline) is plan decision D4 — lib.sh placement reaches initialized
projects via `vibe-stack-update`; template-inline reaches them only via re-render.

## 7. Open questions for the human

1. Fail direction when a target operand cannot be normalized (deny vs allow)?
2. Accept the symlink-intermediate residual (F7) as ALLOW, or fund filesystem resolution?
3. Is any spawn increase acceptable against the 126 ms median (F4)?
4. Helper placement: lib.sh (generic) vs template-inline?
5. Sequencing against the proposed L-20..L-25 rm-hardening slice — both edit the guard
   templates (coordination note in the simplification plan, section 2)?
6. Rollout: authorize re-rendering this repo's dogfood `.vibe/` once the template lands
   (project-owned files; audit-doc slice-8 rollout note)?

## 8. What this analysis does not answer

- No prototype has been built or measured; the bypass/over-denial trade-off space is
  exactly what the plan's Phase 0 probe matrix exists to measure (slice-8 process:
  57-vector prototype matrix, ~150 probes per review round).
- Symlink behavior (F7) is unmeasured on this host.
- Debian/glibc behavior is unmeasured — standing gate carried from ADR-007's consequences
  (ReDoS probe on glibc engines before relying on any widened anchor).
