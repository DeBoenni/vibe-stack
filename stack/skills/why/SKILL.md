---
name: why
description: "Use for 'why does X work this way', 'why we picked Y', design rationale, regressions, postmortems, or data-backed thresholds. Returns a cited read on decisions and tradeoffs. Use how for runtime behavior."
---

# Why

Answer from the record, not the code. The record is the project's knowledge layers: layer-2 decision docs (`docs/adr/`, `docs/specs/`, `docs/analyses/`), the commit history (`git log`, `git blame`), and PR discussions (`gh pr view` / `gh pr diff` + comments) that introduced the target and each later change, plus other sources (issue tracker, error tracking) if the trail is thin. Cite what the authors wrote, mark your own inferences as inferences, and say what the record does not answer.
