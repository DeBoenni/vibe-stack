#!/usr/bin/env bash
# pre_tool guard for the file tools (write_file, edit): denies writes into the
# project's protected read-only dirs by PATH IDENTITY (ADR-011 D1, plan option D —
# the primary protected-dir enforcement). It reads tool_input.file_path directly,
# so the spelling families that defeat command-string matching do not exist here.
# Normalization is the builtin-only lib.sh normalize_path/path_under_dir pair;
# un-normalizable input (expansions, globs, ~, UNC/device forms, drive-relative,
# 8.3 names, over-cap) SKIPS — fail toward ALLOW, never toward DENY (D5). Symlink
# targets are an accepted residual (lexical comparison only). Drive-absolute inputs
# canonicalize to the hook cwd's own form: /x/... under a physical MSYS cwd, kept in
# Windows form under a Windows-form cwd (C:/... — measured 2026-12-26: the local
# runtime spawns hooks that way), skipped under a logical mount. An MSYS-form
# absolute input under a Windows-form cwd does not match (accepted residual — fail
# toward ALLOW). Both the input path
# and the configured dirs resolve against the hook cwd ($PWD); a session whose cwd
# is not the project root resolves relative paths against that cwd (documented
# residual). Fail-open + loud on every error path (ADR-008); deny = exit 0 +
# stdout JSON. Degenerate list entries (un-normalizable, resolving to the
# root/cwd, or a strict ancestor of the hook cwd — pre-PR fix C) are skipped
# with a loud canary — a non-empty list that protects nothing must
# never silently deny everything or nothing (an empty default list protects
# nothing by design: the project did not opt in). Dir names cannot contain
# spaces: the list is comma/space-separated, so a space splits one entry
# into two unrelated tokens that silently protect the wrong dirs.
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

# One json_load call reads tool_input.file_path (write_file and edit both carry
# it); a missing jq warns once and returns 1, so the hook fails open (ADR-008 D2).
json_load tool_input file_path || exit 0
fp=$JSON_file_path
[[ -n $fp ]] || exit 0

IFS=', ' read -ra roDirs <<< 'references/'
canonCwd=$(normalize_path ".") || { emit_sysmsg "guard-file-write: hook cwd is un-normalizable — writes are ALLOWED (fail toward ALLOW)"; exit 0; }
deny='' warn='' listed=0 usable=0
for dir in "${roDirs[@]}"; do
    [[ -n $dir ]] || continue
    listed=$((listed + 1))
    if ! canonD=$(normalize_path "$dir"); then
        warn+="entry '$dir' is un-normalizable and protects nothing. "
        continue
    fi
    if [[ $canonD == / || $canonD == "$canonCwd" ]]; then
        warn+="entry '$dir' resolves to the filesystem root or the hook cwd and would deny every write — skipped. "
        continue
    fi
    if [[ $canonCwd == "$canonD/"* ]]; then
        # Pre-PR fix C: a strict ANCESTOR of the hook cwd would prove every
        # path under it (the whole cwd tree and everything beside it) and deny
        # broadly with no canary — degenerate, skip with the loud warning.
        warn+="entry '$dir' is an ancestor of the hook cwd and would deny every write — skipped. "
        continue
    fi
    usable=$((usable + 1))
    if path_under_dir "$fp" "$dir"; then
        deny="'$dir' is protected: never write into it; replace whole artifacts instead of patching in place"
        break
    else
        # rc 2 = skip (un-normalizable spelling): fail toward ALLOW but LOUDLY —
        # an honest write with a legal-but-unhandled spelling (brackets, over-long
        # paths) must not bypass the primary guard silently (interrogator F2,
        # 2026-12-27: 'references/a[1].md' allowed with no answer at all).
        [[ $? -eq 2 ]] && warn+="path could not be proven against the list (un-normalizable spelling). "
    fi
done
if [[ -n $deny ]]; then
    emit_deny "$deny"
    exit 0
fi
if (( listed > 0 && usable == 0 )); then
    warn="NO directory is protected (all $listed list entries are degenerate). $warn"
fi
if [[ -n $warn ]]; then
    emit_sysmsg "guard-file-write: $warn writes are ALLOWED (fail toward ALLOW)"
fi
exit 0
