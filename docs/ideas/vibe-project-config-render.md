# Idea: render a project `.vibe/config.toml` (and prove the sandbox first)

> **Status: re-scoped (2026-12-26) by
> [ADR-011](../adr/ADR-011-hook-based-protected-dir-enforcement.md) and
> [plans/guard-shell-protection/plan.md](../plans/guard-shell-protection/plan.md).**
> File-tool protected-dir enforcement moves to a pre_tool hook on `write_file`/`edit`
> (option D) as the primary mechanism — policy-independent, unlike config denylists, whose
> auto-approve behavior is contradictory across the skill doc and the installed gate code.
> This idea remains alive for two narrower scopes: (a) the **sandbox trial** and
> `sandbox.filesystem` rules — still the only path to shell-write enforcement, gated on a
> measured backend (ADR-009 D5 carried over); (b) **optional defense-in-depth** write-tool
> denylists. Sequenced after the plan's Phases 1–3; the open questions below still apply to
> scope (a). Background:
> [analyses/root-aware-target-resolution.md](../analyses/root-aware-target-resolution.md).
> Companion idea: [guard-shell-hook-reshape.md](guard-shell-hook-reshape.md) (promoted in
> part). The record below is the original idea, kept for the decision trail.

## Problem

ADR-009 moves protected directories out of the deny-matrix hook and into harness configuration. The
harness can express it — Vibe's file-tool `denylist` and `sandbox.filesystem` levels
(`read` / `read-write` / `blocked`) both decide by path, not spelling — but **nothing produces that
configuration**: `vibe-stack-init` renders `.vibe/hooks.toml`, hooks, agents, skills and
`.vibe/references/*`, and `.vibe/config.toml` is not a render target (verified against
`skills/vibe-stack-init/references/install-map.json`).

## Idea

Add `.vibe/config.toml` as a render target in the install map, class `template` (project-owned, never
overwritten by `vibe-stack-update`), carrying only what the declared read-only dirs derive:

```toml
# rendered from the project's read-only dir list
[tools.write_file]
denylist = ["<dir>/**"]
[tools.edit]
denylist = ["<dir>/**"]

[sandbox.filesystem]
default = "read-write"
[sandbox.filesystem.rules]
"<dir>" = "read"
```

Three constraints that come straight from the harness, not from taste:

1. **Scope the denylists to the write tools.** `denylist` denies `read_file`/`grep` too, and reading
   vendored content must keep working — that is the whole point of a vendored directory.
2. **`read`, not `blocked`.** The sandbox's `read` level is exactly "readable, not writable";
   `blocked` would remove reads as well.
3. **This file is a project's own config.** If the project already has a `.vibe/config.toml`, the
   render must not clobber it — `-Adopt`/keep semantics, or a fragment the user merges, decide that.

## The trial comes first, and it decides the wording

ADR-009 D5 forbids claiming enforcement before it is measured. The installed build carries the
sandbox *policy resolver* (`vibe/core/sandbox/{_layers,_policy,_resolver}.py`) but no local
enforcement backend was found, `sandbox.enabled` defaults to `false`, and `allow_unsandboxed`
defaults to `true`. So the trial is not a formality.

Acceptance criteria to write into the idea before running anything:

| # | Check | Pass condition |
|---|---|---|
| 1 | A shell write into a `read`-ruled dir fails, per OS | non-zero, and the file does not exist afterwards |
| 2 | The same for three write shapes | redirect (`> dir/f`), `cp` target, `rm dir/f` |
| 3 | Reads from that dir still work | `cat`, `grep -r` succeed |
| 4 | A deeper same-named dir is unaffected | write into `.vibe/references/`-style dir succeeds |
| 5 | Behaviour with the backend absent | documented: does it fail open, warn, or refuse? |
| 6 | `allow_unsandboxed` | measured whether `false` is required for check 1 to hold |
| 7 | Windows | same checks, or an explicit "unsupported, use WSL2/container" note |

If 1–3 fail on a platform, the docs say so per platform, and the `.vibe/config.toml` render ships as
*declared intent* rather than enforcement.

## Open questions

1. **What replaces the `PROTECTED_DIR_LIST` placeholder name?** ~~Keeping it would be misleading (it no
   longer feeds the hook); `READONLY_DIR_LIST` reads true but breaks the init interview's wording and
   every doc that names it. One name, one meaning.~~ **Answered 2026-12-26** (plan section 6,
   answer 4): renamed to `READONLY_DIR_LIST` — it now feeds the option-D file-tool hook
   template (ADR-011 D1, D7 amended); the rename ripples through the init interview wording
   and every doc that names the old placeholder (plan Task 2.3).
2. **Who enables `sandbox.enabled`?** It is a user/org-level decision with cross-session effect, so
   likely a documented prerequisite rather than something the project render sets — but a project
   can also set it in its own config layer.
3. **Denylist path form.** Vibe's file-tool denylist takes globs; whether they resolve project-relative
   or absolute is **unverified** — the render cannot choose a form before that is measured.
4. **Where the read-only list lives** once it stops being a hook placeholder: the init interview
   keeps asking, but the answer now feeds a config render instead of a hook template.
5. **Migration.** Projects that configured the placeholder today get nothing until they re-render
   their hook *and* add this file; the release needs a `migrations` note saying so.
