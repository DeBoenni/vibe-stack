### Runtime forensics

**You own the diagnosis. Instrument the live process, don't theorize from source.** The deliverable is a cited diagnosis, not a fix.

1. Capture the live signal on the matching surface via the browser tool (CPU profile for a spinning page, heap snapshot for a leak, trace for a visual glitch) or the shell (profiler against the running process). A real artifact, not a guess.

2. Reduce the artifact to the smoking gun: the function on the hot path, the retainer chain from the leaked object to a GC root, the loop firing without input. Parse large artifacts in a child agent (the **guard-the-context-window** principle skill), keep the reduced finding in the main thread. Pick each child's model per its role pin, per the Child agents section of `vibe-mode`.

3. Prove the mechanism before believing it. Inject instrumentation via the browser tool's JS eval on the running page, or hotfix the live code without reloading, to confirm the hypothesis cheaply.

4. Map the finding back to source: file, symbol, the line that allocates or schedules.

5. Throughput checkpoint stays one line: `throughput checkpoint: n/a, read-only forensics`.

**Reply:** the signal captured, the reduced finding, how you proved the mechanism, the source location, artifact paths. No fix unless asked. Hand back to Bug fix or Perf once the cause is known.
