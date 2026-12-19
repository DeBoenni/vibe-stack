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

Test-Case 'cross-references in stack/skills resolve (skill names, .vibe/skills paths, references/ files)' {

    # Audit F1 guard: dangling references must fail the suite, not pass green.
    $skillsRoot = Join-Path $script:repoRoot 'stack/skills'
    $metaRoot = Join-Path $script:repoRoot 'skills'

    $installed = @{}
    foreach ($d in @(Get-ChildItem -LiteralPath $skillsRoot -Directory) + @(Get-ChildItem -LiteralPath $metaRoot -Directory)) {
        $installed[$d.Name] = $true
    }

    # Kebab-case backticked tokens that are deliberately NOT skill dirs. If you add a real
    # skill reference and this test fails, the token must either exist as a skill dir or be
    # listed here on purpose.
    $knownNonSkills = @(
        # upstream agent-skills not installed by vibe-stack (marked "not installed" in using-vibe-stack-skills)
        'frontend-ui-engineering', 'api-and-interface-design', 'browser-testing-with-devtools',
        'performance-optimization', 'ci-cd-and-automation',
        # personas (installed as .vibe/agents, not skills)
        'code-reviewer', 'security-auditor', 'test-engineer',
        # hook names and COMMIT_POLICY values
        'guard-git-commit-push', 'run-tests-after-test-engineer', 'guard-shell',
        'validate-subagent-spawn', 'review-verdict-notice', 'session-context', 'run-fast-checks',
        'pr-human-approval', 'agent-commits-per-slice', 'human-commits-only',
        # tool / package / rule names that appear in examples
        'eslint-disable', 'no-explicit-any', 'osv-scanner', 'pip-audit', 'prom-client',
        'cross-env', 'adr-tools', 'express-rate-limit', 'rate-limit-redis',
        'ssrf-req-filter', 'request-filtering-agent'
    )

    $mdFiles = @(Get-ChildItem -LiteralPath $skillsRoot -Recurse -File -Filter '*.md')
    Assert-True ($mdFiles.Count -ge 20) "expected >= 20 skill markdown files, got $($mdFiles.Count)"

    foreach ($f in $mdFiles) {
        $text = Get-Content -LiteralPath $f.FullName -Raw
        foreach ($m in [regex]::Matches($text, '`([^`]+)`')) {
            $tok = $m.Groups[1].Value

            # explicit skill-path references: skills/<name>/SKILL.md or .vibe/skills/<name>/SKILL.md
            if ($tok -match '^(?:\.vibe/)?skills/([a-z0-9-]+)/SKILL\.md$') {
                Assert-True $installed.Contains($Matches[1]) "skill path '$tok' in $($f.FullName): no skill dir '$($Matches[1])'"
            }

            # project reference-doc paths: ../../references/x.md, ../../../references/x.md, .vibe/references/x.md
            # (in an initialized project these land in .vibe/references/)
            if ($tok -match '^(?:\.\./)+references/([^#]+?)(?:#.*)?$' -or $tok -match '^\.vibe/references/([^#]+?)(?:#.*)?$') {
                $name = $Matches[1]
                $ok = (Test-Path -LiteralPath (Join-Path $script:repoRoot "templates/references/$name.template")) -or
                     (Test-Path -LiteralPath (Join-Path $script:repoRoot "stack/references/$name"))
                Assert-True $ok "reference '$tok' in $($f.FullName) resolves to neither templates/references/$name.template nor stack/references/$name"
            }

            # same-skill relative references: references/x.md next to the SKILL.md
            if ($tok -match '^references/([^#]+?)(?:#.*)?$') {
                $p = Join-Path $f.DirectoryName ($Matches[1] -replace '/', [IO.Path]::DirectorySeparatorChar)
                Assert-True (Test-Path -LiteralPath $p) "relative reference '$tok' in $($f.FullName) does not exist at $p"
            }

            # bare kebab-case tokens are treated as skill-name mentions
            if ($tok -match '^[a-z0-9]+(-[a-z0-9]+)+$') {
                Assert-True ($installed.Contains($tok) -or $knownNonSkills.Contains($tok)) `
                    "skill-name mention '$tok' in $($f.FullName): no such skill dir, and not in the known-non-skills list"
            }
        }
    }
}
