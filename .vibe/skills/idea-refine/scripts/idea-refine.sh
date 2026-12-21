#!/usr/bin/env bash
# idea-refine.sh — initialize the ideas directory for the idea-refine skill.
# Usage: bash <skill-dir>/scripts/idea-refine.sh, run from the project root.
# Creates docs/ideas/ when missing; prints a JSON status line on stdout
# ({"status": "ready", "directory": "docs/ideas"}), diagnostics on stderr.
# Runs under bash (see docs/adr/ADR-002).
set -euo pipefail

IDEAS_DIR="docs/ideas"

if [[ ! -d $IDEAS_DIR ]]; then
  mkdir -p "$IDEAS_DIR"
  printf 'Created directory: %s\n' "$IDEAS_DIR" >&2
else
  printf 'Directory already exists: %s\n' "$IDEAS_DIR" >&2
fi

printf '{"status": "ready", "directory": "%s"}\n' "$IDEAS_DIR"
