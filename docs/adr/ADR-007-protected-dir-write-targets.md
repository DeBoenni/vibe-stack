# ADR-007: Protected-dir rules match the write target, not any path in the command string

**Status:** Accepted (2026-12-22); the `cp -D…` residual (D3) was accepted by human
decision 2026-12-22, satisfying the code-reviewer round 4 condition

**Remediates:** the slice-1 residual "hook false positive" (guard-shell's
protected-`references/` rule denied legitimate reads and mere mentions) recorded in
[docs/analyses/bash-project-surface-audit.md](../analyses/bash-project-surface-audit.md)
(fix slice 8).

## Context

The protected-dir rule of `Guard-Shell-Command` was a single pattern per directory:

```
\<(cp|copy|move|mv|rm|del|rd|rmdir|erase|echo|set-content|out-file|tee|add-content)\>[^|;&]*\<DIR[/\\]
```

It text-matched any write-verb command whose command string contained the protected
path **anywhere** — source or target. Measured on this branch before the fix: a
legitimate read `cp skills/vibe-stack-init/references/defaults.json /tmp/probe.json`
was DENIED by the live hook ("'references' is protected…"), and so were writes to
/tmp or docs whose command string merely mentioned `references/` (echoed text,
source paths). Read-only was enforced as no-read, breaking cooperating-agent
workflows (the audit doc's slice-1 residual risks; reproduced twice in slice 1 and
again live on this branch).

## Decision

- **D1 — verb-class target rules.** One rule per verb class per protected directory,
  each matching the write **target** position only:

  | verb class | target position | pattern shape (DIR = regex-escaped dir) |
  |---|---|---|
  | `cp\|copy` | last operand of the segment; the tail anchor ignores trailing flags, redirections and comments after the target word | `\<(cp\|copy)\>[^|;&]*\<DIR[/\\][^[:space:]\|;&]*([[:space:]]+(-[^[:space:]\|;&]*\|&?[0-9]*>{1,2}&?[0-9]*[[:space:]]*[^[:space:]\|;&]*\|#.*))*[[:space:]]*([\|;&]\|$)` |
  | `cp`/`copy` (GNU cp + copy verb) | target-directory flag argument: `-t`, bundled short flags ending in `t`, `--target-directory` and its unambiguous prefixes (`--t`, `--ta`, …), plus literal `-destination` (PowerShell `cp` alias full form) | `\<(cp\|copy)\>[^|;&]*[[:space:]]+(-[a-z]*t\>\|--t[a-z-]*\|-destination)[^|;&]*\<DIR[/\\]` |
  | PowerShell copy family (`copy` alias, `Copy-Item`) | `-Destination` and its prefixes (`-D`, `-De`, `-Dest`, …, incl. bare `-D`) | `\<copy\>[^|;&]*[[:space:]]+(-d[a-z]*)[^|;&]*\<DIR[/\\]` |
  | `mv\|move`, `rm\|del\|rd\|rmdir\|erase`, `set-content\|out-file\|tee\|add-content` | any operand | `\<(…)\>[^|;&]*\<DIR[/\\]` |
  | `echo` | redirection target (`>` / `>>`) | `\<echo\>[^|;&]*>>?[[:space:]]*[^[:space:]\|;&]*\<DIR[/\\]` |

  (The pattern-shape column summarizes; `templates/hooks/Guard-Shell-Command.sh.template`
  is authoritative.)

  Rationale per class: `cp`/`copy` leave the source untouched, so a source-path
  mention is a read and must ALLOW; the last-operand rule alone misses
  target-directory flag forms, where the target is the flag argument rather than
  the last operand, so flag rules match the flag argument; the flag must be a
  whitespace-preceded standalone word so path components like `stack-init` do not
  false-match. GNU getopt_long and PowerShell accept unambiguous option prefixes,
  so the flag rules cover prefixes (`--t[a-z-]*`, `-d[a-z]*`); they are split per
  verb family because a shared `-d[a-z]*` would false-match cp's own `-d`
  (no-dereference) flag on reads (`cp -d references/y /tmp/x` must ALLOW), and B2's
  anchor is `\<copy\>` so the PowerShell `copy` alias and `Copy-Item` both match,
  while B1 keeps the `cp|copy` verb with a literal `-destination` alternative (no
  GNU cp option collides with it; this also closes the `copy -t` deny-set form).
  The measured evidence behind each decision (four review rounds, live cp/pwsh
  real-write probes) is recorded in the audit doc's slice-8 section. `mv`/
  `move` also **remove** the source, and the delete verbs touch every operand, so
  any operand mention is a write; `tee` and the PowerShell content verbs take the
  path as an operand (kept fail-closed on value mentions); `echo` writes only
  through a redirection, so an echoed mention of the path is not a write. The
  cp-class tail anchor `([|;&]|$)` makes the target the last word of its
  `;`/`&&`/`|`-bounded segment, so compounds are judged per segment; trailing
  flags (`-v`), redirections (`2>&1`, `> log`) and comments (`# …`) after the
  target word do not defeat it (round-2 widening, measured).
- **D2 — fail-open contract and ERE-only preserved.** The rules stay data lines in
  the same `$rules` string, matched by the same `re_match_i` loop; no new runtime
  dependencies, no literal newlines in patterns (patterns are stored one per line).
- **D3 — documented residuals** (ADR-006 D4 boundary; fail-closed unless noted;
  round-2 set after the security-auditor review):
  - a **same-named deeper directory** in target position still denies (e.g.
    `cp x skills/vibe-stack-init/references/y` with `references/` protected) —
    over-denial, accepted: path-start anchoring was prototyped and rejected because
    it opens an absolute-path bypass (`cp x /c/repo/references/y` would ALLOW) that
    the rule text cannot close without repo-root knowledge;
  - **cp with a target-directory flag family form** (`-t`/`-T`/
    `--target-directory`/`--no-target-directory`, incl. prefixes) still denies a
    protected path in source position (`cp -t /tmp/x references/y`) — fail-closed
    over-denial, identical to the pre-slice-8 behavior for these forms; the
    PowerShell copy family shows the same base-consistent over-denial
    (`Copy-Item -Destination /tmp/y references/x` → DENY, measured);
  - an **attached `-tDIR` form** (`cp -treferences/ /tmp/x`) ALLOWs — pre-existing
    word-boundary gap (`\<DIR` needs a non-word char before DIR; the old rule had
    the same gap, measured);
  - **multi-line command strings** ALLOW a write whose target word is followed by a
    newline — patterns are stored one per line and cannot contain a literal
    newline; on jq-present machines lib.sh truncates the decoded command at the
    first line, so the residual bites jq-absent machines only (measured on this
    host); a newline-to-`;` command pre-transform was analyzed and rejected (it
    would break the `$`-anchored rm root-delete rule);
  - **quoted `>` text** (`echo "a > references/x" > /tmp/y`) and **input redirects
    from the protected dir** (`tee /tmp/out < references/x`) still deny — over-denial;
  - a **bare dir target without trailing slash** (`cp x references`, and the flag
    form `cp -t references …`) still ALLOWs — pre-existing gap (the patterns
    require a slash after the dir name), unchanged by this slice;
  - **PowerShell `cp`-alias prefix forms** (`cp -D …`, `cp -De …` — the `cp` alias
    of Copy-Item with abbreviated `-Destination`) ALLOW — **accepted residual**
    (human decision 2026-12-22): they are real writes only via embedded
    PowerShell (they error in the guarded Git Bash), and case-insensitive matching
    cannot distinguish them from the GNU `cp -d` (no-dereference) read that slice 8
    deliberately allows — closing them would re-deny that pinned read. The old rule
    denied them textually; the acceptance is an explicit base-regression
    acceptance, recorded 2026-12-22, not a silent one. (Precision note, code-reviewer round 4: prefixes
    ending in `t`, e.g. `cp -Dest …`, accidentally DENY via B1's bundled-flag
    alternative `-[a-z]*t\>` — fail-closed and semantically correct in PowerShell,
    since those forms are writes too.)
  - **`cpi` alias forms** (`cpi -Destination …`) ALLOW — pre-existing gap (the old
    rule's verb list never included `cpi`; measured OLD=ALLOW), tracked with the
    proposed L-19 verb-coverage finding;
  - a **broken single-operand cp with a trailing redirect** (`cp references/y >
    /tmp/log`) still denies — over-denial on a command that errors anyway,
    base-consistent;
  - **echoed text containing the word `cp`** plus a protected path and a trailing
    redirect (`echo cp references/a > /tmp/b`) still denies — over-denial widened by
    the round-2 tail anchor, base-consistent (the old any-position rule denied it
    too; measured by the security-auditor round 2).

## Alternatives Considered

- **Keep the single any-position rule.** Status quo; rejected — it is the measured
  false positive this slice exists to fix.
- **Path-start anchoring** (`(^|[[:space:]]|\./)DIR[/\]`) to also stop denying
  same-named deeper directories. Rejected: any operand-start anchoring cannot
  distinguish `skills/.../references/y` from an absolute path
  `/c/.../vibe-stack/references/y`, so it trades over-denial for an absolute-path
  bypass; the fail-closed direction is preferred for a write-protection rule, and
  closing it properly needs repo-root-aware matching — a larger change, not funded
  here.
- **Deny writes by parsing the command** (shell lexer). Rejected, same reasoning as
  ADR-006: lexer-grade normalization is a separate product decision.

## Consequences

- Reads from a protected dir ALLOW; writes into it still DENY — pinned in three
  places: `defaults.json` allow samples (rendered into every project's guard suite),
  the rendered guard suite's dynamic protected-dirs section (extracts the dir list
  from the rendered hook; skips with a note when none are configured), and a
  repo-suite Test-Case rendering with `PROTECTED_DIR_LIST='references/'` (deny and
  allow vector matrices). Red-green evidence in the audit doc's slice-8 status
  section.
- Rollout note (same class as the slice-6b note): rendered hooks are project-owned
  and never overwritten — already-rendered projects keep the old over-denying rule
  until their hooks are re-rendered or hand-edited. "Merged" ≠ "deployed everywhere".
- The allow samples assume `/tmp` targets are not themselves protected; a project
  protecting a dir whose name collides with a sample path **component** (e.g. a dir
  named `tmp` collides with every `/tmp/…` path) sees those samples fail loudly —
  which correctly canaries the rule's component-matching over-breadth (pre-existing
  residual: the old any-position rule denied all `/tmp` commands for such a project
  too, measured by the security-auditor).
- Measured on Windows Git Bash (bash 5.3.20, gawk 5.4.2, jq absent); the patterns are
  plain ERE, no jq path involved.
- **Follow-up for the Debian verification session (glibc):** the widened cp tail
  anchor has nested-quantifier ambiguity (the redirect alternative's trailing
  `[[:space:]]*[^[:space:]]*` overlaps the next iteration's `[[:space:]]+ALT`), so a
  classic backtracking engine (glibc) may blow up exponentially on adversarial
  input. Measured flat (~constant) on MSYS2 bash 5.3 (newlib) by both the
  security-auditor and the code-reviewer (timing to n=200/300); the glibc behavior
  is unverified — run the same ReDoS probe on Debian before relying on the anchor
  there.
