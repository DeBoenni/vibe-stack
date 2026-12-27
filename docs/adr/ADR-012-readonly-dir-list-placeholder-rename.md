# ADR-012: The protected-dir placeholder is renamed READONLY_DIR_LIST (plan D3, Task 2.3 implementation)

**Status:** Accepted (2026-12-26) — executes the human decision recorded in
[plans/guard-shell-protection](../plans/guard-shell-protection/plan.md) **D3** / section 6
answer 4 and amends [ADR-011](ADR-011-hook-based-protected-dir-enforcement.md) **D7**
(D7 named the new name and deferred the execution record here).

## Context

ADR-011 D7 re-pointed the protected-dir placeholder at the option-D file-tool hook template
while keeping the name `PROTECTED_DIR_LIST`. The planning session's human decision
(open question 4, 2026-12-26) renamed it `READONLY_DIR_LIST` — the list names read-only
dirs, not "protected" in the deny-matrix sense — with the file-tool hook as its primary
consumer. D7 explicitly deferred the execution record to this ADR.

## Decision

The rename is executed across every live site that names the placeholder (plan Task 2.3):

- render engine: the `sqsafe` validation class in `render-templates.sh` (`classof`) and its
  L-17 comment;
- `analyze-agents-md.sh` detection map (key and status reporting);
- init `SKILL.md` interview question 8 (wording now names the `Guard-File-Write` consumer)
  and the self-check step gitignoring `.vibe/guard-audit.log` (deferred review item O2);
- all three hook templates (`Guard-Shell-Command`, `Guard-Shell-Audit`, `Guard-File-Write`);
  the shell hook keeps its usage until the Phase 3 reshape removes that block;
- the rendered guard suite template and the repo test pins
  (`test/templates-01/02/04/05/06/09*`);
- `docs/template-spec.md` and `docs/runtime-environments.md`.

Historical records keep the old name deliberately: ADR-005/007/009/011, the analyses and
ideas, older plans, and the guard-shell-protection plan's own decision text. The one
current-doc measurement quoting the old name (`runtime-environments.md` known limitation
L-18, measured at HEAD `174f0bb`) credits the old name explicitly in its parenthetical.
`AGENTS.md` and `templates/agents-md.template` carry no placeholder mention (verified by
grep) — nothing to rename there.

## Consequences

- values.json / `-Values` keys, the interview answer key and the detection-map status key
  are all `READONLY_DIR_LIST` now. A stale `PROTECTED_DIR_LIST` key in a pre-rename values
  file is parsed but never substituted (the engine aborts only on unresolvable *used*
  placeholders), so re-running init with an old values file silently yields an empty dir
  list via the template comment default — and an empty list is pinned valid config (no
  degenerate-list canary). Release migration guidance belonged to the plan's Phase 6
  *(superseded 2026-12-27: Task 6.1 amended — no migrations note, sole-user repo).*
- Red-green evidence for the rename: renaming only the file-write template first turned
  the option-D behavior pin red (the old values key no longer fed the template; the
  comment default rendered an empty list); the full rename plus a re-rendered dogfood
  turned the repo suite and the dogfood guard suite green.
