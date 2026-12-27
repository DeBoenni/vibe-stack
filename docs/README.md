# vibe-stack documentation

Start at the root [README.md](../README.md). This directory is the documentation of the stack
itself. Docs describe the **current state** in timeless language; the decision trail and executed
plans live under `adr/`, `plans/`, `analyses/` and are marked historical where applicable.

## Start here

| Doc | What it answers |
|---|---|
| [how-vibe-stack-works.md](how-vibe-stack-works.md) | How this repo's parts (stack/, templates/, skills/, test/, docs/) connect: the init flow, the update flow, the runtime in an initialized project |
| [ai-assistant-system.md](ai-assistant-system.md) | The system installed into a project: the five layers, the four building blocks of `.vibe/`, delegation model, guard principle |
| [ai-system-visualization-i18n.html](visualization/ai-system-visualization-i18n.html) | Interactive visualization of the same system (self-contained HTML, EN/DE + dark mode; open in a browser) |
| [vibe-stack-init-workflow.html](visualization/vibe-stack-init-workflow.html) + [vibe-stack-update-workflow.html](visualization/vibe-stack-update-workflow.html) | Interactive workflow diagrams of the two meta skills: the init flow (incl. adopt mode) and the manifest-diff update flow (self-contained archify HTML; open in a browser) |

## Conventions

| Doc | What it answers |
|---|---|
| [knowledge-layers-convention.md](knowledge-layers-convention.md) | The five knowledge layers, the two graph lifetimes, the load order per task, the canonical artifact map (which skill writes which file where) |
| [template-spec.md](template-spec.md) | The `{{PLACEHOLDER}}` engine, every template, and the quality criteria templates must meet |
| [runtime-environments.md](runtime-environments.md) | Where vibe-stack runs (Windows/Linux/macOS/CI), the project-surface vs. repo-surface script-language rule, prerequisites, hook-writing rules |

## Usage

| Doc | What it answers |
|---|---|
| [usage-examples.md](usage-examples.md) | The 8 scenarios: verify the repo, render a preview, smoke-test a hook, init/update a project in Vibe, skills, personas, hooks, knowledge flow |
| [personas.md](personas.md) | The six personas in `templates/personas/`: report-only vs. write permissions, model pins, spawn contract |
| [skills-overview.md](skills-overview.md) | Grouped catalog of the 71 process skills in `stack/skills/` |
| [troubleshooting.md](troubleshooting.md) | Known failure modes and what to do: hooks fail open without Git Bash, unresolved placeholders abort init, guard tests in plain exports |
| [release-package.md](release-package.md) | How users install the minimal product: the release-zip whitelist, install paths, manual build command, and the CI workflow that attaches the zip to each release |

## Decisions (ADR)

| Doc | Decision |
|---|---|
| [adr/ADR-001-runtime-environments-and-script-language.md](adr/ADR-001-runtime-environments-and-script-language.md) | Not Windows-only; two-surface rule, repo surface = PowerShell 7 (Accepted; its project-surface language choice is superseded by ADR-002) |
| [adr/ADR-002-bash-project-surface.md](adr/ADR-002-bash-project-surface.md) | Project surface = bash (`#!/usr/bin/env bash`, `bash .vibe/hooks/<Name>.sh`), repo surface stays PowerShell 7; minor 0.4.0 → 0.5.0, no migration needed (Accepted) |
| [adr/ADR-003-keep-awk-batch-dont-rewrite.md](adr/ADR-003-keep-awk-batch-dont-rewrite.md) | Template renderer stays in awk — batch into one process instead of rewriting in pure bash; same spawn elimination, zero semantic-drift risk, proven by golden diff (Superseded by the jq-only render engine plan; D4 golden-diff gate carries over as the acceptance method) |
| [adr/ADR-004-lf-eol-pin-and-manifest-hashing.md](adr/ADR-004-lf-eol-pin-and-manifest-hashing.md) | Canonical sources pinned to LF (`.gitattributes` eol=lf); manifest hashes LF-normalized bytes; render output built from CR-stripped lines — remediates H-3/H-4/L-4, fix slice 1 (Accepted) |
| [adr/ADR-005-render-time-value-validation.md](adr/ADR-005-render-time-value-validation.md) | Render-time validation of values.json (per-placeholder classes, chaining ban, heredoc-delimiter rules) + `:sq`/`:toml` substitution markers — remediates H-1, fix slice 3 (Accepted) |
| [adr/ADR-006-deny-matrix-semantics.md](adr/ADR-006-deny-matrix-semantics.md) | Deny matrices see through empty quote concatenations and git global options; staged files listed NUL-separated; evasion classes documented as the residual boundary — remediates M-1/M-2, fix slice 4 (Accepted) |
| [adr/ADR-007-protected-dir-write-targets.md](adr/ADR-007-protected-dir-write-targets.md) | Protected-dir rules match the write target per verb class (cp/copy last operand, mv/delete verbs any operand, echo redirection target) — reads from a protected dir ALLOW; remediates the slice-1 false-positive residual, fix slice 8 (Accepted; superseded in part by the Phase 3 reshape, ADR-011 D2 — the shell-side rules were removed, protected-dir writes are now enforced by the Guard-File-Write file-tool hook) |
| [adr/ADR-008-jq-required-bash-floor.md](adr/ADR-008-jq-required-bash-floor.md) | jq required + bash >= 5.2 floor for the project surface; awk JSON fallback deleted, one hook-side JSON implementation; runtime without jq warns once and fails open; supersedes ADR-002 D5's jq-optional invariant (Accepted) |
| [adr/ADR-009-protected-dir-enforcement-in-harness-config.md](adr/ADR-009-protected-dir-enforcement-in-harness-config.md) | Protected dirs are enforced by harness configuration (file-tool `denylist` scoped to writes, `sandbox.filesystem` `read` rules), not by the deny matrix: no path matching, a rule-admission test, asymmetric hook failure modes, no enforcement claim before measurement; amends ADR-007 D3 and ADR-006 D4; D1 superseded by ADR-011 (Accepted) |
| [adr/ADR-010-engine-awk-files-and-batched-parse.md](adr/ADR-010-engine-awk-files-and-batched-parse.md) | Engine awk programs shipped as real files + batched parse driver and manifest spawns (Superseded by the jq-only render engine plan — awk files deleted, replaced by `scripts/jq/hashjoin.jq` and in-process bash) |
| [adr/ADR-011-hook-based-protected-dir-enforcement.md](adr/ADR-011-hook-based-protected-dir-enforcement.md) | Protected-dir enforcement led by a file-tool pre_tool hook (path identity from `tool_input.file_path`, fail toward ALLOW on un-normalizable input); shell guard keeps command-shaped catastrophic rules only; conservative shell rule as gated experiment (D3 — revoked by ADR-014); log-only audit hook as instrument; perf budget as constraint; amends ADR-009 D1 (Accepted 2026-12-26) |
| [adr/ADR-012-readonly-dir-list-placeholder-rename.md](adr/ADR-012-readonly-dir-list-placeholder-rename.md) | The protected-dir placeholder is renamed `READONLY_DIR_LIST` and re-pointed at the file-tool hook (plan D3 / Task 2.3 execution record; amends ADR-011 D7; historical records keep the old name) (Accepted 2026-12-26) |
| [adr/ADR-013-run-fast-checks-once-per-turn.md](adr/ADR-013-run-fast-checks-once-per-turn.md) | run-fast-checks fires once per main-agent turn (`post_agent` match `main`) instead of after every edit (per-edit bursts spawned one full check per edit at once, ~1.9 s per run on a clean tree in the dogfood); `post_tool` per-edit alternative offered via a commented block (path filter + 60 s debounce); emission split deny/warn, watchdog cap, clean-tree skip, seconds budget (plan Phase 5 D10; mirrors dogfood commit c208825) (Accepted 2026-12-26) |
| [adr/ADR-014-option-e-shell-rule-removed.md](adr/ADR-014-option-e-shell-rule-removed.md) | The option E prove-it-or-allow shell rule is removed (commit 4184a17): 10+ patch rounds after admission added parser fragments and two quadratic perf bugs while the FN residual list grew; bash write-target analysis is undecidable and industry evidence (GuardFall 2026) points to OS sandboxing as the only real boundary. Shell-write protection rests on Guard-File-Write + Guard-Shell-Audit + documented residual + a measured sandbox backend; revokes ADR-011 D3, restores D2 to full effect (Accepted 2026-12-27) |

## Ideas (not yet promoted to a plan)

| Doc | Idea |
|---|---|
| [ideas/guard-shell-hook-reshape.md](ideas/guard-shell-hook-reshape.md) | Original idea for reshaping Guard-Shell-Command — promoted in part 2026-12-26 into [plans/guard-shell-protection/plan.md](plans/guard-shell-protection/plan.md) (its artefact numbers were measured on the abandoned branch; the plan re-baselines on mainline); kept for the decision trail |
| [ideas/jq-only-render-engine.md](ideas/jq-only-render-engine.md) | Original idea for the jq-only render engine — promoted into [plans/jq-only-render-engine/plan.md](plans/jq-only-render-engine/plan.md) (historical record, merged via PR #1, released in 0.7.0); kept for the decision trail |
| [ideas/vibe-project-config-render.md](ideas/vibe-project-config-render.md) | Render a project-owned `.vibe/config.toml` — re-scoped 2026-12-26: file-tool enforcement moved to the option-D hook (ADR-011); this idea now covers the sandbox trial + `sandbox.filesystem` rules (only path to shell-write enforcement) and optional defense-in-depth denylists |
| [ideas/known-issues-register.md](ideas/known-issues-register.md) | A known-issues register (`docs/known-issues.md`): one overview table of open bugs + security findings (class / severity / area / status) with per-entry details, reviewed in fresh sessions — for this repo now, as a rendered template in every project when promoted |
| [ideas/manifest-refresh-automation.md](ideas/manifest-refresh-automation.md) | Standing manifest refresh + committed dogfood render inputs: `.vibe/manifest.json` has no maintaining tool between init/update runs (hashes go stale, update mis-reports) and the dogfood re-render map/values live in ephemeral /tmp (project values had to be reconstructed from the rendered hook on 2026-12-27; CP3 F1/F2 were the same class) — propose a refresh tool with a documented trigger, tracked render inputs + one-command render script, and a manifest-freshness guard pin |
| [ideas/ci-process-documentation.md](ideas/ci-process-documentation.md) | Fully document the CI process in one canonical `docs/ci.md`: today the rationale is scattered across `ci.yml` comments, the go-public plan §6 hardening log, and `troubleshooting.md` — propose a single doc covering workflows/triggers, the `windows-latest` choice, the `ci-run` branch + PATH workarounds, expected green state (180/0 pwsh, 57/0 guard tests), and the `RUNNER~1` short-name quirk |

## Plans (active)

| Doc | What it is |
|---|---|
| [plans/go-public/plan.md](plans/go-public/plan.md) | Making the repo public — branch model, gates, decisions, CI hardening log — IN EXECUTION (gates 0–5 done, PR #3 merged 2026-12-27; release/tag + package, GitHub settings, visibility flip pending; the plan marks itself executed once the repo is public) |

## Historical records

| Doc | What it is |
|---|---|
| [plans/pstack-adoption/plan.md](plans/pstack-adoption/plan.md) | pstack adoption plan + answered questions — executed in v0.3.0 |
| [plans/pstack-adoption/comparison.md](plans/pstack-adoption/comparison.md) | pstack vs. vibe-stack research — point-in-time against v0.2.0 |
| [plans/pstack-adoption/porting-checklist.md](plans/pstack-adoption/porting-checklist.md) | Per-file de-Cursoring checklist used during the adoption |
| [plans/pstack-adoption/adoption-map.md](plans/pstack-adoption/adoption-map.md) | Provenance: which upstream file (prior private project 0.2.0, pstack 0.3.0) went where, in which mode |
| [analyses/vibe-stack-skills-audit.md](analyses/vibe-stack-skills-audit.md) | Audit of the adopted skills (findings F1–F6) — executed in v0.2.0; its artifact-map decision lives on in the knowledge-layers convention |
| [analyses/bash-project-surface-audit-walkthrough.md](analyses/bash-project-surface-audit-walkthrough.md) | Plain-language walkthrough of the bash-surface audit: what broke, why it mattered, the fixes, and which test guards each — companion to the audit record |
| [plans/bash-project-surface/plan.md](plans/bash-project-surface/plan.md) | POSIX sh → bash project-surface switch — executed on `feat/bash-project-surface` for v0.5.0 (decision: ADR-002) |
| [analyses/root-aware-target-resolution.md](analyses/root-aware-target-resolution.md) + [vectors](analyses/root-aware-target-resolution-vectors.tsv) | Execution record of the repo-root-aware protected-dir branch: measurements, five review rounds, ported phase records — implemented, reviewed, then abandoned unmerged 2026-12-25 (decision: ADR-009; superseded) |
| [plans/bash-project-surface/root-aware-target-resolution/plan.md](plans/bash-project-surface/root-aware-target-resolution/plan.md) | Root-aware protected-dir target resolution — superseded 2026-12-25 before execution was accepted; kept for the decision trail (see the execution record above) |
| [plans/guard-shell-protection/plan.md](plans/guard-shell-protection/plan.md) + [optionE-probe-matrix.tsv](plans/guard-shell-protection/optionE-probe-matrix.tsv) | Hook-based protected-dir enforcement (options D/E/G) + guard-shell reshape + once-per-turn fast checks — EXECUTED 2026-12-27, merged via PR #2, released in 0.7.0; Phase 4 (option E) reversed per ADR-014 (commit 4184a17) |
| [plans/guard-shell-protection/archify-hooks-before/hooks-before.html](plans/guard-shell-protection/archify-hooks-before/hooks-before.html) + [archify-hooks-target](plans/guard-shell-protection/archify-hooks-target/hooks-target.html) + [archify-hooks-current](plans/guard-shell-protection/archify-hooks-current/hooks-current.html) | Archify workflow diagrams (hook pipeline before / target end state / current post-ADR-014) — automated gates passed, not visually reviewed |
| [plans/jq-only-render-engine/plan.md](plans/jq-only-render-engine/plan.md) + [hardening-and-cleanup-plan.md](plans/jq-only-render-engine/hardening-and-cleanup-plan.md) | jq-only render engine (awk eliminated from render engine + analyzer) + hardening/cleanup follow-ups — IMPLEMENTED on `feat/jq-only-render-engine-v2`, merged via PR #1, released in 0.7.0; review rounds 1–5 |
| [plans/test-suite-performance/plan.md](plans/test-suite-performance/plan.md) + [suite-parallelism/](plans/test-suite-performance/suite-parallelism/) | Test-suite speedup 326 s → 33 s (10x) — executed 2026-12-21 on `feat/bash-project-surface` (commits 6ba1082, 0fbd7ee); round 2 (suite-parallelism/, phases 0–3 landed 2026-12-24/25, phase 4 not implemented) with phase timing measurements |

The repo's own release history is in [CHANGELOG.md](../CHANGELOG.md); for initialized projects,
the `migrations` array in `stack/manifest.json` is the changelog (`vibe-stack-update` prints the
notes newer than the project's recorded `stack.version`).
