# Debian verification session — prompt for a fresh Vibe session on Linux

Use this prompt verbatim in a fresh session on a **Debian** machine (Debian 12
bookworm assumed; adapt package names for other releases). It verifies the
bash-surface audit fix (slices 1–6c) on a real Linux host — the measurements so
far were all made on Windows + Git Bash, and several residuals are explicitly
"inferred-only until run on Linux".

## Context you need (no other context exists in the fresh session)

- Project: **vibe-stack** — a reusable AI assistant stack for Mistral Vibe. The
  render engine and all hooks are bash; the repo test suite is PowerShell 7
  (pwsh), dependency-free (no Pester).
- Branch to verify: `fix/bash-surface-audit-findings`, tip commit `c9217cb`
  (slice 6c + test-file merge). The branch exists only on the Windows machine —
  see "Getting the repo" below.
- Canonical definitions: `docs/plans/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md`
  and `docs/analyses/bash-project-surface-audit.md` (findings H-1…L-16, M-1…M-11,
  plus per-slice fix-status sections). `AGENTS.md` is auto-loaded and binding.
- What has been fixed so far (slices 0–6c): line-ending class (H-3/H-4/L-4,
  ADR-004), H-2 `\uXXXX` decode, M-8 engine hexval, H-1 placeholder injection
  (ADR-005), M-1/M-2 deny semantics (ADR-006), M-3 signal traps, slice 6a
  (M-5/M-6/L-5/L-6/L-10..L-13/L-15/L-16), slice 6b (L-1/L-2/L-3/L-7 hook JSON
  scoping), slice 6c (M-7 Find-Bash, L-9 engine strict-JSON parsing, L-14
  old-bash array idiom, L-8 coverage tests).

## Operating rules for this session

1. **Report-only.** Do not commit, do not push, do not edit source files. This
   session measures; fixes belong to slices the human directs afterwards.
2. **Evidence discipline.** Label every claim measured / inferred / guess. For
   every result paste the exact command, its output, and the exit code.
3. **Long timeouts.** The suite takes ~185 s on Windows and grows with each
   slice; use timeouts of 600 s+ for suite runs. If a command stalls, note it
   and retry once — transient spawn stalls were observed under agent runtimes.
4. **Hook text-matching caveat.** The live guard hooks of this session
   text-match command strings: put probe scripts containing deny-fixture
   strings into files (write_file to /tmp) and run them with `bash <file>`,
   never inline in the command.
5. Treat every expected result below as a hypothesis: if reality differs,
   capture the exact repro and report it — do not "fix" anything.

## Step 0 — Get the repo

The branch was never pushed. Either ask the human to push it, or transfer it:

```bash
# on the Windows machine (Git Bash):
git bundle create /c/tmp/vibe-stack-verify.bundle fix/bash-surface-audit-findings
# copy the bundle to the Debian machine, then:
git clone /path/to/vibe-stack-verify.bundle vibe-stack
cd vibe-stack && git checkout fix/bash-surface-audit-findings
git log --oneline -3   # expect c9217cb at the tip
```

## Step 1 — Environment prep and recording

```bash
# Debian 12: pwsh is NOT preinstalled. Either the Microsoft repo:
wget https://packages.microsoft.com/config/debian/12/packages-microsoft-prod.deb
sudo dpkg -i packages-microsoft-prod.deb && sudo apt update
sudo apt install -y powershell
# or the tarball from https://github.com/PowerShell/PowerShell/releases
# (extract to /opt/microsoft/powershell/7, symlink /usr/local/bin/pwsh;
#  install libicu first: sudo apt install -y libicu72)

sudo apt install -y git gawk mawk python3 coreutils
# NOTE: jq is deliberately NOT installed yet — step 2 runs the suite with jq
# absent (the hooks' awk fallback path), step 3 installs it and re-runs (jq path).

# Record the environment (paste all output into your report):
bash --version | head -1
readlink -f "$(command -v awk)"; awk --version 2>&1 | head -1   # Debian default = mawk
gawk --version | head -1
pwsh --version
git --version
# (jq --version after step 3 installs it)
```

Note which awk is the default: on Debian it is normally **mawk** — that is the
point of this session (slice 7 / M-4 has never run under real mawk).

## Step 2 — Repo suite under the DEFAULT awk, jq ABSENT (mawk + awk fallback)

```bash
cd vibe-stack
command -v jq || echo "jq absent (expected for this run)"
pwsh -NoProfile -File test/run-tests.ps1; echo "exit=$?"
```

Expected: `passed: 117  failed: 0`, exit 0. **Any failure here is a slice-7
(M-4/mawk) finding** — capture the exact failing test name, output, and a
minimal repro. With jq absent, the hooks' JSON parsing runs their awk fallback
(the path that all Windows measurements used); the path-conditional test
assertions take their jq-absent branch. The M-7 test takes its non-Windows pin
branch (first real execution of the Linux fallthrough).

## Step 3 — Install jq, re-run (jq fast paths), then re-run under gawk

```bash
sudo apt install -y jq
pwsh -NoProfile -File test/run-tests.ps1; echo "exit=$?"
# expect 117/0 — this run exercises the hooks' jq fast paths for the first
# time (previously inferred-only); the path-conditional assertions flip branch.

# now switch the default awk to gawk and re-run:
sudo update-alternatives --set awk /usr/bin/gawk
awk --version | head -1    # confirm gawk
pwsh -NoProfile -File test/run-tests.ps1; echo "exit=$?"
# expect 117/0; switch back with: sudo update-alternatives --set awk /usr/bin/mawk
```

Expected: 117/0 in both runs. Record which parsing path each run exercised
(infer from `command -v jq` in the same environment; do not edit test files —
report-only).

## Step 4 — Fresh render + rendered guard suite

```bash
t=$(mktemp -d) && mkdir -p "$t/project"
bash skills/vibe-stack-init/scripts/render-templates.sh -StackRoot . -ProjectRoot "$t/project" \
  -Map skills/vibe-stack-init/references/install-map.json; echo "render exit=$?"
find "$t/project" -type f | wc -l     # expect 138
cd "$t/project" && bash test/vibe-config.tests.sh; echo "rendered suite exit=$?"   # expect 24/0
```

## Step 5 — Targeted residual probes (the things Windows could not measure)

Each probe: paste command + output + exit code. Report-only.

1. **L-13 (real GNU sha256sum escaped filenames)** — Windows could only
   simulate these. Create a file whose name contains a backslash, run
   `sha256sum` on it, and check the engine's hashjoin.awk parses the GNU
   escaped form (leading `\`, `\\`→`\`, `\n`→newline) — see the L-13 fix-status
   section for the exact expected parse.
2. **L-12 (cp -r symlink semantics)** — place a symlink under a copy of
   `stack/`, render, and record whether the symlink lands in the project
   unlisted in the manifest (the documented residual) or is handled.
3. **M-3 (real POSIX signals)** — start a render on a large input, send
   SIGTERM mid-render, record the exit code (expect 143) and that no partial
   project is written. Compare with the Git Bash measurements in the slice-5
   fix-status section.
4. **Wire-form `\u0000` residual (open human decision)** — render with a
   values file containing `"PROJECT_PURPOSE": "a\u0000b"` and check with
   `od -c` whether a literal NUL byte lands in the rendered AGENTS.md
   (expected: yes — this is the documented residual pending the human's
   reject-at-decode decision; the security-auditor recommends fail-closed).
5. **L-14 (optional stretch)** — bash ≤ 4.3 is not in Debian 12 (bash 5.2).
   If docker/podman is available, `docker run --rm -v "$PWD":/w bash:4.3 …`
   style probes of the `${arr[@]+"${arr[@]}"}` idiom under `set -u` with an
   empty array would convert the last inferred L-14 claim to measured.

## Step 6 — Report back

Hand back a single report containing:

- The Step 1 environment table (versions, which awk is default).
- Per-step results: command, output, exit code, measured/inferred label.
- Any deviation from the expected results, with a minimal repro — especially
  anything mawk-related (those become slice-7 findings).
- Confirmation or refutation of each Step 5 residual probe.
- Total wall time per suite run (the performance doc at ae67d58 records the
  Windows baseline: ~185 s).

Do not commit anything. The human directed slices one at a time; this session
only measures and reports.
