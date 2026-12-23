# Bash project-surface audit — a plain-language walkthrough

> **What this doc is:** the readable story of the bash-project-surface audit and its fixes,
> written for junior developers. The full evidence lives in
> [bash-project-surface-audit.md](bash-project-surface-audit.md) (every claim there is marked
> *measured* = actually executed, or *inferred* = read from code). The work plan lives in
> [../plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md](../plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md).
> This walkthrough explains **what broke, why it mattered, what we changed, and which test
> now guards each fix** — without the auditor jargon.

## Background in 60 seconds

vibe-stack installs an AI-assistant setup into any project. The part a junior touches most is
the **bash project surface**: small bash scripts ("hooks") that run before/after the agent's tool
calls — e.g. a guard that refuses `git push --force`, or one that blocks commits to `main` —
plus the **render engine** (`skills/vibe-stack-init/scripts/render-templates.sh`) that stamps
out those scripts from templates, filling in `{{PLACEHOLDER}}` values from a `values.json`.

In December 2026 an audit read that whole surface line by line and recorded 28 findings:
**4 high, 8 medium, 16 low** (IDs H-1…L-16). The fixes landed in thin "slices" (1, 2, 3, 4, 5,
6a, 6b, 6c, 9), each one proven by a test that **failed on the broken code first** ("red") and
passed after the fix ("green"). That red-green habit is the main thing to copy: a test that has
never seen the bug fail proves nothing.

## The findings, grouped by theme

### 1. Config values could inject code into the generated scripts (H-1, high)

**What broke:** when the render engine filled a template, it pasted `values.json` values into
the generated bash scripts without checking them. A branch name like `main'; touch /tmp/pwned; #`
was legal for git, and when rendered it became live shell code that ran every time a hook executed.

**Why it mattered:** anyone who can influence a repo's content (a cloned template, a suggested
branch name) could get code executed with your user privileges on every hook run.

**What we did (slice 3, decision in [ADR-005](../adr/ADR-005-render-time-value-validation.md)):**
the engine now validates every value *before writing anything* and aborts with a clear error if a
value contains characters that are dangerous in the spot it lands (e.g. a single quote in a
single-quoted shell assignment, a newline in a bash comment, a heredoc delimiter inside a rules
list). Values that legitimately need special characters get lossless escaping via `:sq` / `:toml`
markers instead of raw pasting. Placeholder chaining (`{{OTHER_PLACEHOLDER}}` inside a value) is
banned too.

### 2. Hooks misread JSON escapes on machines without `jq` (H-2, high)

**What broke:** hooks read the tool-call payload as JSON. When `jq` is installed they use it;
otherwise they fall back to an awk parser — and that fallback did not decode `\uXXXX` escapes,
so `\u002d\u002dforce` was inspected as the literal text `u002du002dforce` while the agent
actually executed `--force`. Every deny rule was silently bypassed on the default Git-for-Windows
install (which has no `jq`).

**Why it mattered:** the guard hooks are the thing standing between the agent and a force push;
they were reading a different command string than the one being executed.

**What we did (slice 2):** the awk fallback now decodes `\uXXXX` escapes for ASCII characters,
using the same index-based hex helper everywhere (see theme 6 for why the original helper was
wrong). The exact attack payload was added to the deny samples so it is tested forever.

### 3. Line endings: CRLF vs LF broke hashes and corrupted rendered files (H-3, H-4, L-4)

**What broke:** only `*.sh` files were pinned to LF line endings in `.gitattributes`. On a
Windows machine with `core.autocrlf=true`, the working-tree copies of everything else had CRLF
endings, so (a) the manifest's sha256 hashes matched the CRLF bytes on one machine and the LF
bytes on another — hash verification was machine-dependent — and (b) on Linux, where awk
reads files in binary mode, a CRLF template could render non-`.sh` files with `\r\r\n` on every
line, silently.

**Why it mattered:** "works on my machine" is exactly what a manifest and a cross-platform
promise are supposed to prevent.

**What we did (slice 1, decision in [ADR-004](../adr/ADR-004-lf-eol-pin-and-manifest-hashing.md)):**
pin LF for all canonical sources (`stack/**`, `templates/**`, `skills/**`, `docs/**`, …), hash
LF-normalized bytes in the manifest, and build rendered output from the CR-stripped line so
the separator is added exactly once.

### 4. The deny lists could be tricked (M-1, M-2; later also M-9, M-10, M-11)

**What broke:** the guard hooks match the command string with regexes. But `git -C sub push origin main`,
`git push --''force`, or a staged file named `dáta.log` (which git quotes as `"d\303\241ta.log"`)
all slipped past the patterns and were allowed, while the plain forms were denied.

**Why it mattered:** these hooks enforce the merge policy (no force push, no push to the default
branch, no deleting the repo root with `rm -rf`). A rule that only catches the naive spelling
of a command is not a rule. Note the flip side found later: the force-push pattern was also
*too* greedy — `git push origin feature-x && echo --force` was denied as a force push (M-9).

**What we did (slice 4, decision in [ADR-006](../adr/ADR-006-deny-matrix-semantics.md)):** the hooks
now strip empty quote concatenations and account for git's global options (`-C`, `-c`,
`--git-dir`, …) before matching, and list staged files NUL-separated with
`core.quotePath=false` so non-ASCII names are not mangled. The remaining evasion tricks
(variable indirection like `f=--force; git push $f`, aliases, …) are documented as the known
boundary: **the matrix is defense-in-depth, not a security boundary.** M-9/M-10/M-11 (the
over-denial and the `git push` / `rm -rf ..` gaps) were promoted during the slice-4 review and
are scheduled as slice 10 — see the status table below.

### 5. Ctrl-C didn't actually stop the scripts (M-3, medium)

**What broke:** the cleanup trap was registered for `HUP INT TERM` *and* `EXIT`, but the signal
handlers didn't exit — so after Ctrl-C the script kept running and exited 0, and the cleanup
could delete the staging directory mid-write, leaving a half-written project.

**What we did (slice 5):** signal traps now `exit` with 128+signal (130 INT, 143 TERM, 129 HUP);
a single EXIT trap does the cleanup exactly once.

### 6. Hex escapes with letters b–f decoded to the wrong character (M-8, medium)

**What broke:** the `hexval` helper computed `c - "a" + 10`, but in awk a non-numeric string
coerces to 0 — so every letter b–f mapped to 10. `\u002d` (which should be `-`) rendered as `*`.
Brute-forcing all 65536 escapes found 50895 wrong characters.

**What we did (slice 9):** replaced arithmetic with `index("0123456789abcdef", …)`, the same
fix the hook library already had. Now verified exhaustively: all 65536 inputs decode correctly.

### 7. Hook output wasn't always valid JSON (M-6, L-10, L-11)

**What broke:** the hooks answer on stdout as JSON, but the escaping helpers only handled `\`,
`"`, `\n`, `\r`, `\t` — a raw control byte (e.g. 0x01, legal in a Linux filename that ends up
in a deny reason) made strict JSON parsers reject the whole answer, and the hook "fails open"
(the safe default: allow). Separately, one analyzer path could abort with truncated JSON when
both git commands failed.

**What we did (slice 6a):** all bytes < 0x20 are now escaped as `\u00XX` everywhere, and the
analyzer tolerates the unreadable-HEAD case.

### 8. The hooks read the wrong part of the payload (L-1, L-2)

**What broke:** the JSON reader grabbed the *first* key it found anywhere in the payload, so a
decoy top-level `"command"` key shadowed the real `tool_input.command` — a force push hidden
behind a decoy was allowed. And the spawn-validation hook failed *closed* (denied) on malformed
input, contradicting the hooks' fail-open contract.

**What we did (slice 6b):** new helpers read keys only at the correct depth inside
`tool_input`; malformed payloads now fail open silently while parsed-but-invalid ones still deny.
An adversarial pass with 105+ payloads found no bypass.

### 9. The JSON parser accepted things it shouldn't, and one test could pass vacuously (L-9, L-3, L-7)

**What broke:** the render engine's parser only validated values it actually used — an invalid
escape in an *unreferenced* entry rendered fine, and a raw newline or NUL inside a string
silently truncated or corrupted the value. A TAB-less custom rule line silently disabled the
rest of the deny rules. And in the rendered test suite, "0 samples denied out of 0 samples"
compared equal and passed even when the sample list was empty.

**What we did (slices 6b/6c):** the parser now validates every entry of every JSON input and
rejects raw control characters in strings and keys; malformed rule lines abort the render; every
sample-list assertion is guarded by a "renders at least one sample" check.

### 10. The smaller stuff (M-5, M-7, L-5, L-6, L-8, L-12…L-16)

Stale install instructions in a doc (M-5), a changelog heading mix-up (L-5), docs describing
older hook idioms (L-6), a test helper that could resolve WSL's `System32\bash.exe` instead of
Git Bash (M-7), missing test coverage for four hooks + the update flow + LF endings (L-8),
copy-tree semantics that could silently skip symlinks/empty dirs (L-12), a hash-join parser that
broke on escaped filenames (L-13), old-bash (`≤ 4.3`) empty-array crashes under `set -u`
(L-14), a hook that claimed "clean working tree" outside any git repo (L-15), and a plan section
that contradicted its own status header (L-16). Each was fixed or documented in slices 6a/6c.

## Which test guards what, and how

Two test suites exist:

- **Repo suite** (PowerShell, `pwsh -NoProfile -File test/run-tests.ps1`) — tests the engine,
  templates and hooks in `test/*.tests.ps1`, mostly in `test/templates.tests.ps1`.
- **Rendered guard suite** (bash, `bash test/vibe-config.tests.sh` in an initialized project) —
  feeds real sample payloads through the rendered hooks and asserts deny/allow, driven by the
  sample lists in `skills/vibe-stack-init/references/defaults.json`; the assertions live in
  `templates/tests/vibe-config.tests.sh.template`.

"How it guards" means: the test was run against the **broken** code, failed (red), then passed
after the fix (green). To re-check one yourself: check out the commit before the slice, run the
named test, watch it fail; then return to the branch tip and watch it pass.

| Finding | Guarding test(s) | Where | How it guards |
|---|---|---|---|
| H-1 | 20 `H-1: …` Test-Cases, e.g. `'H-1 end-to-end: adversarial DEFAULT_BRANCH aborts the render and the /tmp/h1-test-pwned marker stays absent'` | `test/templates.tests.ps1:1442–1722` | Adversarial values must abort the render with `ok:false` and write nothing; the marker file must never appear when rendered hooks run. Pins: legitimate values (e.g. `feature/x-1.2`) still render |
| H-2 | `'guard-shell denies raw \u-escape payloads'` + the `deny_shell_raw_samples` list | `templates/tests/vibe-config.tests.sh.template:190–204`, samples in `references/defaults.json` | Raw wire-form payloads (`\u002d\u002dforce`) fed as literal JSON text must be DENIED with `jq` absent |
| H-3/L-4 | manifest hash tests | `test/manifest.tests.ps1` | Manifest sha256 must equal the git blob hash for all 110 stack files, and no `w/crlf` under `stack/`+`templates/` |
| H-4 | `'CRLF template renders without \r\r corruption on a binary-reading awk (audit H-4)'` | `test/templates.tests.ps1:1402` | Simulates a binary-reading awk (`BINMODE=1`); rendered output must contain no `\r\r` |
| M-1 | `'rendered guard-shell denies M-1 force-push bypasses …'`, `'… guard-git-commit denies M-1 push-to-default-branch bypasses …'` + deny samples | `test/templates.tests.ps1:952,991`; `vibe-config.tests.sh.template` sample loops | `git -C sub push …`, `--''force`, `-c x=y` forms must all DENY; allow samples must stay ALLOW |
| M-2 | `'rendered guard-git-commit denies a staged non-ASCII forbidden file (M-2 quotePath bypass)'` | `test/templates.tests.ps1:1016` | A staged `dáta.log` must be denied (git no longer quotes the name) |
| M-3 | `'M-3: SIGTERM mid-render exits 143 and writes no partial project'`, `'M-3: SIGTERM mid-analysis exits 143 with no partial JSON'` | `test/templates.tests.ps1:1733,1817` | Send SIGTERM mid-run; assert exit 143, zero partial output, cleanup done |
| M-6 | `'M-6: json_escape escapes every C0 control so emit_deny output strict-parses (lib.sh)'` | `test/templates.tests.ps1:560` | Deny reasons with bytes 0x01–0x1f must strict-parse as JSON and round-trip byte-exact |
| M-8 | `'engine decodes \uXXXX escapes with b-f hex digits correctly (M-8)'` | `test/templates.tests.ps1:525` | Vectors with b–f hex digits (`\u002d`→`-`, `\u000d`→CR, boundary 0x7f/0x80, invalid hex) must render exactly |
| M-9/M-10/M-11 | slice 10 (pending) | — | See status table |
| L-1 | 8 `L-1: …` Test-Cases | `test/templates.tests.ps1:1265–1402` | Malformed/empty payloads fail open silently (exit 0, no output); parsed-but-invalid (empty/non-string `config_name`) deny |
| L-2 | 7 `L-2: …` Test-Cases | `test/templates.tests.ps1:1054–1264` | Force pushes hidden behind decoy top-level or nested `command` keys must DENY; direct pins unchanged |
| L-3 | 5 `L-3: …` Test-Cases | `test/templates.tests.ps1:428–514` | TAB-less/empty-side rule lines abort the render; at runtime they are skipped without disabling later rules |
| L-7 | `'L-7: an empty DENY_SHELL_SAMPLES render fails the rendered guard suite'` + 5 "renders at least one sample" guards | `test/templates.tests.ps1:880` + `vibe-config.tests.sh.template:182–224` | An empty sample list must now fail loudly instead of passing 0==0 |
| L-8 | 8 `L-8 coverage: …` Test-Cases | `test/templates.tests.ps1:2267–2436` | Smoke payloads for the 4 previously untested hooks, LF-only rendered `*.sh`, update-manifest substrate, `regenerate-manifest.ps1` determinism + NUL guard |
| L-9 | 9 `L-9: …` Test-Cases | `test/templates.tests.ps1:2044–2252` | Invalid escapes (even in unreferenced entries), raw newline/NUL, control chars in keys must abort with `ok:false`; valid JSON pins still render |
| L-13 | 2 `L-13: …` Test-Cases | `test/templates.tests.ps1:1894,1943` | GNU escaped filenames join to the right hash; a join miss aborts non-zero naming the path |
| L-15 | `'L-15: Session-Context hook reports not-inside-a-work-tree outside a git repo'` | `test/templates.tests.ps1:610` | Outside a repo the hook must say so honestly instead of "clean working tree" |
| M-7 | `'M-7: Find-Bash prefers curated Git candidates …'` | `test/templates.tests.ps1:2494` | A stub `bash.exe` first on PATH and a System32-only PATH must both still resolve the curated Git bash |
| L-14 | 3 `L-14 pin: …` Test-Cases | `test/templates.tests.ps1:2458–2494` | Empty list values still render and the hooks still enforce on bash 5.x; the `set -u` idiom is a no-op there, protective on ≤ 4.3 |

## Status of all findings

Fixed in slices 1–6c and 9 (all with red-green evidence in the audit doc): **H-1, H-2, H-3, H-4,
M-1, M-2, M-3, M-5, M-6, M-7, M-8, L-1, L-2, L-3, L-4, L-5, L-6, L-7, L-8, L-9, L-10, L-11, L-12,
L-13, L-14, L-15, L-16.**

Still open at the time of writing (per the fix prompt, slice 7 is next): **M-4** (mawk on
Ubuntu/WSL never executed — no Linux host here; residual risk recorded), **slice 8** (the
guard-shell `references/` false positive), **M-9, M-10, M-11** (slice 10: over-denial of
compound commands, bare `git push`, `rm -rf` dot-targets).

The repo test suite grew from 34 to 117 passing tests across these slices; the rendered guard
suite grew from 15 to 24.

## Run it yourself

```bash
# repo suite (PowerShell 7+)
pwsh -NoProfile -File test/run-tests.ps1

# render a fresh demo project, then run its guard suite
bash skills/vibe-stack-init/scripts/render-templates.sh -ProjectRoot /tmp/vibe-stack-demo
cd /tmp/vibe-stack-demo && bash test/vibe-config.tests.sh
```

## Where to read more

- [bash-project-surface-audit.md](bash-project-surface-audit.md) — the full audit: every
  finding with repro commands, evidence labels, and per-slice fix status.
- [../plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md](../plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md) — the slice plan and done criteria.
- [../adr/ADR-004-lf-eol-pin-and-manifest-hashing.md](../adr/ADR-004-lf-eol-pin-and-manifest-hashing.md),
  [../adr/ADR-005-render-time-value-validation.md](../adr/ADR-005-render-time-value-validation.md),
  [../adr/ADR-006-deny-matrix-semantics.md](../adr/ADR-006-deny-matrix-semantics.md) — the design
  decisions behind slices 1, 3 and 4.
- [../runtime-environments.md](../runtime-environments.md) — where the bash surface runs and the
  documented limits of the deny matrices.
