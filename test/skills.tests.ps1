# Tests for the skill packs: every skills/ and stack/skills/ directory is a valid
# agent-skills-format skill (SKILL.md with name+description frontmatter, name == dir).

Test-Case 'every skill has SKILL.md with name+description frontmatter and name == dir name' {
    $dirs = @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'skills') -Directory -ErrorAction SilentlyContinue) +
            @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'stack/skills') -Directory -ErrorAction SilentlyContinue)
    Assert-True ($dirs.Count -ge 22) "expected >= 22 skill dirs (20 stack + 2 meta), got $($dirs.Count)"
    foreach ($d in $dirs) {
        $f = Join-Path $d.FullName 'SKILL.md'
        Assert-FileExists $f
        $text = Get-Content -LiteralPath $f -Raw
        Assert-True ($text -match '(?s)\A---\r?\n(.*?)\r?\n---\r?\n') "no YAML frontmatter block at the top of $f"
        $fm = $Matches[1]
        Assert-True ($fm -match '(?m)^name:\s*(\S+)') "no 'name:' in frontmatter of $f"
        Assert-Equal $d.Name $Matches[1] "skill name != directory name in $($d.FullName)"
        Assert-True ($fm -match '(?m)^description:\s*\S') "no 'description:' in frontmatter of $f"
    }
}

Test-Case 'meta-skills vibe-stack-init and vibe-stack-update exist with engine and references' {
    $init = Join-Path $script:repoRoot 'skills/vibe-stack-init'
    Assert-FileExists (Join-Path $init 'SKILL.md')
    Assert-FileExists (Join-Path $init 'scripts/render-templates.ps1')
    Assert-FileExists (Join-Path $init 'references/install-map.json')
    Assert-FileExists (Join-Path $init 'references/defaults.json')
    Assert-FileExists (Join-Path $script:repoRoot 'skills/vibe-stack-update/SKILL.md')
}
