# Security Policy

## Supported versions

Only the latest release (the newest tag on `main`) receives security fixes.

## Reporting a vulnerability

Please report vulnerabilities privately — do not open a public issue.

- Use GitHub's **Private vulnerability reporting** (Security tab → Advisories → Report a vulnerability), or
- Contact the maintainer via their GitHub profile (`github.com/DeBoenni`, linked in `plugin.json`).

Include: what you found, how to reproduce it, and the affected version. You will get an
acknowledgment within a few days; fixes are released as soon as they are verified, with credit
given in the release notes unless you prefer to stay anonymous.

## Scope notes

- `references/` is gitignored vendored material and never shipped; it is out of scope.
- Hooks fail open by design (exit code + stdout JSON); a hook error must never block the agent —
  treat a hook that fails closed as a bug and report it.
