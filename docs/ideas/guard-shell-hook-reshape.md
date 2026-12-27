# Idea: reshape the guard-shell hook after protected dirs leave it

> **Status: promoted in part — superseded by
> [plans/guard-shell-protection/plan.md](../plans/guard-shell-protection/plan.md) (2026-12-26)
> and [ADR-011](../adr/ADR-011-hook-based-protected-dir-enforcement.md).** The reshape of the
> shell hook (command-shaped catastrophic rules only) is adopted as Phase 3 of that plan,
> re-baselined on mainline. Protected-dir enforcement itself moves to a file-tool pre_tool
> hook (option D) as the primary mechanism, with a conservative prove-it-or-allow shell rule
> as a gated experiment (option E) and a log-only audit hook (option G) — not to harness
> config alone as this idea assumed. **Update 2026-12-27: option E was removed again
> ([ADR-014](../adr/ADR-014-option-e-shell-rule-removed.md), commit `4184a17`)** — this
> idea's target shape (the table below) is the final state; the shell guard carries
> command-shaped catastrophic rules only. **Correction:** the artefact table below was measured on
> the abandoned branch and does not match mainline (template 127 lines, lib.sh 177 lines,
> already jq-only, single textual shape); the plan carries the corrected numbers and the
> shrunk multi-file cut (`PROTECTED_DIR_LIST` is re-pointed, not retired). The record below
> is the original idea, kept for the decision trail.
> Decision record: [ADR-009](../adr/ADR-009-protected-dir-enforcement-in-harness-config.md)
> (amended by ADR-011).
> Evidence: [analyses/root-aware-target-resolution.md](../analyses/root-aware-target-resolution.md).
> Companion idea: [vibe-project-config-render.md](vibe-project-config-render.md) (re-scoped).

## Target shape

`Guard-Shell-Command.sh` keeps the rules that are command-shaped, rare and unable to fire on
legitimate work by accident (ADR-009 D2):

| Rule | Why it stays |
|---|---|
| `eval` / `Invoke-Expression` / `iex` | input data is never evaluated as code |
| `rm` of the working-tree root, `--no-preserve-root` | catastrophic and unambiguous |
| force-push (`git … push … --force`, `-f`, with `GIT_GLOBAL_OPTS` seen through) | the PR-only merge policy |
| `{{FORBIDDEN_COMMAND_RULES}}` | the project's own additions, same admission test |

Everything that decides *where a path lands* leaves the hook: the protected-dir helper, its legacy
ERE fallback, the `declare -F` dual-shape contract, the `$`/backtick routing, the 256-word cap and
the batched `realpath` spawn.

## What that removes (measured on the abandoned branch)

| Artefact | Before | After |
|---|---|---|
| `templates/hooks/Guard-Shell-Command.sh.template` | 223 lines | ~165 (the 56-line protected-dir block goes) |
| `stack/hooks/lib.sh` | 658 lines | ~210: `json_load`, `emit_*`, `re_match*`, `normalize_cmd`, `regex_escape`, `GIT_GLOBAL_OPTS` |
| Spawns per hook run | jq + `realpath` | jq only |
| Enforcement shapes | helper **and** legacy ERE | one |

Also removable with the helper, because nothing else calls it: the `regex_escape -v` nameref form
(the remaining callers use the printing form). `stack/` changes, so the manifest is regenerated.

## Failure mode

Keep fail-open for this hook (ADR-009 D3) and keep it loud — a broken shell guard that blocks every
command ends the session, and the rules it protects are rare. Do **not** add a second JSON parser to
buy a closed failure; 0.6.0 deleted the awk fallback deliberately (ADR-008). The `strict = true`
experiment belongs to `guard-git-commit-push`, and only after the hooks' failure exits return
non-zero — today both `exit 0`, so the flag alone changes nothing.

## Removing `PROTECTED_DIR_LIST` is a multi-file cut

Not a deletion. Every site that must move in the same release:

- the hook template (parsing, fallback builder, degenerate-dir handling) and the placeholder default;
- the render validation classes and the placeholder-parity test (ADR-005 lists the placeholder);
- the init interview question and `analyze-agents-md.sh`'s detection map;
- the rendered guard suite's protected-dir section, its degenerate-value canary, and the empty-value
  pins;
- `docs/template-spec.md`, `docs/runtime-environments.md`, `AGENTS.md`'s hook description;
- the release: `migrations` note + version bump, because rendered hooks are project-owned and only
  change on re-render.

## Tests

Delete the root-aware pins in both suites (`test/templates.tests.ps1`, the rendered suite's Part 2b).
Add three:

1. a rendered `.vibe/config.toml` carries the sandbox rule and **only** the `write_file`/`edit`
   denylists — `read_file`/`grep` unfiltered;
2. reads from a protected dir still ALLOW through the harness path;
3. the trimmed guard still denies force-push, `rm -rf /` and `eval` — the pin that stops an
   over-eager deletion.

## Sequencing

Reshape first, then the `rm`-hardening slice (audit findings L-20..L-25: `rm --recursive --force .`,
tokens trailing a matched target, the `--` marker, `~user`, dot-globs beyond `.*`). The abandoned
plan's D6 gated that work behind the root-aware feature; it is unblocked now, and with the
protected-dir block gone the pattern list it edits is a third smaller. Apply the same admission test
and measure false positives for every widening.
