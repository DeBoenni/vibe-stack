#!/usr/bin/env bash
# test/golden-diff.sh — golden-diff acceptance gate for the jq-only render engine rewrite
# (ADR-003 D4 carried over as the acceptance method; plan docs/plans/jq-only-render-engine/plan.md
# method D4). Standing gate: run after every engine task.
#
# Renders identical inputs with the OLD engine (extracted from a pinned git ref) and the NEW
# engine (working tree) and compares, per scenario:
#   - exit code            (hard)
#   - stdout               (hard — the JSON summary / ok:false error contract, byte-exact)
#   - rendered project tree (hard — diff -r, byte-identical)
#   - stderr               (hard, except scenarios marked advisory where the parser's own
#                           error detail legitimately changes when the parser changes)
#
# Exit 0 = no drift on any scenario; exit 1 = drift (report on stdout); exit 2 = setup error.
# Set KEEP=1 to preserve the temp dir for inspection.
#
# Usage: bash test/golden-diff.sh [ref]
#   ref  git ref holding the OLD engine. Default: GOLDEN_REF below — the last commit whose
#        engine is the pre-rewrite awk engine. Re-pin it if the branch is rebased; the ref
#        must contain skills/vibe-stack-init/scripts/ (render-templates.sh plus the awk/
#        directory the engine loads via $ScriptDir/awk — the whole tree is extracted).
#
# The project root path is identical for the old and new run of each scenario (render old,
# snapshot, wipe, re-setup, render new) so no absolute path embedded in output can mask drift.
#
# Deliberately NOT covered here: non-ASCII \uXXXX decoding. The rewrite intentionally changes
# it (jq decodes to UTF-8; the awk engine passed it through literally) per the human decision
# recorded in the plan's Open Questions — that behavior change is pinned by updating the M-8
# test in test/templates-02-validation-rest.tests.ps1, not by this gate.
#
# Deliberately normalized here: the ORDER of the files array in .vibe/manifest.json and in the
# ok:true summary stdout. The old engine's order is gawk's unspecified hash-iteration order
# (verified empirically: the manifest's first entry is not the install map's first entry) and
# cannot be reproduced outside awk. Per the human decision recorded in the plan (section 10,
# answer 5), the new engine emits install-map document order and this gate compares both sides
# with the files array sorted by path; every other byte stays byte-exact.

set -euo pipefail

ScriptDir=$(CDPATH= cd "$(dirname "$0")" && pwd -P)
RepoRoot=$(CDPATH= cd "$ScriptDir/.." && pwd -P)
# The engine is the whole scripts/ tree: render-templates.sh loads its awk programs from
# $ScriptDir/awk (shipped files since ADR-010), so both sides need the full directory.
ScriptsRel=skills/vibe-stack-init/scripts
GOLDEN_REF=${1:-43162d402597f76d0288f6b2456455e1086f6f64}

work=$(mktemp -d "${TMPDIR:-/tmp}/vibe-golden.XXXXXXXX")
if [[ ${KEEP:-0} == 1 ]]; then
    trap 'printf "artifacts kept in %s\n" "$work"' EXIT
else
    trap 'rm -rf "$work"' EXIT
fi

mkdir -p "$work/old" "$work/new"
# git archive honors .gitattributes export-ignore/export-subst; none exist under
# scripts/ at the pinned ref today (verified), but a future export-ignore there
# would silently drop files — the OldEngine check below catches the visible effect.
git -C "$RepoRoot" archive "$GOLDEN_REF" "$ScriptsRel" | tar -x -C "$work/old" \
    || { echo "setup error: cannot extract $ScriptsRel from ref $GOLDEN_REF (ref missing or path absent)" >&2; exit 2; }
( cd "$RepoRoot" && tar -cf - "$ScriptsRel" ) | tar -x -C "$work/new" \
    || { echo "setup error: cannot copy working-tree $ScriptsRel" >&2; exit 2; }
OldEngine=$work/old/$ScriptsRel/render-templates.sh
NewEngine=$work/new/$ScriptsRel/render-templates.sh
[[ -f $OldEngine ]] || { echo "setup error: ref $GOLDEN_REF has no $ScriptsRel/render-templates.sh" >&2; exit 2; }
[[ -f $NewEngine ]] || { echo "setup error: working tree has no $ScriptsRel/render-templates.sh" >&2; exit 2; }
if diff -r "$work/old/$ScriptsRel" "$work/new/$ScriptsRel" > /dev/null 2>&1; then
    printf 'note: old and new engine are byte-identical (expected before Phase 1; if this persists after engine tasks, GOLDEN_REF is mis-pinned)\n'
fi
Map=$RepoRoot/skills/vibe-stack-init/references/install-map.json

# ---- fixtures ---------------------------------------------------------------
# Values file exercising the values path across validation classes: ASCII-range \u
# escapes (decode identically in both engines), wire \n and \t (multi-line / TAB
# transport), refname, enum, number, dqsafe and raw classes, and a value rendered
# through the :sq and :toml escape markers.
cat > "$work/fixture-values.json" <<'EOF'
{
  "PROJECT_NAME": "golden-diff",
  "PROJECT_PURPOSE": "Line one\u002dwith dash\nLine two\twith tab",
  "DEFAULT_BRANCH": "main",
  "COMMIT_POLICY": "pr-human-approval",
  "HOOK_TIMEOUTS": "30",
  "DISPLAY_NAME": "Golden Diff",
  "TEST_COMMAND": "pwsh -NoProfile -File test/run-tests.ps1"
}
EOF
# Invalid JSON escape (L-9 parse-error path).
printf '%s' '{"PROJECT_PURPOSE": "a\<b"}' > "$work/fixture-badvalues.json"
# Validation-class failure (ADR-005 D1 enum rule).
printf '%s' '{"COMMIT_POLICY": "bogus"}' > "$work/fixture-badpolicy.json"
# Minimal fixture stack root for the unresolved-placeholder path: a template whose
# placeholder has no values entry, no comment default and no defaults.json key.
fixtureStack=$work/fixture-stack
mkdir -p "$fixtureStack/stack" "$fixtureStack/skills/vibe-stack-init/references" "$fixtureStack/fixtures"
cp "$RepoRoot/stack/manifest.json" "$fixtureStack/stack/manifest.json"
cp "$RepoRoot/skills/vibe-stack-init/references/defaults.json" "$fixtureStack/skills/vibe-stack-init/references/defaults.json"
printf 'x={{NO_SUCH_PLACEHOLDER}}\n' > "$fixtureStack/fixtures/unresolved.template"
cat > "$work/fixture-map-unresolved.json" <<'EOF'
{ "entries": [ { "source": "fixtures/unresolved.template", "target": "out.txt", "mode": "render", "class": "template" } ] }
EOF

# ---- scenario runner ----------------------------------------------------------
setup_empty() { :; }
setup_adopt() { printf '%s' '# My hand-written AGENTS.md' > "$1/AGENTS.md"; }
setup_reinit() { printf '%s' '# existing project file' > "$1/AGENTS.md"; }

pass=0 fail=0

# run_scenario <name> <setup-fn> <stderr-mode: hard|advisory> <expected-exit> <stdout-marker> <tree-nonempty: 0|1> <manifest-rel: path or ""> <engine args...>
# @PROJ@ in the args is replaced with the (identical) project root path for both runs.
# The stdout marker (fixed string, must appear in the OLD run's stdout) and the
# tree-nonempty flag are positive controls: they stop a scenario from passing
# vacuously after its fixture rots (e.g. both engines failing identically on a
# degraded fixture would otherwise look like parity). manifest-rel names the rendered
# project manifest (relative to the project root) when the scenario writes one; its
# files array is compared order-normalized (see header), everything else byte-exact.
run_scenario() {
    local name=$1 setup=$2 stderrMode=$3 expectedCode=$4 stdoutMarker=$5 treeNonEmpty=$6 manifestRel=$7
    shift 7
    local proj=$work/proj
    local args=() a
    for a in "$@"; do args+=("${a//@PROJ@/$proj}"); done

    rm -rf "$proj"; mkdir -p "$proj"
    "$setup" "$proj"
    set +e
    bash "$OldEngine" "${args[@]}" > "$work/$name.old.out" 2> "$work/$name.old.err"
    local oldCode=$?
    set -e
    rm -rf "$work/$name.old.tree"
    cp -r "$proj" "$work/$name.old.tree"

    rm -rf "$proj"; mkdir -p "$proj"
    "$setup" "$proj"
    set +e
    bash "$NewEngine" "${args[@]}" > "$work/$name.new.out" 2> "$work/$name.new.err"
    local newCode=$?
    set -e

    local problems=()
    [[ $oldCode -eq $expectedCode ]] || problems+=("scenario broken: old engine exit $oldCode, expected $expectedCode")
    [[ $newCode -eq $expectedCode ]] || problems+=("scenario broken: new engine exit $newCode, expected $expectedCode")
    [[ $oldCode -eq $newCode ]] || problems+=("DRIFT exit code: old=$oldCode new=$newCode")
    grep -qF -- "$stdoutMarker" "$work/$name.old.out" \
        || problems+=("scenario rot: old stdout missing marker '$stdoutMarker'")
    if [[ $treeNonEmpty == 1 ]] && [[ -z $(find "$work/$name.old.tree" -type f -print -quit) ]]; then
        problems+=("scenario rot: old tree is empty")
    fi
    cmp -s "$work/$name.old.out" "$work/$name.new.out" || {
        # ok:true summaries may differ only in files-array order (documented decision):
        # compare both sides with .files sorted by path; ok:false stays byte-exact.
        if jq -e '.ok == true and (.files | type == "array")' "$work/$name.old.out" > /dev/null 2>&1 \
           && jq -e '.ok == true and (.files | type == "array")' "$work/$name.new.out" > /dev/null 2>&1; then
            jq -cS '(.files |= sort_by(.path))' "$work/$name.old.out" > "$work/$name.old.norm" 2>/dev/null
            jq -cS '(.files |= sort_by(.path))' "$work/$name.new.out" > "$work/$name.new.norm" 2>/dev/null
            cmp -s "$work/$name.old.norm" "$work/$name.new.norm" \
                || problems+=("DRIFT stdout (JSON contract, beyond files-array order)")
        else
            problems+=("DRIFT stdout (JSON contract)")
        fi
    }
    if [[ $stderrMode == hard ]]; then
        cmp -s "$work/$name.old.err" "$work/$name.new.err" || problems+=("DRIFT stderr")
    fi
    if [[ -n $manifestRel ]]; then
        # Tree comparison excludes the manifest basename; the manifest itself is
        # compared with its files array sorted by path (documented decision). The
        # explicit presence check covers one side writing it and the other not.
        local treeDiff=0
        diff -r -x manifest.json "$work/$name.old.tree" "$proj" > "$work/$name.tree.diff" 2>&1 || treeDiff=1
        if [[ -f $work/$name.old.tree/$manifestRel || -f $proj/$manifestRel ]]; then
            if [[ -f $work/$name.old.tree/$manifestRel && -f $proj/$manifestRel ]]; then
                jq -S '(.files |= sort_by(.path))' "$work/$name.old.tree/$manifestRel" > "$work/$name.old.mnorm" 2>/dev/null
                jq -S '(.files |= sort_by(.path))' "$proj/$manifestRel" > "$work/$name.new.mnorm" 2>/dev/null
                cmp -s "$work/$name.old.mnorm" "$work/$name.new.mnorm" \
                    || problems+=("DRIFT manifest content (beyond files-array order)")
            else
                problems+=("DRIFT manifest presence: $manifestRel")
            fi
        fi
        [[ $treeDiff -eq 0 ]] || problems+=("DRIFT tree (diff -r): $(head -4 "$work/$name.tree.diff" | cut -c1-300 | tr '\n' '|')")
    else
        if ! diff -r "$work/$name.old.tree" "$proj" > "$work/$name.tree.diff" 2>&1; then
            problems+=("DRIFT tree (diff -r): $(head -4 "$work/$name.tree.diff" | cut -c1-300 | tr '\n' '|')")
        fi
    fi

    if [[ ${#problems[@]} -eq 0 ]]; then
        pass=$((pass + 1))
        printf 'PASS  %s\n' "$name"
    else
        fail=$((fail + 1))
        printf 'FAIL  %s\n' "$name"
        local p
        for p in "${problems[@]}"; do printf '      - %s\n' "$p"; done
        printf '      stdout diff (old vs new):\n'
        diff "$work/$name.old.out" "$work/$name.new.out" 2>&1 | head -8 | cut -c1-300 | sed 's/^/      /' || true
    fi
    if [[ $stderrMode == advisory ]] && ! cmp -s "$work/$name.old.err" "$work/$name.new.err"; then
        printf '      note: stderr differs (parser detail — expected to change with the parser):\n'
        diff "$work/$name.old.err" "$work/$name.new.err" 2>&1 | head -6 | cut -c1-300 | sed 's/^/      /' || true
    fi
}

# ---- scenarios ------------------------------------------------------------------
run_scenario full          setup_empty    hard     0 '"ok":true'                              1 .vibe/manifest.json -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Map "$Map"
run_scenario values        setup_empty    hard     0 '"ok":true'                              1 .vibe/manifest.json -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Map "$Map" -Values "$work/fixture-values.json"
run_scenario dryrun        setup_empty    hard     0 '"dryRun":true,"written":0'             0 '' -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Map "$Map" -DryRun
run_scenario adopt         setup_adopt    hard     0 '"kept":1'                               1 .vibe/manifest.json -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Adopt -Force
run_scenario adopt-dryrun  setup_adopt    hard     0 '"dryRun":true,"written":0,"kept":1'     0 '' -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Adopt -DryRun
run_scenario err-reinit    setup_reinit   hard     1 'already initialized'                    0 '' -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Map "$Map"
run_scenario err-badjson   setup_empty    advisory 1 'not valid JSON'                         0 '' -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Map "$Map" -Values "$work/fixture-badvalues.json"
run_scenario err-validation setup_empty   hard     1 'COMMIT_POLICY'                          0 '' -StackRoot "$RepoRoot" -ProjectRoot @PROJ@ -Map "$Map" -Values "$work/fixture-badpolicy.json"
run_scenario err-unresolved setup_empty   hard     1 'NO_SUCH_PLACEHOLDER'                    0 '' -StackRoot "$fixtureStack" -ProjectRoot @PROJ@ -Map "$work/fixture-map-unresolved.json"

printf '\ngolden-diff: %d passed, %d failed (old engine ref: %s)\n' "$pass" "$fail" "$GOLDEN_REF"
[[ $fail -eq 0 ]] || exit 1
exit 0
