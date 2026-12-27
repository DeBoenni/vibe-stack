# Runtime environments: where vibe-stack runs, and the script-language rule

Decided in [ADR-002](adr/ADR-002-bash-project-surface.md) (supersedes the language choice of
[ADR-001](adr/ADR-001-runtime-environments-and-script-language.md)). Summary: **vibe-stack is not
Windows-only, and the script language follows the surface a script runs on, not the OS it was
written on.**

## The two surfaces and the classification rule

vibe-stack has two kinds of scripts, and the rule for picking a language is:

> **A script belongs to the project surface if it is executed inside a Vibe session in an
> initialized project, or rendered/copied into one. Everything else (the tooling that develops
> vibe-stack itself) belongs to the repo surface.**

| | Project surface (runs on the end user's machine, in a project) | Repo surface (runs on the maintainer's machine / CI) |
|---|---|---|
| What | hook scripts rendered into `.vibe/hooks/*.sh`, `hooks.toml`, the guard tests `test/vibe-config.tests.sh`, the generic `stack/hooks/*.sh`, the render engine `skills/vibe-stack-init/scripts/render-templates.sh` | `test/*.ps1` (`run-tests.ps1`, `*.tests.ps1`), `test/regenerate-manifest.ps1` |
| Language | **bash** (`#!/usr/bin/env bash`; arrays, `[[ ]]`, `printf -v`) | **PowerShell 7** (`pwsh`) |
| Why | Vibe runs hook commands in the same shell as its `bash` tool: **Git Bash on native Windows (when installed), bash on Linux/macOS**. Bash is therefore present wherever Vibe can run hooks — zero extra installs on every target platform (Windows + Git for Windows, Debian, Ubuntu, Fedora). | The repo suite is maintainer tooling; `pwsh` is preinstalled on all GitHub-hosted runners (ubuntu/windows/macos), so CI needs no installs either. The ps1 suite also acts as the cross-platform harness that executes the bash artifacts in tests. |
| Hook command form | `command = "bash .vibe/hooks/<Name>.sh"` — identical string on every OS | n/a |

Consequences of the rule:

- One hook implementation, no per-OS variants, no runtime detection, no `{{HOOK_RUNTIME}}`
  placeholder: the `hooks.toml` command strings are byte-identical on Windows, Linux and macOS.
- The deny matrices live in exactly one place (the bash hooks), so no per-regex-dialect rule
  duplication (.NET regex vs ERE).
- `vibe-stack-update` mechanics are unchanged: `stack/hooks/*.sh` are class `generic`
  (sha256-tracked, refreshed on update), hook templates are class `template` (project-owned).
- Precedent already in the repo: `stack/skills/idea-refine/scripts/idea-refine.sh` is a
  project-facing bash script shipped to projects today.

## Prerequisites (what is expected of the user)

- **End user of an initialized project:** Mistral Vibe (Desktop or CLI) + git + **jq** +
  **bash >= 5.2**. On Windows, **Git for Windows (Git Bash)** is a documented prerequisite —
  Vibe itself prefers Git Bash for its shell tools and only falls back to PowerShell when Git
  Bash is absent, in which case bash hooks cannot run (they fail open with a UI warning). On
  Linux/macOS, bash is part of the OS. `vibe-stack-init` checks `command -v bash`, the bash
  version (aborts below 5.2), and `command -v jq` plus a functional probe before rendering;
  a missing, broken, or pre-1.6 jq aborts with per-OS install commands
  (`winget install jqlang.jq` on Windows, `apt install jq`
  on Debian/Ubuntu, `dnf install jq` on Fedora, `brew install jq` on macOS) — see
  [ADR-008](adr/ADR-008-jq-required-bash-floor.md). At runtime, a missing or broken jq emits
  one system_message warning per hook run and the hooks then fail open per the hook contract.
- **Maintainer of the vibe-stack repo:** + `pwsh` 7 (winget/apt/brew; preinstalled on
  GitHub-hosted runners) to run `test/run-tests.ps1`. On Windows, run it **from Git Bash**
  (or with Git's `usr\bin` on PATH): the suite executes the bash engine, whose child processes
  inherit the caller's PATH — a plain Windows pwsh lacks the MSYS coreutils and the engine
  fails with `dirname: command not found` (see [troubleshooting.md](troubleshooting.md)).

### jq version variance (render engine)

The render engine supports **jq >= 1.6** (the init probe floor; Debian 12 ships 1.6). jq 1.7
changed number-literal preservation: jq 1.6 normalizes exponent-form numbers through IEEE
doubles (`1e3` → `1000`), while jq 1.7+ preserves the literal (`1e3` → `1E+3`). Raw-class
numeric values therefore render differently across the two jq lines — an accepted drift, narrow
in practice (only exponent-form numbers in number-class values; recorded in the
[jq-only render engine plan](plans/jq-only-render-engine/plan.md), OQ-3 answer and section
6.12). The repo's CI (`.github/workflows/ci.yml`) runs on windows-latest with the runner's jq
(go-public plan decision 10, 2026-12-27; a Linux runner is a recorded follow-up, not a release
blocker), so it does not cover the jq-version variance: the standing cross-version check stays a
manual run — on Debian, run the suite once against jq 1.6 and once against a jq 1.7+ build. This
replaces the old mawk/gawk variance run, which disappeared with the engine's awk elimination.

## Environments and usage examples

The usage model is identical everywhere: install vibe-stack as a user-level **plugin**
(`git clone <repo-url> ~/.vibe/plugins/vibe-stack` + `/reload-plugins` — see `README.md`),
open any project in Vibe, run `/vibe-stack:vibe-stack-init`.
Afterwards every session auto-loads `AGENTS.md` and runs the hooks; the human commits and
approves PRs.

| Environment | Setup | Init | Hooks fire as | Guard tests |
|---|---|---|---|---|
| Windows (Vibe Desktop or CLI) | Git for Windows installed (default for dev machines) | `vibe` in the project → `/vibe-stack:vibe-stack-init`; engine: `bash skills/vibe-stack-init/scripts/render-templates.sh …` via the bash tool (Git Bash) | `bash .vibe/hooks/Guard-Shell-Command.sh` in Git Bash | `bash test/vibe-config.tests.sh` |
| Linux / macOS (Vibe CLI) | none beyond Vibe + git | identical commands | same, in `bash` | same |
| WSL2 / dev container / Codespaces / remote SSH | Vibe CLI in the Linux userland; image needs git + bash | identical | same, `bash` | same; also wireable into the project's CI |
| CI for an initialized project | any runner with bash | — | — | `bash test/vibe-config.tests.sh` on ubuntu/windows/macos runners, zero setup |
| CI for the vibe-stack repo itself | hosted runners (pwsh preinstalled; Git Bash on windows) | — | — | `pwsh -NoProfile -File test/run-tests.ps1` (suite internally executes the bash engine/hooks via bash) |

Rendering a throwaway preview of what init would write (works on every OS, from a checkout):

```sh
bash skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot /tmp/vibe-stack-demo \
    -Map skills/vibe-stack-init/references/install-map.json -DryRun   # validate only
bash skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot /tmp/vibe-stack-demo \
    -Map skills/vibe-stack-init/references/install-map.json            # real render
```

Smoke-testing a rendered guard hook by hand:

```sh
echo '{"tool_input":{"command":"git push --force origin main"}}' | bash .vibe/hooks/Guard-Shell-Command.sh
# → {"decision":"deny","reason":"force push is not allowed in this project"}
```

## How hooks should be written (per runtime environment)

- **Project hooks: bash, one variant.** Shebang `#!/usr/bin/env bash`; bash idioms welcome
  (arrays, `[[ ]]`, `printf -v`). Invoke as `bash .vibe/hooks/<Name>.sh` in `hooks.toml` — do
  not rely on the exec bit (`core.fileMode=false` on Windows). Scripts are standalone fresh
  processes per event; shared helpers live in `.vibe/hooks/lib.sh` (generic, sourced via
  `. "${BASH_SOURCE[0]%/*}/lib.sh"` — builtin, no dirname spawn; the invocation contract
  above always carries a slash, and a slash-less hand-invocation degrades to the documented
  fail-open), which provides JSON payload extraction (jq — required since
  [ADR-008](adr/ADR-008-jq-required-bash-floor.md); a runtime without jq warns once and fails
  open), JSON escaping for output, and ERE matching via
  `[[ =~ ]]` (the `re_match` / `re_match_i` helpers).
- **Line endings:** the render engine writes `*.sh` targets with LF (a CRLF shebang/interpreter
  line breaks under bash); the repo pins this with `.gitattributes` (`*.sh text eol=lf`).
- **Render-engine speed on MSYS.** A full render of the shipped install map (138 files) costs
  roughly 1.6 s with the pre-rewrite awk engine and 2.1–2.8 s with the jq-only bash engine on
  Git Bash/MSYS — an accepted cost of about **+25–30%**, not a fixed percentage: interleaved
  A/B runs on the same 20-core Windows host measured 1549–1770 ms vs 2076–2155 ms in one
  session and 2.6–2.8 s for the new engine in another, and the earlier rewrite A/B recorded
  +23% (1847 → 2266 ms). Treat the band as host-load dependent; the decision (accept the cost
  of dropping awk) is fixed, the number is not a threshold. The limiter is bash line
  processing on MSYS, not jq: swapping only the escaping/loop internals moves the total by
  less than the run-to-run spread. Per-platform reference: **no Linux numbers yet** —
  measuring them needs jq in WSL (`apt-get install -y jq`), so they are not recorded here
  rather than quoted from MSYS.
- **Regexes:** ERE only, case-insensitivity via `grep -i` or `[[ =~ ]]` (both ERE), word
  boundaries via `\<`/`\>` (GNU and BSD grep both support these; `\b` does not work on macOS).
- **Repo tooling (this repo): ps1** under `test/`, run with
  `pwsh -NoProfile -File test/run-tests.ps1` after changes under `stack/` (plus
  `pwsh -NoProfile -File test/regenerate-manifest.ps1`).
- **Fail-open contract** is unchanged: hooks answer via exit code + stdout JSON, any failure
  passes through with a UI warning; `strict = true` escalates.
- **`run-fast-checks` trigger + emission contract** (Phase 5, [ADR-013](adr/ADR-013-run-fast-checks-once-per-turn.md)).
  Default trigger: `post_agent` match `main` — once per main-agent turn, not after every edit
  (tool calls within a turn run concurrently, so the old per-edit `post_tool` trigger spawned
  one full check per edit at once). A commented-out `post_tool` per-edit alternative (payload
  path filter via `FAST_CHECK_SKIP_PATHS` + 60 s debounce coalesce) sits in the rendered
  `hooks.toml`; the same script supports both, keyed off the payload shape. Emission: one JSON
  answer per run, exit 0 always — hard failures (fast-check rc≠0, floor-guard exit 1)
  accumulate into a deny, which post_agent injects as a retry message so the agent fixes its
  own output; infrastructure problems (watchdog exceed, floor guard unrunnable, node missing)
  emit a warn-only system_message; never both. The command must complete in **seconds**
  (watchdog cap `FAST_CHECK_TIMEOUT_SECONDS`, default 120, bash-builtin `read -t` deadline;
  exceed → kill + warn-only); a completely clean work tree skips silently, fail-open toward
  running when git is unavailable or not a work tree.

## Deny-matrix scope (defense-in-depth, not a security boundary)

The guard hooks text-match the JSON-decoded command string; they do not parse or execute it.
Since audit findings M-1/M-2 (fix slice 4, ADR-006) the matching sees through three
obfuscation classes:

- **Empty quote concatenations** (`''`, `""`) are stripped before matching (`normalize_cmd`
  in `lib.sh`): bash joins adjacent quoted fragments, so `git push --''force` executes as
  `git push --force` and must hit the force-push rule. Stripping is not semantics-preserving
  in general (measured): a standalone empty pair drops a real empty argument from the
  inspected text, and a pair inside the opposite quote type is literal text whose removal
  can add matches (over-denial, fail-closed); execution is never affected — the string is
  only matched. Quotes with content inside are left untouched.
- **Git global options** between `git` and the subcommand are seen through via the
  `GIT_GLOBAL_OPTS` ERE fragment, so `git -C sub push origin main` hits the push rules.
  Covered (list tracked against git's usage line, verified on git 2.56.1): the
  argument-taking forms `-C`, `-c`, `--git-dir`, `--work-tree`, `--exec-path`,
  `--namespace`, `--config-env` (arguments mandatory in the fragment, mirroring git
  semantics) and the flag forms `-p`/`--paginate`, `-P`/`--no-pager`, `--bare`,
  `--no-replace-objects`, `--no-lazy-fetch`, `--no-optional-locks`, `--no-advice`,
  and the pathspec flags. Print-and-exit options (`--html-path`, `--man-path`,
  `--info-path`, `-v`, `-h`, bare `--exec-path`) are deliberately excluded — no
  subcommand executes after them (measured). Options a future git adds are residual
  until the list is extended.
- **Staged-file listing** is NUL-separated (`git -c core.quotePath=false diff --cached
  --name-only -z`), so non-ASCII names reach the forbidden patterns unquoted instead of
  the quotePath-mangled `"d\303\241ta.log"` form whose trailing quote defeated `$` anchors.

Protected-dir enforcement has two layers (ADR-011 D1/D4, amended by ADR-014). The
`Guard-File-Write` file-tool hook (`pre_tool` on `write_file`/`edit`, deciding by path
identity from `tool_input.file_path` — ADR-011 D1) remains the PRIMARY enforcement,
denying under every approval policy. The `Guard-Shell-Audit` post_tool hook logs shell
commands mentioning a protected dir (log-only, never denies) — real bypass data for
human review and any future admission decision. The shell guard `guard-shell` carries
command-shaped catastrophic rules only (force-push, root deletes, `eval`/`iex`, the
project's forbidden-command rules — ADR-011 D2, restored to full effect by ADR-014);
the git guard adds push-to-default-branch, refspec-less-push and forbidden-staged-file
rules. Shell writes into protected dirs beyond those catastrophic rules are an
ACCEPTED, DOCUMENTED RESIDUAL (ADR-011 D8): no shell-write enforcement is claimed
until a harness sandbox backend exists and is measured — the only path to such a
claim (ADR-009 D5). Reads from a protected dir ALLOW at every layer (read-only, not
no-read).

**Historical record — option E (plan Phase 4), removed 2026-12-27 (ADR-014, commit
`4184a17`).** Phase 4 briefly added a prove-it-or-allow stage to the shell guard
denying proven literal cwd-anchored write targets (`cp`/`mv`/`rm`/`tee`/`echo`
redirects), admitted at zero measured false positives. It was removed after the
evidence showed an arms race no text-matching rule can win: the admission evidence
was invalidated by its own first review round (CP4 F1, mislabeled backslash rows),
10+ patch rounds each added parser fragments (flag allowlists, shell-keyword walks,
comment/redirect semantics) and two quadratic perf bugs, and the documented
missed-deny residual list (quoted targets, `$`, backticks, backslash spellings,
cd-like verbs, wrapper verbs, unknown flags) grew regardless. Bash write-target
analysis is undecidable in general; the industry evidence (GuardFall 2026: structural
shell-injection bypasses defeated 10 of 11 agents' command guardrails) points to
OS-level sandboxing as the only real boundary. The probe matrix
(`docs/plans/guard-shell-protection/optionE-probe-matrix.tsv`) is kept as annotated
historical evidence. The pre-reshape shell-side write-target rules (ADR-007, fix
slice 8) survive below only as marked pre-Phase-3 historical records.

**Pre-Phase-3 historical record — kept for the decision trail, not current wiring.**
The limitation below was measured on the shell guard's protected-dir ERE rules
(HEAD `174f0bb`), before the Phase 3 reshape removed them; the `Guard-File-Write`
file-tool hook decides by path identity and does not share this word-boundary
limitation (degenerate list entries there skip with a loud canary), and the rendered
suite's per-dir samples moved to the file-tool hook pins in the same reshape.

**Known limitation — protected dirs must start with a word character (audit finding
L-18, pre-existing, not a slice-8 regression; historical record of the pre-Phase-3
shell-side ERE rules, kept verbatim per the banner above).** A `PROTECTED_DIR_LIST` entry
whose first character was a non-word character (`/abs/path`, `./rel`) rendered fine (exit 0)
but every generated rule was a no-op: the patterns anchored `\<` immediately before the
dir, and a word boundary cannot match before a non-word character (measured on a fresh
render at HEAD `174f0bb`, when the placeholder was still named `PROTECTED_DIR_LIST`:
`PROTECTED_DIR_LIST='/tmp/x/'` renders rc=0 while
`cp /tmp/y /tmp/x/z` and `rm /tmp/x/z` both ALLOW). The rendered guard suite canaried
this loudly — its then-Part-2b per-dir write samples FAILED (measured: suite rc=1,
26 passed / 4 failed on such a render) — so a project configuring such a dir saw the
failure at its first guard-suite run. This limitation does not apply to the current
`Guard-File-Write` path-identity layer (`/abs/path` and `./rel` normalize fine there);
it is kept as the decision trail for the removed ERE mechanism.

What the matrix **cannot** see (deliberate-evasion class, accepted residual risk):

- Variable indirection: `f=--force; git push $f`, `rm -rf $HOME`.
- Quoted option arguments: `git -C "" push origin main`, `git -c "x=y z" push origin main`,
  `git -C "sub dir" push origin main` (empty or space-containing quoted args defeat the
  fragment's argument lexing); the same class defeats the M-10 pair lexing
  (`git push -o "a b" origin` — auditor-proven refspec-less push, recorded as proposed
  L-25 in the audit doc).
- Non-empty quote fragmentation: `'git' push …`, `git "push" origin main`,
  `git push origin "ma"in` (bash quote removal joins the fragments; only empty pairs
  are stripped — ADR-006 D1).
- Backslash word-splitting: `git push \-\-force …` (bash executes `\-\-force` as
  `--force`).
- Shell aliases, functions, subshells and encoded payloads (base64 etc.).
- Non-ASCII `\uXXXX` wire escapes (H-2): **closed by ADR-008** — jq is required, so the
  decoded text is inspected correctly; a jq-less runtime warns once and fails open entirely
  instead of inspecting mangled text. The other jq-absent-specific residuals measured above
  (multi-line command truncation differences) are moot for the same reason.
- Git global options added by future git versions (the fragment tracks the measured
  version's usage line).
- Path-deciding enforcement left the ERE matrix in the Phase 3 reshape (ADR-011 D2);
  the option E stage that Phase 4 briefly returned to the shell guard was removed
  again (ADR-014, 2026-12-27) — see the historical record above. The ERE rules match
  no paths; shell writes into protected dirs are unseen by the shell guard beyond the
  catastrophic rules (fail toward ALLOW; ADR-009 D5 + ADR-011 D8 — no enforcement
  claim until a measured sandbox backend exists). The ADR-007 D3 write-target rules
  and their documented residuals describe pre-reshape wiring only (decision trail kept
  in ADR-007 D3 and in the marked historical records below). Current enforcement:
  the `Guard-File-Write` file-tool hook (primary, path identity on
  `write_file`/`edit`); `Guard-Shell-Audit` logs mentions log-only; reads from
  protected dirs ALLOW at every layer. The general evasion classes above still bound the
  command-shaped rules that remain.
- **Pre-Phase-3 historical record (measured on the shell guard's since-removed
  protected-dir rules at HEAD `174f0bb`; quotes verbatim — not current wiring):**
  Verb coverage gaps (audit finding L-19, measured ALLOW
  on a fresh render at HEAD `174f0bb`, pre-existing class unchanged by slice 8): verbs
  outside the rule alternations write into a protected dir unseen — `install`,
  `dd of=`, `printf >`, `find -delete`/`-exec rm`, `xargs rm` (measured:
  `install /tmp/y references/z`, `dd if=/tmp/y of=references/z`,
  `printf x > references/z`, `find references/ -delete`,
  `find references/ -exec rm {} +`, `ls references/ | xargs rm` all ALLOW while the
  `cp`/`rm`/`echo >` controls DENY); the echo redirect forms `&>` and `>|` ALLOW
  (measured: `echo x &> references/z`, `echo x >| references/z` — the pattern gap
  `[^|;&]*` cannot cross `&`/`|`); and the general variable-indirection and
  backslash-splitting classes above defeat these rules too (measured:
  `d=references; cp /tmp/y $d/z`, `cp /tmp/y referen\ces/z` ALLOW while bash executes
  the write). Same deliberate-evasion/coverage class as ADR-006 D4 (`cpi` also noted
  in ADR-007 D3); triage with any future deny-matrix hardening slice.

Since fix slice 10 (M-9/M-10/M-11, audit doc) the push and rm rules cover more of the
command surface. The force-push rule bounds the gap between `push` and the force flag
to one command segment (`[^|;&]*`, like the push-to-default rule), so a later segment
that merely mentions `--force` (`git push origin feature-x && echo --force`) ALLOWs.
A new Guard-Git-Commit rule denies refspec-less pushes — bare `git push`,
`git push <remote>` with no refspec, and flag-only forms — because they push to the
upstream, which on the default branch is the default branch (scope decided by human
2026-12-22); it matches a push segment bounded by `|`, `;`, `&`, `#` or a newline
against the command plus a newline sentinel (on MSYS2/newlib a `\>` word boundary
matching at end-of-string cannot be followed by a `$` assertion — measured on the
slice-10 prototyping host; on jq-present machines multi-line commands truncate at
the first line (lib.sh `head -n 1`), so a later-line push is invisible to every
rule — pre-existing lib.sh behavior). The segment word count excludes flag arguments of the
argument-taking push options (`-o`/`--push-option`/`--receive-pack`/`--exec`/
`--recurse-submodules`, mandatory-argument pairs), redirection tokens (`2>/dev/null`,
`2>&1`, `>log`) and `#` comments — measured bypasses of the first version, each
proven to execute a real refspec-less push while every guard allowed. The rm
root-delete target alternation consumes whole target words:
bare `.`/`..`, all `./`- and `../`-prefixed targets, dot-globs (`.*`, `..*`),
root-contents globs (`/*` and slash-run variants like `//*`), `~` plus `~/` and `~/*`,
and multi-slash roots (`//` and more). Accepted consequences,
all fail-closed: `git push <branch>` (single-operand refspec-only push) and flag-only
forms like `git push --tags` deny (textually indistinguishable from the decided deny
scope); `git push --repo=<remote> <refspec>` denies (`--repo` counts as a plain
flag — its space form `--repo <remote> <refspec>` allows correctly); commands
merely mentioning `git push` deny whenever the text after `push` up to the next
segment bound forms at most one operand word — including most quoted mentions
(`git commit -m "fix git push docs"` denies; accepted fail-closed mention class,
human decision 2026-12-22, same class as the existing rules; only a quote
immediately adjacent after `push` blocks the match, so `echo "git push"` allows);
`rm -rf ./build` denies (workaround: drop the `./` prefix); on
jq-absent machines a multi-line compound whose later line mentions `--force` after a
push still denies (the line-based `$rules` patterns cannot contain a literal
newline). Still ALLOW, recorded as proposed L-20/L-21 in the audit doc:
`rm --recursive --force .` (the rm flag group matches short-option clusters only) and
`rm -rf . # comment` (trailing tokens after the target defeat the `$` tail anchor).

The matrix catches accidents and policy violations by a cooperating agent; it is not a bound
against a malicious one — any code execution can bypass text matching. The human reviews
commands and diffs, and hooks fail open by contract.
