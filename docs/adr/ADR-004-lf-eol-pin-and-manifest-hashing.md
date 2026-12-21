# ADR-004: LF EOL pin for canonical sources and LF-normalized manifest hashing

**Status:** Accepted (2026-12-21)

**Remediates:** audit findings H-3, H-4, L-4 in
[docs/analyses/bash-project-surface-audit.md](../analyses/bash-project-surface-audit.md).

## Context

The bash-project-surface audit measured three findings with one root cause — no repo-wide
EOL pin plus hashing raw working-tree bytes:

- **H-3:** `stack/manifest.json` hashed this Windows machine's CRLF working-tree bytes, so
  hash verification failed on any LF checkout (Linux/macOS, or Windows with
  `core.autocrlf=false`). Measured at fix time: manifest matched the raw CRLF worktree hash
  for 110/110 stack files and the LF blob hash for only 4/110.
- **H-4:** `render_one` appended the unstripped line and then a `\r\n` separator, so a CRLF
  template rendered `\r\r\n` into non-`.sh` targets on binary-reading awks (Linux/WSL/macOS),
  silently, exit 0. Latent on Git Bash, whose text-mode reads strip `\r`.
- **L-4:** `.gitattributes` pinned only `*.sh`; `*.template` and `stack/**` were unpinned.

Two constraints shaped the fix. First, all 320 git blobs were already `i/lf` (measured) — the
defect was in working-tree bytes and manifest hashes, not in committed content. Second, the
human-owned rendered artifacts must stay byte-identical and unmodified by this change:
`.vibe/` non-`.sh` files, `AGENTS.md`, and `CONSTRAINTS.md` match no pin line and keep their
init bytes and autocrlf behavior; `.vibe/**/*.sh` and `test/vibe-config.tests.sh` keep the
pre-existing `*.sh text eol=lf` pin.

## Decision

- **D1 — Scoped EOL pin.** `.gitattributes` pins the canonical sources to
  `text=auto eol=lf`: `stack/**`, `templates/**`, `skills/**`, `docs/**`, `test/**`, and
  the named root files (`README.md`, `CHANGELOG.md`, `plugin.json`, `LICENSE`, `.gitignore`,
  `.gitattributes`). The existing `*.sh text eol=lf` line is kept. `eol=lf` overrides
  `core.autocrlf` on checkout, so fresh clones get LF working trees on every OS.
  `text=auto` leaves future binary files untouched. Human-owned rendered artifacts are not
  matched by any line and keep their init bytes and autocrlf behavior. New top-level files
  must be added to the list.
- **D2 — LF-normalized manifest hashing.** `test/regenerate-manifest.ps1` and
  `test/manifest.tests.ps1` hash the LF-normalized bytes (CRLF → LF at byte level via a
  Latin-1 round-trip, which maps bytes 1:1 to chars). Measured: the normalized working-tree
  hash equals the git blob hash for 110/110 stack files, so verification is independent of
  the checkout's EOL state while still reflecting uncommitted edits. The manifest itself is
  written with LF endings. The two helper copies carry cross-reference comments.
  `regenerate-manifest.ps1` refuses binary files under `stack/` (NUL byte in the first 8000,
  git's `text=auto` detection rule) so the normalization never silently mis-hashes a binary.
- **D3 — `render_one` builds output from the `\r`-stripped line.** The output loop appends
  `chk` (one trailing `\r` removed) instead of `line`, then one separator per line. A CRLF
  template now renders single-`\r\n` lines on binary-reading awks; `.sh` targets stay LF
  (the `LF == 1` path is unchanged); LF templates render byte-identically to before.
- **D4 — Stale-checkout refresh procedure.** `git add --renormalize .` re-cleans the index
  (a no-op when blobs are already LF, as measured here). To refresh working-tree bytes,
  delete the pinned files and `git checkout -- <paths>`: on Git for Windows 2.56.1,
  `checkout-index -f`, `checkout -f --`, and `restore --worktree` all skip rewriting files
  whose cleaned content matches the index (measured), so only a missing file forces the
  re-checkout. Fresh clones need no refresh. The repo suite's no-`w/crlf` test
  (`test/manifest.tests.ps1`) fails loudly on a stale checkout until the refresh is run.

## Alternatives Considered

### Hash git blob content (`git show HEAD:path`) instead of normalizing working-tree bytes
- Rejected: hashes the committed state, so it goes stale for uncommitted `stack/` edits and
  fails for new untracked files; adds a git dependency to repo tooling. The experiment showed
  both approaches produce identical hashes on clean trees (110/110), so normalization was
  chosen for its workflow properties, not its hash values.

### Repo-wide `* text=auto eol=lf` including the human-owned rendered files
- Rejected: `.vibe/` non-`.sh` files, `AGENTS.md`, and `CONSTRAINTS.md` are human-owned
  rendered artifacts that must keep their init bytes and autocrlf behavior; a repo-wide pin
  would rewrite their checkout EOL on the next refresh. The scoped pin covers every canonical
  source instead.

### Normalize copied files to LF inside the render engine
- Rejected for this slice: `copy` mode's contract is byte-identical copies (guarded by
  `test/templates.tests.ps1`), and the EOL pin already makes the source bytes LF on every
  fresh checkout. Engines copies from a stale CRLF worktree remain a known residual edge,
  covered by the D4 refresh procedure.

## Consequences

- Fresh clones render and hash identically on Windows, Linux, and macOS; the H-3 blast radius
  (machine-dependent hash verification) is closed.
- Existing clones pulled from before this ADR must run the D4 refresh once; until then the
  no-`w/crlf` test fails with the affected file list.
- Rendered projects initialized from a stale CRLF worktree can carry CRLF copies of generic
  files; re-render or refresh per D4.
- Pre-fix copies still live outside this diff and are a human follow-up (vibe-stack-update):
  the plugin install (`~/.vibe/plugins/vibe-stack`) carries the pre-fix `render_one` and
  pre-fix manifest hashes, and this repo's `.vibe/manifest.json` carries pre-fix (CRLF-era)
  generic hashes. This repo's `.vibe/` contains no engine copy.
