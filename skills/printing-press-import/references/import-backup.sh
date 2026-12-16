#!/usr/bin/env bash
# import-backup.sh — zip an existing internal library CLI + its manuscripts
# to /tmp/printing-press/ before overwriting.
#
# Usage:
#   import-backup.sh <api-slug>
#
# Backs up:
#   ${PRINTING_PRESS_HOME:-$HOME/printing-press}/library/<api-slug>/
#   ${PRINTING_PRESS_HOME:-$HOME/printing-press}/manuscripts/<api-slug>/  (if present)
#
# Output: prints the absolute path of the resulting zip on stdout.

set -euo pipefail

[[ $# -eq 1 ]] || { echo "usage: $0 <api-slug>" >&2; exit 2; }

API_SLUG="$1"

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
SAFE_SLUG="$API_SLUG"

PRESS_HOME="${PRINTING_PRESS_HOME:-$HOME/printing-press}"
if [[ ! -d "$PRESS_HOME" ]]; then
  echo "nothing to backup for $SAFE_SLUG" >&2
  exit 0
fi
[[ ! -L "$PRESS_HOME" ]] || { echo "PRESS_HOME must not be a symlink: $PRESS_HOME" >&2; exit 1; }
PRESS_HOME="$(cd "$PRESS_HOME" && pwd -P)"

LIBRARY_DIR=""
if [[ -d "$PRESS_HOME/library/$SAFE_SLUG" ]]; then
  [[ ! -L "$PRESS_HOME/library" && ! -L "$PRESS_HOME/library/$SAFE_SLUG" ]] || { echo "refusing symlink under PRESS_HOME/library" >&2; exit 1; }
  LIBRARY_DIR="$(cd "$PRESS_HOME/library/$SAFE_SLUG" && pwd -P)"
  [[ "$LIBRARY_DIR" == "$PRESS_HOME/library/$SAFE_SLUG" ]] || { echo "library path escaped PRESS_HOME" >&2; exit 1; }
fi

MANUSCRIPTS_DIR=""
if [[ -d "$PRESS_HOME/manuscripts/$SAFE_SLUG" ]]; then
  [[ ! -L "$PRESS_HOME/manuscripts" && ! -L "$PRESS_HOME/manuscripts/$SAFE_SLUG" ]] || { echo "refusing symlink under PRESS_HOME/manuscripts" >&2; exit 1; }
  MANUSCRIPTS_DIR="$(cd "$PRESS_HOME/manuscripts/$SAFE_SLUG" && pwd -P)"
  [[ "$MANUSCRIPTS_DIR" == "$PRESS_HOME/manuscripts/$SAFE_SLUG" ]] || { echo "manuscripts path escaped PRESS_HOME" >&2; exit 1; }
fi

if [[ -z "$LIBRARY_DIR" && -z "$MANUSCRIPTS_DIR" ]]; then
  echo "nothing to backup for $SAFE_SLUG" >&2
  exit 0
fi

umask 077
BACKUP_DIR="/tmp/printing-press"
if [[ -L "$BACKUP_DIR" ]]; then
  echo "refusing symlink backup dir: $BACKUP_DIR" >&2
  exit 1
fi
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

TS=$(date -u +%Y%m%dT%H%M%SZ)
ZIP_PATH="$BACKUP_DIR/${SAFE_SLUG}-${TS}.zip"

# Stage in a temp dir so the zip preserves the relative layout users
# would need to restore by hand: library/<api>/ and manuscripts/<api>/.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

if [[ -n "$LIBRARY_DIR" ]]; then
  mkdir -p "$STAGE/library"
  cp -R "$LIBRARY_DIR" "$STAGE/library/"
fi
if [[ -n "$MANUSCRIPTS_DIR" ]]; then
  mkdir -p "$STAGE/manuscripts"
  cp -R "$MANUSCRIPTS_DIR" "$STAGE/manuscripts/"
fi

(cd "$STAGE" && zip -qr "$ZIP_PATH" .)
chmod 600 "$ZIP_PATH"
echo "$ZIP_PATH"
