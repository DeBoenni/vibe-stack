# ADR-009: Protected-dir enforcement moves to harness config; the deny matrix stops matching paths

**Status:** Accepted (2026-12-25). Human decision taken in the design session of 2026-12-25; the
measurements behind it are recorded in
[analyses/root-aware-target-resolution.md](../analyses/root-aware-target-resolution.md) (execution
record, superseded) and
[analyses/protected-dir-root-aware-matching.md](../analyses/protected-dir-root-aware-matching.md)
(baseline).

**Amends:** [ADR-007](ADR-007-protected-dir-write-targets.md) D3 — its direction ("closing it
properly needs repo-root-aware matching — a larger change, not funded here") was funded on
2026-12-24, built, reviewed five times and abandoned unmerged on 2026-12-25; the protected-dir
residual is now accepted as-is rather than pursued by matching. [ADR-006](ADR-006-deny-matrix-semantics.md)
D4 — adds the rule-admission test (D2) and the asymmetric failure-mode decision (D3) to the
documented boundary.

**Related:** [ADR-005](ADR-005-render-time-value-validation.md) (the placeholder validation classes
that lose `PROTECTED_DIR_LIST`), [ADR-008](ADR-008-jq-required-bash-floor.md) (jq required and the
fail-open contract this ADR keeps for the shell guard only).

## Context

ADR-007 D3 accepted one over-denial: a write into a directory that merely *shares a name* with a
protected directory (`.vibe/references/`, `skills/*/references/`) was denied, and so was a write
outside the project. The residual was accepted because closing it "needs repo-root-aware
matching". In this repo the residual was not theoretical — it blocked the 0.6.0 dogfood re-render
and legitimately denied a `cp` into `.vibe/references/`.

That work was funded, executed and reviewed (branch `feat/root-aware-target-resolution`,
2026-12-24..25): resolve-then-compare with one batched `realpath -m` per hook run, a builtin
`/proc/mounts` convergence, and the legacy textual shape kept as fallback. It fixed the complaint —
deeper same-named writes ALLOW in every verb class — and tightened two gaps (bare-dir targets and
symlink spellings now DENY). It was then abandoned unmerged, for reasons that are the substance of
this decision:

1. **The premise is expensive.** Deciding "where will this write land" from a command string means
   modelling the shell: quoting, expansions, `cd`, the host's path namespace. Five review rounds did
   not converge. An independent re-audit found three spelling families the 108-vector matrix never
   contained and that the *pre-fix* hook had DENIED: path-qualified verbs (`/bin/cp`), a `cd` before
   a `../`-relative target, and Windows 8.3 / `\\?\` spellings — each with the write executed to
   prove it lands. It also found a configured dir the helper silently left unprotected, an under-cap
   DoS regression (7.5× on 251 repeated verb words), and the entire fallback contract untested.
2. **Two shapes cannot stay equal.** The fix's guarantees existed only on the helper path; every
   fallback trigger (older `lib.sh`, `realpath` missing or failing, degenerate dir list, `$` or
   backtick, over 256 words) reverted to a shape that lacked them. A downgrade trigger is therefore
   a silent regression of the feature, not a graceful degradation.
3. **Over-denial is the risk that matters.** A guard that blocks legitimate work teaches agents to
   spell around it — observed in that branch itself, whose probe commands had to be moved into
   script files because the session's own guard denied the probe text. A guard that is worked
   around has lost its value, whatever its rule text says.
4. **The harness can do it, and by path identity rather than spelling.** Verified on the installed
   Vibe: `[tools.*].denylist` denies file tools before any allowlist; `sandbox.filesystem` takes
   `read` / `read-write` / `blocked` per path, layered deepest-wins, and resolves symlinks and
   worktree pointers; `strict = true` escalates a hook's *failure* to a deny. Vibe's own
   smart-approve protected-paths module reaches the same conclusion about its own heuristic: "not a
   boundary … only an OS sandbox can make that a guarantee" — and it models literal `cd`/`pushd`,
   which the abandoned helper did not.

## Decision

**D1 — No path matching in the deny matrix.** The guard-shell hook stops deciding which directory a
write lands in. The protected-dir helper and its legacy ERE fallback are removed, and
`PROTECTED_DIR_LIST` is retired from the template surface in the same release. A project's
protected directories are expressed as harness configuration instead:

- file tools: `[tools.write_file].denylist` and `[tools.edit].denylist` entries — **scoped to the
  write tools only**, never a global denylist, because a global one would also deny *reading* the
  vendored content, which ADR-007 deliberately preserved;
- shell writes: `sandbox.filesystem.rules = { "<dir>" = "read" }` with `default = "read-write"`,
  i.e. readable, not writable.

**D2 — Rule-admission test for the deny matrix.** A rule may enter the matrix only if it is
command-shaped, rare, and cannot fire on legitimate work by accident. Corollaries: no path
resolution, no dependency on host state (`realpath`, `/proc/mounts`, the working directory), and one
enforcement shape — no second, weaker fallback that carries different guarantees.

**D3 — Asymmetric failure modes.** `guard-shell-command` keeps the fail-open contract with a loud
warning: a broken shell guard must not block all work, and its remaining rules are catastrophic but
rare. `guard-git-commit-push` may adopt `strict = true` after a measured trial, because a broken
commit guard silently admits forbidden files and commits are deliberate and infrequent. Gate: both
hooks currently exit 0 on their failure paths, so a `strict` flag alone changes nothing — those
exits must return non-zero first.

**D4 — Read-only *content* risk is accepted.** Drift in gitignored or untracked trees (this repo's
`references/`) is the project's responsibility: re-fetch, pin, back up. No in-band verification is
built now.

**D5 — No artifact claims enforcement before it is measured.** The sandbox trial decides what the
docs may say, per operating system. Until its gate passes, no ADR, README, AGENTS.md or hook comment
may state that protected directories are enforced.

## Alternatives considered

- **Ship the root-aware resolution.** Built, measured, reviewed, abandoned — see Context and the
  execution record. The decisive point is not one missed vector but the cost of the premise: it
  requires modelling the shell, and its guarantees evaporate on every fallback path.
- **Keep the textual rule unchanged.** Rejected: it is the friction that started this work — it
  denies this repo's own rendered `.vibe/references/`, and it denies out-of-project paths.
- **Keep a smaller, fail-closed textual rule as a safety net.** Rejected. It would be the same
  over-denial dynamic in the layer that already failed: a rule that fires on legitimate work gets
  worked around, and a coarse rule fires more often, not less.
- **Lexer-grade command parsing.** Rejected earlier and again here, per ADR-006 D4: it is a product
  decision of its own, and it is what "repo-root-aware" implicitly asked for.
- **Rename the collision away** (`references/` → a unique name). Insufficient: it fixes only the
  collision vibe-stack creates itself, not the protected directories other projects configure.
- **Vendor lockfile plus a verify step** for gitignored trees. Not built; the risk is accepted
  instead (D4), and the harness recommendation is the same either way.

## Consequences

- **The hook gets smaller and single-shaped.** The guard-shell template loses its 56-line
  protected-dir block (223 → ~165 lines); `stack/hooks/lib.sh` loses the helper, the `_vibe_pd_*`
  internals, the `regex_escape -v` nameref form (no other caller), the 256-word cap, the `$`/backtick
  routing and the `declare -F` dual-shape contract (658 → ~210 lines); a hook run drops back to one
  spawn (jq).
- **Coverage drops before it rises.** Where the sandbox is unavailable or disabled — today's default,
  and no local enforcement backend was found in the installed build — shell writes into a protected
  directory are unguarded. That is deliberate: the alternative was a rule that over-denies. The
  protected concept survives only as configuration, and only for file tools until the sandbox is on.
- **Projects need both halves.** The rendered hook is project-owned and never overwritten, so a
  project keeps its textual rule until it re-renders; and it must add its own `.vibe/config.toml`.
  The release therefore needs a `migrations` note and a version bump — "merged" is not "deployed".
- **Removing `PROTECTED_DIR_LIST` ripples** through: the hook template and its placeholder default,
  the render validation classes (ADR-005), the init interview question, `analyze-agents-md.sh`'s
  detection map, the rendered guard suite's protected-dir section and its degenerate canary, the
  empty-value pins, `template-spec.md`, `runtime-environments.md`, `AGENTS.md` and the
  placeholder-parity test. It is a multi-file cut, not a deletion.
- **The residual set changes shape.** The over-denial classes disappear with the rule; so do the
  under-denials the textual rule happened to catch (path-qualified verbs, `cd`-relative writes —
  measured: DENY under the textual rule, ALLOW under the abandoned helper), unless the sandbox
  covers them. Both directions are honest consequences of removing the rule.
- **Sequencing frees up.** The abandoned plan's D6 gated the L-20..L-25 `rm`-hardening slice behind
  this work. It is unblocked, and it is now the highest-value remaining work on the hook: the
  catastrophic-command rules are what the guard is actually good at.
