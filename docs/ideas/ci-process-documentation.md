# Idea: fully document the CI process in one place

> **Status: idea (2026-12-27, on `dev`).** Not yet promoted to a plan. The CI process is real
> and green since the v1.0.0 release, but its rationale is scattered across three places; this
> idea proposes a single canonical doc.

## Problem

The CI process currently lives in three places, none of which is authoritative on its own:

| Where | What it holds |
|---|---|
| `.github/workflows/ci.yml` (inline comments) | Why `windows-latest`, why the `ci-run` branch step exists, why the Git bin dirs go on PATH |
| `docs/plans/go-public/plan.md` §6 (CI hardening log) | The 2026-12-27 debugging history: 7 Windows-isms on the first ubuntu run, detached-HEAD artifacts, the `RUNNER~1` 8.3 short-name finding, the final 180/0 + 57/0 state |
| `docs/troubleshooting.md` | The local Windows/Git Bash PATH requirement for running the suite outside CI |

A new contributor (or a fresh session) has to read all three to understand why CI looks the way it does, and §6 is explicitly marked "historical record, NOT locked rules" — so nothing currently *documents* the standing process.

## Proposal

Add `docs/ci.md` (indexed from `docs/README.md`) as the single canonical description of the CI process:

1. **Workflows and triggers** — `ci.yml` on push/PR to `main`+`dev` (job `test`, the required
   status check `ci / test` on the protected `main`); `release.yml` on tag pushes `v*`
   (builds and attaches `vibe-stack-<tag>.zip` per `docs/release-package.md`).
2. **Runner choice** — `windows-latest` because the suite is developed and verified on Windows
   (Git Bash); the first ubuntu run exposed 7 Windows-isms. Linux portability is a recorded
   follow-up, not a release blocker.
3. **The two CI-specific workarounds** — Git's bin dirs on PATH (MSYS coreutils for the bash
   render engine) and the `ci-run` local branch (actions/checkout's detached HEAD breaks
   DEFAULT_BRANCH auto-derivation).
4. **What runs and the expected green state** — `pwsh -NoProfile -File test/run-tests.ps1`
   (180 passed / 0 failed) plus `bash test/vibe-config.tests.sh` (57 passed / 0 failed, zero
   skips), and the local equivalents including the Git Bash requirement.
5. **Known environment quirks** — the runner temp dir's 8.3 short name (`RUNNER~1`) and why the
   Windows-absolute write scenarios root under `graphify-out/` instead of `mktemp` (short
   reference to plan §6, which stays the historical narrative).

## Open questions

- Should `docs/ci.md` also cover local pre-push checks (the `run-fast-checks` hook's command),
  or stay strictly CI?
- When the Linux-portability follow-up happens, does the runner switch to a matrix and this
  doc becomes the matrix rationale?
