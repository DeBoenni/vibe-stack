# Plan: making vibe-stack public

> **Status: draft (2026-12-20; state re-verified 2026-12-24 on `dev` @ e5a9bf6).** This plan lives
> in `docs/plans/`, which is tracked and public
> like the rest of the repo (decision 2) — mark it executed once the repo is public.

## 1. Current state (verified 2026-12-24, on `dev` @ e5a9bf6)

- Remote `github.com/DeBoenni/vibe-stack` exists and is still **private** (unauthenticated API
  returns 404). Going public = flip visibility, no new repo needed.
- Branches: `main` is still a 3-file stub (`.gitignore`, `LICENSE`, `README.md`); `dev` carries
  the full stack — 392 tracked files, 240 commits, in sync with `origin/dev`. **No tags exist
  yet** — no release was ever tagged.
- Version 0.7.0 is the current release (`plugin.json` and `stack/manifest.json` agree; the
  CHANGELOG "Unreleased" section is empty). The first public version is still planned as 1.0.0
  (decision 5).
- `references/` and `floorplan/` are fully ignored via their own nested `.gitignore` (`*` inside
  the dir); the root `.gitignore` now also covers `/graphify-out/`, `*.log`, `/.audit/`, `/out/`
  and data/secret file classes. Working tree is clean; nothing untracked outside ignored dirs.
- Secret scan over **all** history re-run 2026-12-24 (AWS keys, private keys, `ghp_` tokens,
  Slack tokens, `sk-` keys): clean — no matches.
- Git author emails: **all 240 commits already use GitHub noreply addresses** (238
  `DeBoenni@users.noreply.github.com`, 2 of the ID-based form); no empty emails. The Gate 4
  history rewrite is therefore moot — only the GitHub "Block command line pushes that expose my
  email" setting and `user.email` for future commits remain.
- 17 tracked files mentioned the prior private project by name (14 at draft time); the scrub
  (Gate 3) is **done** in the working tree and in history (filter-repo; verified 2026-12-27:
  zero matches in all blobs and commit messages). The project-specific-content guard test and
  its banned-terms list were **removed by owner decision 2026-12-27** (decision 9); the banned
  terms themselves remain in 4 historical commits (accepted residual).
- `docs/visualization/ai-system-visualization-i18n.html` still references `docs/graphs/` (does not
  exist; 5 mentions) and `graphify-out/` (now gitignored; 4 mentions).
- `docs/` additionally contains `release-package.md` (release-zip distribution, decision 8),
  `ideas/` and `visualization/`.
- Repo-side tests: `test/run-tests.ps1` (pwsh 7+, dependency-free runner over the
  `test/*.tests.ps1` group files) plus `bash test/vibe-config.tests.sh` (15 guard tests, currently
  passing).

## 2. Branch model: what lives on main vs dev

**Model (locked 2026-12-20):** `dev` = source of truth, full working tree, **pushed publicly**;
`main` = release snapshot (merge of `dev` at release time, tagged). Everything tracked on either
branch is public after the Gate-3 scrub; the only things that never reach GitHub are the
untracked rows at the bottom.

| Path | main + dev (public) | never tracked | Why |
|---|---|---|---|
| `README.md`, `LICENSE`, `CHANGELOG.md`, `plugin.json`, `.gitignore`, `.gitattributes` | yes | | release metadata + Agent Plugins 1.0 manifest (install = clone into `~/.vibe/plugins/vibe-stack`) |
| `stack/`, `templates/`, `skills/`, `test/` | yes | | the product + its guard tests |
| `docs/` — all of it, incl. `adr/`, `plans/`, `analyses/` and this plan | yes, after the name scrub (decision 2) | | documentation + historical records; README/docs links stay valid |
| `.github/` (CI workflow, issue/PR templates), `CONTRIBUTING.md`, `SECURITY.md` | yes — `SECURITY.md` + CI workflow **before public** (Gate 5); issue/PR templates + `CONTRIBUTING.md` deferred | | OSS hygiene |
| `references/` | | `/references/` gitignored | prior-project export + upstream packs — local only, on every machine |
| `graphify-out/`, `*.log`, scratch | | **add to `.gitignore`** | session artifacts |

**Release mechanics:**

```sh
git checkout main
git merge --no-ff dev
git tag -a vX.Y.Z
git push origin main dev --tags
```

**Push policy:** push `main` + `dev` + tags. A public repo exposes every pushed branch and its
entire history — which is why Gate 3 scrubs the history (filter-repo), not just the working
tree, and why Gate 4 rewrites author emails before the first public push.

## 3. Sequence (gates)

1. **Gate 0 (now):** dummy-project tests green on dev.
2. **Gate 1:** init/update/guard-test vibe-stack on the prior private project and other real projects; fix what
   breaks on dev. **Passed 2026-12-27** — v1.0.0 verified in a working project, including init adopt mode.
3. **Gate 2:** release prep on dev — version bump + CHANGELOG entry (plugin.json version is
   pinned to `stack/manifest.json` by a test), `test/run-tests.ps1` green. The repo already ships
   as an Agent Plugins 1.0 package (`plugin.json` at the root; install = clone into
   `~/.vibe/plugins/vibe-stack`), so users never copy single skills around — the engine
   self-locates the stack root.
4. **Gate 3:** scrub prior-project name mentions (decided) — in the working tree **and in history**, since
   dev's full history is pushed: replace names in the 17 tracked files with "a prior private
   project", move the banned-terms list out of `test/templates-11-default-render.tests.ps1` (e.g.
   read it from a gitignored file), and run `git filter-repo --replace-text` over all branches so
   no historical revision keeps the old names.
5. **Gate 4:** hygiene — fix/remove the dangling `docs/graphs/` reference in
   `docs/visualization/ai-system-visualization-i18n.html`; set `user.email` to the GitHub noreply
   address for future commits and enable "Block command line pushes that expose my email" in
   GitHub settings. Already done (verified 2026-12-24, §1): the `.gitignore` additions
   (`graphify-out/`, `*.log`) and the email history — all 240 commits already use noreply
   addresses, so no `git filter-repo` mail rewrite is needed.
6. **Gate 5:** community files, split (decision 7): land `SECURITY.md` (private vulnerability
   reporting) and `.github/workflows/ci.yml` (ubuntu-latest + pwsh, runs `test/run-tests.ps1`)
   **before the visibility flip**; defer issue/PR templates and `CONTRIBUTING.md` until external
   contributors actually show up.
7. **Gate 6:** create the main release per §2, tag `vX.Y.Z`; attach the minimal release zip per
   `docs/release-package.md` (CI workflow once `.github/` exists per Gate 5, manual
   `git archive` before that).
8. **Gate 7:** GitHub repo settings: description + topics (vibe, mistral-vibe, agent-skills,
   ai-assistant), default branch = main, protect main (no force-push; PRs for changes if a team
   forms), enable secret scanning, push protection, Dependabot; Wiki/Discussions off unless wanted.
9. **Gate 8:** flip visibility to public (Settings → Danger Zone → Change visibility). Verify:
   unauthenticated `api.github.com/repos/DeBoenni/vibe-stack` returns 200, fresh clone works,
   `git ls-tree -r main --name-only` contains no `references/`.
10. **Gate 9:** push `main`, `dev` and all tags to the public remote (dev is public by decision 3).

## 4. Rollback

Flip visibility back to private in settings. No secrets were found in history, so nothing to
rotate. If anything sensitive was pushed by mistake: make private first, then scrub (filter-repo)
and force-push, then contact GitHub support to purge cached views.

## 5. Decisions (locked 2026-12-20)

1. **Prior-project naming:** generalized to "a prior private project" — scrub the 17 tracked files and
   untrack the banned-terms list (Gate 3; the banned-terms part is superseded by decision 9).
2. **`docs/plans/` + `docs/analyses/`:** public (changed 2026-12-20; was: dev-only) — published
   after the name scrub; they are already indexed as historical records, so the links from
   `README.md` / `docs/README.md` stay valid.
3. **`dev` branch:** pushed to the public repo together with `main` (changed 2026-12-20; was:
   keep local / private mirror). Everything tracked on dev, and its whole commit history, is
   therefore public.
4. **Git email:** all 240 commits already use the GitHub noreply address (verified 2026-12-24,
   §1) — no history rewrite needed; noreply is also set for all future commits plus GitHub's
   "block pushes that expose my email" setting (Gate 4).
5. **First public version:** 1.0.0, released only after Gate 1 (the prior private project + other real projects
   pass init/update/guard tests on dev). 0.7.0 is the current release on dev.
6. **Gate 10 dropped (2026-12-24):** announcement is ad hoc (README badge, community posts),
   not a gate in the sequence.
7. **Gate 5 split (2026-12-24):** `SECURITY.md` + CI workflow land before the public flip;
   issue/PR templates and `CONTRIBUTING.md` wait until community engagement justifies them.
8. **Distribution = release zip (2026-12-24):** the repo tree stays as-is (`docs/`, `test/`
   included); users who want only the usable product install `vibe-stack-<version>.zip` from the
   GitHub release into `~/.vibe/plugins/vibe-stack` (see `docs/release-package.md`). Cloning the
   repo remains a valid install path.
9. **Project-specific-content guard test removed (2026-12-27, owner decision):** the
   no-project-specific-content test in `test/templates-11-default-render.tests.ps1` and the
   gitignored `test/.banned-terms.txt` list are deleted; template-spec criterion 4 becomes a
   manual review criterion. Rationale: the owner considers the one-time scrub sufficient and
   accepts losing the regression guard against future project-specific residue in
   `stack/skills/` / rendered templates. Recorded so the lowered bar is visible, not silent.
10. **CI runs on windows-latest (2026-12-27):** the suite's first ubuntu run exposed 7
    Windows-isms (Start-Process `-WindowStyle`, jq-hiding simulation, detached-HEAD default
    branch, pwsh null handling) — environment issues, not regressions. Linux portability of
    the suite is a follow-up, not a release blocker. *Point-in-time record, not a standing
    rule — see §6 for the full log; the CI process may change.*

## 6. CI hardening log (2026-12-27) — historical record, NOT locked rules

What happened while getting `.github/workflows/ci.yml` green on GitHub-hosted runners.
This section records events and findings; it is **not a rule set** — the CI platform,
workflow structure and test layout may change in the future, and nothing here constrains
those changes. (Decision 10 above is likewise a point-in-time record.)

1. **First run (ubuntu-latest):** pwsh suite 174 passed / 7 failed. All 7 were Windows-isms
   in the suite, not regressions: `Start-Process -WindowStyle` (Windows-only parameter,
   unguarded in `test/runner.tests.ps1`), jq-hiding simulations (ubuntu has jq at an
   inseparable location), detached-HEAD default-branch derivation, a pwsh null-method
   error, and a parallel-speed timing margin.
2. **Platform switch to windows-latest** (decision 10) with Git's bin dirs on PATH (MSYS
   coreutils for the bash engine, per `docs/troubleshooting.md`). Fixed 4 of the 7.
3. **Remaining 3 pwsh failures — artifacts, not regressions:** the parallel-speed pin
   (fixture sleep 2500→4000ms so pwsh spawn overhead cannot eat the 2x margin; measured
   1.89x with 2500ms), the analyzer DEFAULT_BRANCH test and the L-15 null-method error
   (both caused by actions/checkout's detached HEAD; fixed with a `ci-run` branch step in
   the workflow plus a null-safe branch read in the test — the old expression reproduced
   the exact CI error in isolation, the new one yields empty).
4. **Guard tests on the fresh clone:** `references/` MISSING (the knowledge-map check only
   knew `graphify-out/` as ephemeral; fixed by adding `references/` to the ephemeral list
   plus a root `.gitignore` entry) and the Windows-absolute file-write scenarios failing
   on the runner layout.
5. **Diagnostics-driven debugging:** form-based PWD probes said "provable" while
   `normalize_path` rejected the input; replaced with functional probes (source lib.sh,
   run `normalize_path` on the exact input under the exact cwd the hook will see) that
   skip loudly with a `diag=` line. The diag revealed the root cause: **GitHub runners
   expose their temp dir via its 8.3 short name (`C:/Users/RUNNER~1/...`)**, and
   `normalize_path` rejects `~` by design (tilde-expansion protection) — the hook fails
   toward ALLOW there, as documented in lib.sh. Not a hook bug.
6. **Final fix:** the Windows-absolute scenarios now root under `repoRoot/graphify-out/`
   (gitignored, ephemeral, knowledge-map exempt, reached via the implicit drive mount
   where cygpath preserves long names — verified locally with a 28-char component)
   instead of `mktemp` under `/tmp`, whose fstab entry carries the short name. Both DENY
   scenarios then **asserted** on CI (PASS, not skip).
7. **Pinned residual:** a short-name (`~`) Windows-absolute write must ALLOW with the loud
   un-normalizable system_message — pinned host-independently (`normalize_path` is
   lexical, no stat), so the residual is tested behavior on every host.

Final state on CI: pwsh suite 180 passed / 0 failed; guard tests 57 passed / 0 failed,
zero skips — both Windows-absolute DENY scenarios assert on the runner. Local runs
assert the same scenarios (57/0).
