---
name: architect
description: "Sketch types, signatures, and module structure before code, then stay in the loop while implementation fills in. Use for 'architect this', 'design this', or non-trivial work where jumping to code would lock in the wrong shape."
---

# Architect

Before writing code, trace every system the change touches, then sketch two different shapes for it (types, signatures, module boundaries) and pick the one where each piece of state has one owner, each task has one way to do it, and callers need to know least. Redesign instead of patching if workarounds repeat.

Sketch the shape as a layer-2 artifact when it will outlive the session (`docs/adr/` for the decision, `docs/specs/` or `docs/plans/` for the shape), per the project's knowledge-layers convention.

For a large or contested design, run the `arena` skill instead of sketching alone.
