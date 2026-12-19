# session_start hook: add the current branch and uncommitted work as context to every
# new session, so agents (and humans) start from `git status` without asking.
# Payload contract: JSON on stdin; exit 0 + structured JSON on stdout = act on it.
$ErrorActionPreference = 'Stop'
# -------------------------------------------------------------------------------------------------------------------- #

try {

    $null = [Console]::In.ReadToEnd()
    $branch = (git branch --show-current 2>$null)
    if (-not $branch) {
        $branch = (git rev-parse --short HEAD 2>$null)
    }
    $status = @(git status --porcelain 2>$null)
    if ($status.Count -gt 50) {
        $status = $status[0..49] + "... ($($status.Count) entries total)"
    }
    $body = if ($status.Count) {
        ($status -join "`n") } else { '(clean working tree)' }
    $ctx = "Session context — branch: $branch`n$body"

    @{ hook_specific_output = @{ additional_context = $ctx } } |
        ConvertTo-Json -Compress -Depth 6
} catch {

    # A failing session_start hook only shows a warning; stay silent and pass through.
}

exit 0
