# Plan: making vibe-stack public

> **Status: draft (2026-12-20).** This plan lives in `docs/plans/`, which is tracked and public
> like the rest of the repo (decision 2) — mark it executed once the repo is public.

## 1. Current state (verified)

- Remote `github.com/DeBoenni/vibe-stack` exists and is **private** (unauthenticated API
  returns 404). Going public = flip visibility, no new repo needed.
- Branches: `main` is a 3-file stub (`.gitignore`, `LICENSE`, `README.md`); `dev` carries the
  full stack — 171 tracked files, 46 commits, version 0.4.0 (unreleased in CHANGELOG).
- `references/` is fully gitignored (`/references/` in `.gitignore`): the prior-project-vibe export,
  vendored `agent-skills`, vendored `pstack`. Never tracked, never pushed. Working tree is
  clean; nothing else untracked.
- Secret scan over **all** history (api keys, tokens, private keys, AWS keys): clean — the only
  matches are docs *about* secret handling.
- Git author email `<author.mail>` is in commit history (one commit has an empty
  email). GitHub shows author emails on public repos unless commits use the noreply address.
- 14 tracked files mention "a prior private project" by name; `test/templates.tests.ps1` additionally bans
  a prior private project-internal terms (`iText`, `Notenzeugnis`, `ImportExcel`, `AcroForm`, `vendored-NuGet`)
  in rendered output — that list itself reveals what a prior private project does.
- `docs/ai-system-visualization-i18n.html` references `docs/graphs/` (does not exist) and
  `graphify-out/` (not gitignored — session artifacts could show up as untracked).
- Repo-side tests (`test/run-tests.ps1`, PowerShell) are the guard for the stack itself.

## 2. Branch model: what lives on main vs dev

**Model (locked 2026-12-20):** `dev` = source of truth, full working tree, **pushed publicly**;
`main` = release snapshot (merge of `dev` at release time, tagged). Everything tracked on either
branch is public after the Gate-3 scrub; the only things that never reach GitHub are the
untracked rows at the bottom.

| Path | main + dev (public) | never tracked | Why |
|---|---|---|---|
| `README.md`, `LICENSE`, `CHANGELOG.md`, `plugin.json`, `.gitignore`, `.gitattributes` | yes | | release metadata + Agent Plugins 1.0 manifest (install = clone into `~/.vibe/plugins/vibe-stack`) |
| `stack/`, `templates/`, `skills/`, `test/` | yes | | the product + its guard tests |
| `docs/` — all of it, incl. `adr/`, `plans/`, `analyses/` and this plan | yes, after the prior private project scrub (decision 2) | | documentation + historical records; README/docs links stay valid |
| `.github/` (CI workflow, issue/PR templates), `CONTRIBUTING.md`, `SECURITY.md` | yes — `SECURITY.md` + CI workflow **before public** (Gate 5); issue/PR templates + `CONTRIBUTING.md` deferred | | OSS hygiene |
| `references/` | | `/references/` gitignored | a prior private project export + upstream packs — local only, on every machine |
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
2. **Gate 1:** init/update/guard-test vibe-stack on a prior private project and other real projects; fix what
   breaks on dev.
3. **Gate 2:** release prep on dev — version bump + CHANGELOG entry (plugin.json version is
   pinned to `stack/manifest.json` by a test), `test/run-tests.ps1` green. The repo already ships
   as an Agent Plugins 1.0 package (`plugin.json` at the root; install = clone into
   `~/.vibe/plugins/vibe-stack`), so users never copy single skills around — the engine
   self-locates the stack root.
4. **Gate 3:** scrub a prior private project mentions (decided) — in the working tree **and in history**, since
   dev's full history is pushed: replace names in the 14 tracked files with "a prior private
   project", move the banned-terms list out of `test/templates.tests.ps1` (e.g. read it from a
   gitignored file), and run `git filter-repo --replace-text` over all branches so no historical
   revision keeps the old names.
5. **Gate 4:** hygiene — add `graphify-out/`, `*.log` to `.gitignore`; fix/remove the dangling
   `docs/graphs/` reference in the HTML; email strategy: set `user.email` to the GitHub noreply
   address for future commits, enable "Block command line pushes that expose my email" in
   GitHub settings; optionally rewrite history with `git filter-repo` to replace
   `<author.mail>` (cheap now at 46 commits — do it **before** the first public
   push if wanted, it is impossible-ish afterwards).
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

1. **a prior private project naming:** generalized to "a prior private project" — scrub the 14 tracked files and
   untrack the banned-terms list (Gate 3).
2. **`docs/plans/` + `docs/analyses/`:** public (changed 2026-12-20; was: dev-only) — published
   after the prior private project scrub; they are already indexed as historical records, so the links from
   `README.md` / `docs/README.md` stay valid.
3. **`dev` branch:** pushed to the public repo together with `main` (changed 2026-12-20; was:
   keep local / private mirror). Everything tracked on dev, and its whole commit history, is
   therefore public.
4. **Git email:** history rewritten to the GitHub noreply address with `git filter-repo` before
   the first public push; noreply also set for all future commits (Gate 4).
5. **First public version:** 1.0.0, released only after Gate 1 (a prior private project + other real projects
   pass init/update/guard tests on dev). 0.4.0 stays internal on dev.
6. **Gate 10 dropped (2026-12-24):** announcement is ad hoc (README badge, community posts),
   not a gate in the sequence.
7. **Gate 5 split (2026-12-24):** `SECURITY.md` + CI workflow land before the public flip;
   issue/PR templates and `CONTRIBUTING.md` wait until community engagement justifies them.
8. **Distribution = release zip (2026-12-24):** the repo tree stays as-is (`docs/`, `test/`
   included); users who want only the usable product install `vibe-stack-<version>.zip` from the
   GitHub release into `~/.vibe/plugins/vibe-stack` (see `docs/release-package.md`). Cloning the
   repo remains a valid install path.
