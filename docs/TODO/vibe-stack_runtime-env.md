**How/where can/should vibe-stack run?**

RESOLVED — see [docs/runtime-environments.md](../runtime-environments.md).

Decision: vibe-stack is not Windows-only. Scripts are classified by the surface they run on
(project surface = rendered into projects / run inside Vibe sessions → POSIX sh; repo surface =
developing vibe-stack itself → ps1). On Windows, Git Bash (Git for Windows) is a documented
prerequisite because Vibe runs hook commands in the same shell as its bash tool (Git Bash when
installed, /bin/sh on Linux/macOS).

Original questions, for the record:

- Currently it uses ps1-files to have tests and kind of a safeguard.
- What is expected of the user, to use vibe-stack?
- How should hooks be written, depending on the runtime environment?
- Does it only have to be Windows, or is Linux supported?
