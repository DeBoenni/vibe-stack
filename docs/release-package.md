# Release package: distributing vibe-stack in minimal form

> **Status: decided 2026-12-24** (go-public plan, decision 8). The repo tree stays as-is —
> `docs/`, `test/`, plans and ADRs remain part of the source repo. Users who only want to run
> vibe-stack install the release zip instead of cloning.

## What is in the package

The runtime needs only the product files; everything else is dev-environment material:

| In the zip | Left out (dev-only) |
|---|---|
| `skills/`, `stack/`, `templates/` | `docs/`, `test/` |
| `plugin.json`, `README.md`, `CHANGELOG.md`, `LICENSE` | `.git*`, plans, ADRs, analyses |

## Install (users)

Two equivalent ways:

1. **Clone** the repo into `~/.vibe/plugins/vibe-stack` (gets the full source tree).
2. **Release zip:** download `vibe-stack-<version>.zip` from the GitHub release and unzip it
   into `~/.vibe/plugins/`, so the plugin folder is `~/.vibe/plugins/vibe-stack/`.

Vibe discovers plugins as directories under `~/.vibe/plugins/<name>/` (Agent Plugins 1.0), so
both paths deliver the same plugin; the zip is just the minimal tree.

## Build the zip manually

```sh
tag=v1.0.0
git archive --format=zip --prefix="vibe-stack/" -o "vibe-stack-${tag}.zip" "${tag}" -- \
  skills stack templates plugin.json README.md CHANGELOG.md LICENSE
```

`git archive` with a pathspec emits exactly the whitelisted files under the `vibe-stack/`
prefix; no extra history is needed when archiving a tag.

## CI workflow

Active as `.github/workflows/release.yml` since Gate 5 (2026-12-24); the copy below is kept here
for reference. On a machine without the workflow (e.g. before the first tagged release), build
the zip manually as above and attach it to the release on GitHub:

```yaml
name: release-package
on:
  push:
    tags: ["v*"]
permissions:
  contents: write
jobs:
  package:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Build minimal plugin zip
        run: |
          tag="${GITHUB_REF_NAME}"
          git archive --format=zip --prefix="vibe-stack/" \
            -o "vibe-stack-${tag}.zip" "${tag}" -- \
            skills stack templates plugin.json README.md CHANGELOG.md LICENSE
      - name: Attach zip to the release
        uses: softprops/action-gh-release@v2
        with:
          files: vibe-stack-${{ github.ref_name }}.zip
```

The tag trigger means `actions/checkout@v4` checks out the tagged tree, so `git archive`
packages exactly the released state.
