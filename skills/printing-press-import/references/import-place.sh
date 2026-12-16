#!/usr/bin/env bash
# import-place.sh — atomically move a staged CLI + its manuscripts into
# the internal library at ${PRINTING_PRESS_HOME:-$HOME/printing-press}/.
#
# Layout:
#   <staging>/                      (CLI files at root)
#   <staging>/.manuscripts/<run>/   (one or more run-id dirs)
#
# Lands as:
#   ${PRINTING_PRESS_HOME:-$HOME/printing-press}/library/<api-slug>/             (CLI files)
#   ${PRINTING_PRESS_HOME:-$HOME/printing-press}/manuscripts/<api-slug>/<run>/   (each run dir)
#
# Any pre-existing target dirs are removed first; back them up with
# import-backup.sh before invoking this.
#
# Usage:
#   import-place.sh <staging-dir> <api-slug>

set -euo pipefail

[[ $# -eq 2 ]] || { echo "usage: $0 <staging-dir> <api-slug>" >&2; exit 2; }

STAGING="$1"
API_SLUG="$2"

validate_slug() {
  local val="$1"
  local label="$2"
  if [[ -z "$val" || "$val" == "." || "$val" == ".." || "$val" == *"/"* || "$val" == *".."* ]]; then
    echo "invalid $label: $val" >&2
    exit 1
  fi
  if [[ ! "$val" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    echo "invalid $label (allowed: [A-Za-z0-9._-], must start alphanumeric): $val" >&2
    exit 1
  fi
}

validate_slug "$API_SLUG" "api-slug"

[[ -d "$STAGING" && ! -L "$STAGING" ]] || { echo "staging dir not found or is symlink: $STAGING" >&2; exit 1; }
STAGING="$(cd "$STAGING" && pwd -P)"

PRESS_HOME="${PRINTING_PRESS_HOME:-$HOME/printing-press}"
mkdir -p "$PRESS_HOME"
[[ ! -L "$PRESS_HOME" ]] || { echo "PRESS_HOME must not be a symlink: $PRESS_HOME" >&2; exit 1; }
PRESS_HOME="$(cd "$PRESS_HOME" && pwd -P)"

LIB_ROOT="$PRESS_HOME/library"
MAN_ROOT="$PRESS_HOME/manuscripts"
mkdir -p "$LIB_ROOT" "$MAN_ROOT"
[[ ! -L "$LIB_ROOT" && ! -L "$MAN_ROOT" ]] || { echo "library/manuscripts root must not be a symlink" >&2; exit 1; }
LIB_ROOT="$(cd "$LIB_ROOT" && pwd -P)"
MAN_ROOT="$(cd "$MAN_ROOT" && pwd -P)"

LIB_TARGET="$LIB_ROOT/$API_SLUG"
MAN_TARGET_ROOT="$MAN_ROOT/$API_SLUG"

# Verify canonical parent containment before any destructive operation.
[[ "$(dirname "$LIB_TARGET")" == "$LIB_ROOT" ]] || { echo "refusing path outside PRESS_HOME/library: $LIB_TARGET" >&2; exit 1; }
[[ "$(dirname "$MAN_TARGET_ROOT")" == "$MAN_ROOT" ]] || { echo "refusing path outside PRESS_HOME/manuscripts: $MAN_TARGET_ROOT" >&2; exit 1; }
[[ ! -L "$LIB_TARGET" ]] || { echo "refusing symlink target: $LIB_TARGET" >&2; exit 1; }
[[ ! -L "$MAN_TARGET_ROOT" ]] || { echo "refusing symlink target: $MAN_TARGET_ROOT" >&2; exit 1; }

# Move manuscripts out of the staging dir before placing the CLI. This
# keeps the CLI subtree clean (no .manuscripts/ inside the library dir).
MAN_STAGE="$STAGING/.manuscripts"

rm -rf "$LIB_TARGET"

if [[ -d "$MAN_STAGE" && ! -L "$MAN_STAGE" ]]; then
  mkdir -p "$MAN_TARGET_ROOT"
  MAN_TARGET_ROOT="$(cd "$MAN_TARGET_ROOT" && pwd -P)"
  [[ "$(dirname "$MAN_TARGET_ROOT")" == "$MAN_ROOT" ]] || { echo "resolved manuscript root escaped PRESS_HOME" >&2; exit 1; }
  for run_dir in "$MAN_STAGE"/*/; do
    [[ -d "$run_dir" && ! -L "${run_dir%/}" ]] || continue
    run_name=$(basename "$run_dir")
    validate_slug "$run_name" "run-id"
    run_target="$MAN_TARGET_ROOT/$run_name"
    [[ "$(dirname "$run_target")" == "$MAN_TARGET_ROOT" ]] || { echo "refusing run target outside $MAN_TARGET_ROOT" >&2; exit 1; }
    [[ ! -L "$run_target" ]] || { echo "refusing symlink run target: $run_target" >&2; exit 1; }
    rm -rf "$run_target"
    mv "${run_dir%/}" "$run_target"
  done
  rmdir "$MAN_STAGE" 2>/dev/null || true
fi

# Now the staging dir contains only CLI files; move it into place.
mv "$STAGING" "$LIB_TARGET"

echo "placed: $LIB_TARGET"
[[ -d "$MAN_TARGET_ROOT" ]] && echo "manuscripts: $MAN_TARGET_ROOT"
