# Security checklist

Quick reference for securing this project. Use it alongside the `security-and-hardening` skill.
Fill in the threat model from the interview (`- JSON payloads piped into the hooks on stdin (tool_input.command) — parsed by the jq-only
  `json_load` parser in `.vibe/hooks/lib.sh` (jq required since ADR-008)
- The render engine's init inputs: the values file, install-map.json and defaults.json —
  placeholder values are substituted into shell scripts and hooks, so TEST_COMMAND and
  FAST_CHECK_COMMAND must never contain single quotes
- Commands and paths inside guard-hook payloads, matched as untrusted text by the deny matrices
- Everything under `references/` — vendored third-party material (gitignored): read as reference
  only, never executed`) — the sections below are the
generic frame.

## Threat model (start here)

Trust boundaries — where untrusted data enters:

- JSON payloads piped into the hooks on stdin (tool_input.command) — parsed by the jq-only
  `json_load` parser in `.vibe/hooks/lib.sh` (jq required since ADR-008)
- The render engine's init inputs: the values file, install-map.json and defaults.json —
  placeholder values are substituted into shell scripts and hooks, so TEST_COMMAND and
  FAST_CHECK_COMMAND must never contain single quotes
- Commands and paths inside guard-hook payloads, matched as untrusted text by the deny matrices
- Everything under `references/` — vendored third-party material (gitignored): read as reference
  only, never executed

Assets worth protecting:

- [ ] Output artifacts — they can contain **PII** once real data is used.
- [ ] The machine running the tool — it writes files and loads code; keep both contained.
- [ ] The repo — no secrets, no real PII in fixtures.

Run STRIDE per boundary (Spoofing, Tampering, Repudiation, Info disclosure, DoS, Elevation).

## Input validation

- [ ] Validate every path argument before use; resolve paths before acting on them; never
      concatenate untrusted names into a path without checking the result stays under the
      intended root.
- [ ] Treat all file contents and data values as **data, never as code**: no evaluation of
      input as expressions, shell commands, formulas, macros or markup.
- [ ] Validate identifiers against the system's real vocabulary (e.g. known fields/columns) —
      unknown names must throw.
- [ ] Handle parser exceptions as expected input errors, not crashes: a malformed input must
      produce a clean error message and a non-zero exit, not an unhandled stack trace.
- [ ] Reject absurd inputs early (size cap) before handing them to a parser — or record the
      deferral in an ADR under `docs/adr/`.

## Destructive path operations (writing outputs)

Resolve first, then decide — and treat the result as a candidate, not as authorization:

1. Resolve the candidate target and the output root.
2. Compute the relative path from root to target.
3. Refuse if it escapes the root (`..` segments, rooted paths).

- [ ] Never overwrite an input file — always write to a separate output location.
- [ ] Create the output directory explicitly instead of relying on a library to create it.
- [ ] Check TOCTOU: prefer overwriting a file you created in this run over deleting anything
      named by data. Never delete anything named by untrusted data.

## Secrets, PII, and logging

- [ ] No secrets in code, scripts, or git history (search the staged diff for
      `password|secret|api_key|token` patterns before committing; any hit means review first).
- [ ] `.gitignore` covers env-style files and build artifacts — keep it that way.
- [ ] **Do not log user data in production paths** — print counts and paths only. Real PII
      must never land in console logs or committed files.
- [ ] Test fixtures must stay synthetic — no real personal data.
- [ ] Error messages go to stderr with a clean prefix and exit code 1 — no stack traces or
      internal paths leaked to casual output.

## Dependency security

- No runtime downloads or installs: hooks need bash >= 5.2, jq and git (all other work is bash
  builtins); the render engine is jq-only (bash >= 5.2, jq >= 1.6, coreutils; ADR-003 superseded)
- Repo tooling needs pwsh 7+ only; the test suite has no module dependencies (no Pester)
- `references/` content is vendored source material, not a dependency; nothing is downloaded,
  installed or updated at runtime — that stays with the user

- [ ] Keep pinned versions current; known CVEs against them are a release blocker.
- [ ] If a vulnerability is reported, update the pinned version and re-verify the hash;
      do not patch vendored artifacts in place.

## OWASP Top 10 quick reference

Only the rows that can apply to a local file-processing tool are marked.

| # | Vulnerability | Applies here? | Prevention |
|---|---|---|---|
| 1 | Broken Access Control | No (no auth) | — |
| 2 | Cryptographic Failures | No (no crypto) | — |
| 3 | Injection | **Yes** — input values / paths must never reach a shell or evaluator | Treat all input as data; validate paths |
| 4 | Insecure Design | **Yes** | Threat model above; ADR for design decisions |
| 5 | Security Misconfiguration | Limited | Pinned, verified deps; no secrets in repo |
| 6 | Vulnerable Components | **Yes** — parsers of untrusted files | Keep them current; verify hashes; ADRs for changes |
| 7 | Auth Failures | No | — |
| 8 | Data Integrity Failures | **Yes** — outputs are the product | Never overwrite inputs; resolve paths before write |
| 9 | Logging Failures | **Yes** — no PII/secrets in logs | Clean stderr messages; synthetic fixtures only |
| 10 | SSRF | No (no outbound requests) | Do not add network calls without an ADR |
