#!/usr/bin/env bash
# import-fetch.sh — fetch one CLI subtree + its .manuscripts from the
# public library into a staging dir.
#
# Usage:
#   import-fetch.sh <library-path> <staging-dir> [--clone <local-clone-path>]
#
# Where <library-path> is the `path` field from registry.json (e.g.
# `library/productivity/cal-com`). When --clone is supplied, the script
# copies from the local clone instead of hitting GitHub.
#
# Exits 0 on success; non-zero on any failure.

set -euo pipefail

usage() {
  echo "usage: $0 <library-path> <staging-dir> [--clone <path>]" >&2
  exit 2
}

[[ $# -lt 2 ]] && usage

LIB_PATH="$1"
STAGING="$2"
shift 2

validate_lib_path() {
  local p="$1"
  if [[ -z "$p" || "$p" == /* || "$p" == *".."* || "$p" == *"\\"* ]]; then
    echo "invalid library-path: $p" >&2
    exit 1
  fi
  if [[ ! "$p" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ ]]; then
    echo "invalid characters in library-path: $p" >&2
    exit 1
  fi
}

validate_lib_path "$LIB_PATH"

CLONE_PATH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clone)
      CLONE_PATH="${2:-}"
      [[ -z "$CLONE_PATH" ]] && usage
      shift 2
      ;;
    *)
      usage
      ;;
  esac
done

mkdir -p "$STAGING"

copy_from_root() {
  local root_dir="$1"
  [[ -d "$root_dir" ]] || { echo "clone root not found: $root_dir" >&2; exit 1; }
  local canonical_root
  canonical_root="$(cd "$root_dir" && pwd -P)"
  local candidate="$canonical_root/$LIB_PATH"
  [[ -d "$candidate" && ! -L "$candidate" ]] || { echo "source not found in clone: $candidate" >&2; exit 1; }
  local canonical_src
  canonical_src="$(cd "$candidate" && pwd -P)"
  case "$canonical_src" in
    "$canonical_root"/*) ;;
    *)
      echo "source path escapes clone root: $canonical_src" >&2
      exit 1
      ;;
  esac
  cp -R "$canonical_src/." "$STAGING/"
}

if [[ -n "$CLONE_PATH" ]]; then
  copy_from_root "$CLONE_PATH"
  exit 0
fi

LIBRARY_REPO="${PRINTING_PRESS_LIBRARY_REPO:-mvanhorn/printing-press-library}"
if [[ ! "$LIBRARY_REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "invalid PRINTING_PRESS_LIBRARY_REPO: $LIBRARY_REPO" >&2
  exit 1
fi

# Remote fetch: shallow clone the whole repo to a temp dir, then copy the
# subtree out. GitHub's contents API can't return whole subtrees in one
# call and rate-limits per-file fetching for large CLIs. A shallow clone
# is ~2-5 MB and one round-trip.
TMP_CLONE=$(mktemp -d)
trap 'rm -rf "$TMP_CLONE"' EXIT

git clone --depth 1 --quiet \
  "https://github.com/${LIBRARY_REPO}.git" \
  "$TMP_CLONE"

copy_from_root "$TMP_CLONE"
