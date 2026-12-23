# Test Mistral Vibe and vibe-stack on a Linux distro

## Problem Statement

How might we validate — and improve — the documented Linux/macOS runtime path of vibe-stack
(bash hooks, the `render-templates.sh` engine, the guard tests) by actually running
Mistral Vibe and an initialized project on a Linux distro, instead of only reasoning about it
from a Windows machine?

## Recommended Direction

Run the full loop on a real Linux environment (VM, WSL2, or dev container with Vibe CLI):
install Vibe, run `vibe-stack-init` in a scratch project, exercise the hooks
(`bash .vibe/hooks/*.sh`), run the guard tests (`bash test/vibe-config.tests.sh`) and
the repo suite (`pwsh -NoProfile -File test/run-tests.ps1`). Record every point where reality
diverges from [docs/runtime-environments.md](../runtime-environments.md) and feed findings back
into the bash scripts, the render engine, and the docs. The goal is runtime-environment knowledge
that makes developing the vibe-stack scripts safer — not a new per-OS code path: the single
bash-variant rule from [ADR-002](../adr/ADR-002-bash-project-surface.md) stays.

## Key Assumptions to Validate

- [ ] `bash` on the target distro runs every hook and `render-templates.sh` — test: run each
      script via `bash` explicitly and shellcheck with the `bash` dialect.
- [ ] Vibe CLI on Linux runs hook commands as documented (no Git Bash involved) — test:
      init a scratch project and confirm hooks fire via `bash .vibe/hooks/...`.
- [ ] `pwsh` + the ps1 repo suite run on Linux and correctly execute the bash artifacts — test:
      `pwsh -NoProfile -File test/run-tests.ps1` green on the distro.
- [ ] `vibe-stack-init`'s prerequisite checks (`command -v bash`, git, the awk fallback when `jq`
      is absent) behave as documented on a minimal image — test: fresh container without `jq`.
- [ ] awk behavior on the target distro matches what the scripts assume (mawk is the
      Debian/Ubuntu default; see the follow-up plan's mawk findings) — test: the two-file
      `awk -f` smoke test from [plans/bash-project-surface/bash-modernization-followup](../plans/bash-project-surface/bash-modernization-followup/plan.md).

## MVP Scope

One distro (e.g. Ubuntu LTS in a VM or container), Vibe CLI installed, one scratch project
initialized with vibe-stack, hooks exercised, guard tests and repo suite run. Findings written
up under `docs/analyses/` per the knowledge-layers convention; script or doc fixes as separate
changes. In: runtime behavior, script bugs, doc drift. Out: new features, per-OS variants,
performance work.

## Not Doing (and Why)

- Not adding per-distro or per-shell script variants — ADR-002 deliberately keeps one bash
  implementation; any divergence found gets fixed in the scripts, not forked.
- Not covering Vibe Desktop on Linux in this pass — the idea targets runtime knowledge for script
  development; Desktop-on-Linux is a separate surface.
- Not benchmarking performance — this is about correctness of the runtime story, not speed.

## Open Questions

- Which distros matter most: one LTS (Ubuntu/Debian) or also Fedora/RHEL and Arch? Does WSL2
  count, or only a full distro install?
- Should findings land as `docs/analyses/<topic>/` with probe scripts, per the convention?
- Is a dev container sufficient, or do we need a full VM to also sanity-check desktop-adjacent
  behavior?
