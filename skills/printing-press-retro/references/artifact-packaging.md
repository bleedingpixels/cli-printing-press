# Artifact Packaging and Local Archive

Read this file during Phase 6, Step 1 (packaging) and Step 3 (saving locally).

Steps 1-4 run during Phase 6 Step 1 to prepare artifacts locally.
Step 5 runs during Phase 6 Step 3 **after the user confirms** they want to submit, saving scrubbed archives into a private `0700` local directory.
Step 6 (fallback handling) runs if Step 5 encounters errors.
Step 7 (cleanup) runs at the very end of Phase 6, after everything else is done.

**Cardinal rule:** Never modify the user's source directories. All operations work on
temporary copies. If anything fails, the user's manuscripts and library are untouched.

## Step 1: Create staging directory

```bash
STAGING_DIR=$(mktemp -d)
STAGING_MANUSCRIPTS="$STAGING_DIR/manuscripts"
STAGING_CLI_SOURCE="$STAGING_DIR/cli-source"
echo "Staging artifacts in $STAGING_DIR"
```

## Step 2: Copy artifacts to staging

Copy the manuscript run directory:

```bash
mkdir -p "$STAGING_MANUSCRIPTS"
cp -r "$RUN_DIR/." "$STAGING_MANUSCRIPTS/"
```

Copy the CLI source if available. Skip if `CLI_DIR` is empty (manuscripts-only mode):

```bash
if [ -n "$CLI_DIR" ] && [ -d "$CLI_DIR" ]; then
  mkdir -p "$STAGING_CLI_SOURCE"
  if command -v rsync >/dev/null 2>&1; then
    rsync -a \
      --exclude="$CLI_NAME" \
      --exclude="vendor/" \
      --exclude="go.sum" \
      --exclude=".git/" \
      --exclude="*.test" \
      --exclude="*.exe" \
      "$CLI_DIR/" "$STAGING_CLI_SOURCE/"
  else
    cp -r "$CLI_DIR/." "$STAGING_CLI_SOURCE/"
    rm -f "$STAGING_CLI_SOURCE/$CLI_NAME"
    rm -rf "$STAGING_CLI_SOURCE/vendor" "$STAGING_CLI_SOURCE/.git"
    rm -f "$STAGING_CLI_SOURCE/go.sum"
    find "$STAGING_CLI_SOURCE" \( -name "*.test" -o -name "*.exe" \) -delete 2>/dev/null
  fi
else
  echo "No CLI source directory available. Packaging manuscripts only."
  STAGING_CLI_SOURCE=""
fi
```

## Step 3: Scrub secrets

Read and apply [references/secret-scrubbing.md](references/secret-scrubbing.md) on
the staging copies. The scrub file expects `$STAGING_MANUSCRIPTS` and
`$STAGING_CLI_SOURCE` to be set.

If the post-scrub verification reports unresolved secrets, **do not proceed with upload**.
Save the zips locally and tell the user to review manually.

Initialize the upload gate before running the scrub, so skipped or failed
verification cannot accidentally enable a public upload:

```bash
SCRUB_VERIFIED=false
```

After applying all scrub layers, run the post-scrub verification block from
`references/secret-scrubbing.md`. Record success only when that block completes
with no unresolved findings (`FINAL_CHECK=false`):

```bash
if [ "${FINAL_CHECK:-true}" = false ]; then
  SCRUB_VERIFIED=true
else
  echo "Upload blocked: post-scrub verification found unresolved findings or did not run."
fi
```

## Step 4: Zip artifacts

```bash
MANUSCRIPTS_ZIP="$STAGING_DIR/$API_SLUG-manuscripts.zip"
CLI_SOURCE_ZIP=""

(cd "$STAGING_MANUSCRIPTS" && zip -r "$MANUSCRIPTS_ZIP" . -x "*.DS_Store") 2>/dev/null
echo "Manuscripts zip: $(du -h "$MANUSCRIPTS_ZIP" | cut -f1)"

if [ -n "$STAGING_CLI_SOURCE" ] && [ -d "$STAGING_CLI_SOURCE" ]; then
  CLI_SOURCE_ZIP="$STAGING_DIR/$API_SLUG-cli-source.zip"
  (cd "$STAGING_CLI_SOURCE" && zip -r "$CLI_SOURCE_ZIP" . -x "*.DS_Store") 2>/dev/null
  echo "CLI source zip: $(du -h "$CLI_SOURCE_ZIP" | cut -f1)"
fi
```

## Step 5: Save scrubbed archives locally (no external upload)

Never upload manuscript archives or source code to anonymous third-party file hosts. Save the scrubbed artifacts into a private (`0700`) local directory so the user can inspect and manually attach them to any GitHub issue if desired:

```bash
LOCAL_RETRO_ARCHIVE_DIR="${PRINTING_PRESS_HOME:-$HOME/printing-press}/retros/$RUN_ID"
UPLOAD_FAILED=false

if [ "${SUBMISSION_CONFIRMED:-false}" != "true" ] || [ "${SCRUB_VERIFIED:-false}" != "true" ]; then
  echo "REFUSING archive export: explicit confirmation and successful secret-scrub verification are both required."
  UPLOAD_FAILED=true
else
  umask 077
  mkdir -p "$LOCAL_RETRO_ARCHIVE_DIR"
  chmod 700 "$LOCAL_RETRO_ARCHIVE_DIR"

  cp "$RETRO_PROOF_PATH" "$LOCAL_RETRO_ARCHIVE_DIR/" || UPLOAD_FAILED=true
  cp "$MANUSCRIPTS_ZIP" "$LOCAL_RETRO_ARCHIVE_DIR/" || UPLOAD_FAILED=true
  if [ -n "$CLI_SOURCE_ZIP" ] && [ -f "$CLI_SOURCE_ZIP" ]; then
    cp "$CLI_SOURCE_ZIP" "$LOCAL_RETRO_ARCHIVE_DIR/" || UPLOAD_FAILED=true
  fi
  chmod 600 "$LOCAL_RETRO_ARCHIVE_DIR"/* 2>/dev/null || true
  echo "Scrubbed retro artifacts saved locally: $LOCAL_RETRO_ARCHIVE_DIR"
fi
```

## Step 6: Handle local archive failure (R15)

If saving to `$LOCAL_RETRO_ARCHIVE_DIR` failed:

```bash
if [ "$UPLOAD_FAILED" = true ]; then
  LOCAL_ZIP_DIR="$RUN_DIR/proofs"
  cp "$MANUSCRIPTS_ZIP" "$LOCAL_ZIP_DIR/" 2>/dev/null
  cp "$CLI_SOURCE_ZIP" "$LOCAL_ZIP_DIR/" 2>/dev/null
  echo ""
  echo "Could not write scrubbed artifacts to $LOCAL_RETRO_ARCHIVE_DIR."
  echo "Local copies saved to: $LOCAL_ZIP_DIR/"
  echo "You can inspect or attach them manually to the GitHub issue."
fi
```

## Step 7: Cleanup

**Called by the SKILL.md at the end of Phase 6**, after issue creation, local saves,
and presenting results are all complete. Do not call this immediately after zipping —
the staging folder must stay alive for user review and upload.

```bash
rm -rf "$STAGING_DIR"
```

If cleanup fails (permissions, etc.), it's a temp directory — the OS will clean it up
eventually. Do not let cleanup failure block the rest of the workflow.

## Variables expected by this reference

| Variable | Set by | Contains |
|----------|--------|----------|
| `$RUN_DIR` | SKILL.md Phase 1 | Full path to the manuscript run directory |
| `$CLI_DIR` | SKILL.md Phase 1 | Full path to the CLI library directory |
| `$CLI_NAME` | SKILL.md guard rails | Binary name (e.g., `cal-com-pp-cli`) |
| `$API_SLUG` | SKILL.md guard rails | API slug (e.g., `cal-com`) |
| `$API_KEY_VALUE` | User session (optional) | The API key if provided during generation |

## Variables produced by this reference

| Variable | Contains |
|----------|----------|
| `$LOCAL_RETRO_ARCHIVE_DIR` | Private `0700` local directory holding the scrubbed retro doc and zips |
| `$SUBMISSION_CONFIRMED` | `true` only after the user selected Submit in Phase 6 Step 2; archive export is refused otherwise |
| `$SCRUB_VERIFIED` | `true` only when Step 3's post-scrub verification completed with no unresolved findings; archive export is refused otherwise |
| `$UPLOAD_FAILED` | `true` if local archive save failed, `false` otherwise |
| `$MANUSCRIPTS_ZIP` | Local path to manuscripts zip (in staging, deleted after cleanup) |
| `$CLI_SOURCE_ZIP` | Local path to CLI source zip (in staging, deleted after cleanup) |
