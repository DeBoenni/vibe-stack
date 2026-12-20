**How/where can/should vibe-stack run?**

RESOLVED — decision and usage examples in [docs/runtime-environments.md](../runtime-environments.md):
project-facing scripts/hooks are POSIX sh (Git Bash on Windows, /bin/sh on Linux/macOS — the same
shell Vibe runs hook commands in); repo-internal test tooling stays ps1 (pwsh preinstalled on all
GitHub-hosted runners). Git Bash on Windows is a documented prerequisite.
