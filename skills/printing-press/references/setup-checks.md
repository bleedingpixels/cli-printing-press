# Setup Checks

Post-contract checks the skill must run after executing the bash setup contract block in [phases/01-preflight.md](../phases/01-preflight.md). These handle the contract output signals: `[setup-error]`, optional `[local-binary-stale]` / `[local-binary-rebuilt]` repo-mode rebuild markers, `[go-toolchain-old]`, `[low-disk]`, `[repo-upgrade-available]`, the always-emitted `PRINTING_PRESS_BIN=<abs-path>` and `PRESS_REPO_MODE=<true|false>` markers, the global open-agent-skills freshness check, `[binary-below-min]`, `[skill-stale]`, `[upgrade-required]`, `[upgrade-available]`, `[browser-tools-missing]`, and optional `[binary-shadow]` advisory.

Apply these in order. The preamble below runs unconditionally; each numbered section after it is conditional — do nothing if its trigger isn't present.

## Preamble: Capture the absolute binary path (unconditional)

Before applying any numbered section below, capture the `PRINTING_PRESS_BIN=<absolute path to the binary>` line the contract emitted to stdout. Every generator invocation referenced anywhere below — including the `version --json` calls in sections 4 and 5 — must be made using that absolute path (substitute the captured value, not the literal `$PRINTING_PRESS_BIN` token). Later Bash tool calls open fresh shells where bare `cli-printing-press` or legacy bare `printing-press` resolves against the user's default `PATH`, and a stale globally-installed binary (`$HOME/go/bin/cli-printing-press` from an earlier install, a Homebrew copy, etc.) or the public catalog installer can silently shadow the local repo build the contract selected. Using the absolute path without mutating `PATH` eliminates the shadow.

Also capture `PRESS_REPO_MODE=<true|false>`. When it is `true`, the current session is running from a repo checkout/plugin-dir and should use the checkout's skill files, not mutate the user's global skill install as part of this run. When it is `false`, run the global open-agent-skills freshness check in section 3, but treat a missing global open-agent-skills entry as a non-blocking signal that this skill may have been loaded from another install surface.

If `PRINTING_PRESS_BIN` was emitted as an empty value (`PRINTING_PRESS_BIN=`), the contract was unable to resolve a binary; this should have already been surfaced as `[setup-error]` (handled in section 1 below). Treat an empty value here as a setup-error fallback and stop.

This rule applies to *all* generator command references in the rest of this document. Where sections below write `cli-printing-press version --json` or similar, read that as shorthand for `<PRINTING_PRESS_BIN> version --json` with the captured value substituted.

## 1. Refusal: missing prerequisite

If the setup contract output contains a line starting with `[setup-error]`, a required prerequisite or environment floor is missing (for example: the cli-printing-press binary, the phase-receipt helper required by this skill, the Go toolchain, an old Go toolchain under `GOTOOLCHAIN=local`, an incomplete Go standard library, or critically low disk space) and the contract has already exited non-zero.

**Stop the skill immediately.** Do not proceed to research, generation, or any other work. Surface the message the contract printed (it includes the exact install command or download URL) verbatim to the user.

The user must install the missing prerequisite in their terminal before re-running. Do not offer to auto-install — the README's install flow is the source of truth for the binary, and silent auto-install hides failure modes (network, wrong GOPATH, no Go toolchain) inside an opaque skill invocation.

If the contract output contains `[local-binary-stale]` followed by `[local-binary-rebuilt]`, continue setup. The repo-mode local binary was older than the checked-out source version and the contract rebuilt it before emitting `PRINTING_PRESS_BIN`. If `[local-binary-stale]` is followed by `[setup-error]`, this section's refusal rule applies.

## 1.5. Environment advisories

If the setup contract output contains a line starting with `[go-toolchain-old]`, the installed `go` is older than the toolchain used to build the resolved `cli-printing-press` binary. Parse the follow-up lines:

- `PRESS_GO_INSTALLED=<installed Go version>`
- `PRESS_GO_REQUIRED=<binary build Go version>`

This is advisory by default because `GOTOOLCHAIN=auto` may download and use the required toolchain on the first Go command. Tell the user the later Go quality gates may download Go `<required>` or fail if the environment is offline or toolchain downloads are blocked. Do not stop the skill unless the setup contract also emitted `[setup-error]`.

If the setup contract output contains a line starting with `[low-disk]`, the volume holding `PRINTING_PRESS_HOME` has less than the warning threshold free. Parse the follow-up lines:

- `PRESS_DISK_PATH=<checked path>`
- `PRESS_DISK_AVAIL_KB=<available KiB>`
- `PRESS_DISK_WARN_KB=<warning threshold KiB>`

This is advisory. Tell the user the current run may need several GiB for generated files, Go build cache, module downloads, or repository clones. Continue unless the setup contract also emitted `[setup-error]`. The thresholds can be tuned for small runners with `PRINTING_PRESS_DISK_WARN_KB` and `PRINTING_PRESS_DISK_FAIL_KB`; invalid threshold values make the disk probe skip silently.

## 2. Interactive repo upgrade prompt

If the setup contract output contains a line starting with `[repo-upgrade-available]`, parse the follow-up lines:

- `PRESS_REPO_DIR=<absolute repo path>`
- `PRESS_REPO_HEAD=<current HEAD sha>`
- `PRESS_REPO_MAIN=<origin/main sha>`

Then ask the user via `AskUserQuestion` before continuing setup:

- **question:** `"origin/main has newer Printing Press changes. Pull the latest main now? After this, reload the skill with /reload-plugin."`
- **header:** `"Update repo"`
- **multiSelect:** `false`
- **options:**
  1. **Yes — pull main** — `"Run git pull --ff-only origin main in the Printing Press repo, then stop so you can reload the skill."`
  2. **Skip — keep current checkout** — `"Continue with the current checkout."`

If the user picks **Yes**, run:

```bash
git -C "$PRESS_REPO_DIR" pull --ff-only origin main
```

After it completes, tell the user:

> "Updated the Printing Press checkout. Run `/reload-plugin`, then re-run `/printing-press` so the refreshed skill and rebuilt local binary are used."

Then stop the skill immediately. Do not continue the current run, because the skill text that is executing may now be stale.

If the pull fails, surface the failure to the user and continue with the current checkout. Do not attempt a non-fast-forward merge, rebase, reset, stash, or branch switch from the skill preflight.

If the user picks **Skip**, record the skipped target SHA so the same update is not prompted again:

```bash
PRESS_HOME="${PRINTING_PRESS_HOME:-$HOME/printing-press}"
mkdir -p "$PRESS_HOME"
printf "last_check=%s\nmode=repo\nskipped_repo_main=%s\n" "$(date +%s)" "$PRESS_REPO_MAIN" > "$PRESS_HOME/.version-check"
```

Prompt again only when `origin/main` advances to a different SHA.

If no `[repo-upgrade-available]` line was emitted, skip this section entirely.

## 3. Global open-agent-skills freshness guidance

Do **not** automatically run `skills update` or remote installer scripts during preflight. Skill updates are a manual, user-initiated step outside preflight so preflight never downloads or executes unverified remote code.

If `PRESS_REPO_MODE=true`, skip this section entirely: the repo checkout is the source of truth for skill files in that mode.

If `PRESS_REPO_MODE=false` and the user explicitly asks how to install or update the global Printing Press skills, provide these manual commands for them to review and run in their terminal (or after cloning and inspecting the fork):

```text
# PRINTING_PRESS_SKILL_UPDATE_START
# Clone and inspect first, then install from the local checkout:
#   git clone --depth 1 https://github.com/bleedingpixels/cli-printing-press.git
#   bash cli-printing-press/scripts/install.sh --skills-only
# Or update specific installed skills manually via bunx skills:
printing-press
printing-press-amend
printing-press-import
printing-press-output-review
printing-press-polish
printing-press-publish
printing-press-reprint
printing-press-retro
printing-press-score
# PRINTING_PRESS_SKILL_UPDATE_END
```

Never mutate global skill files automatically during a run.

## 4. Min-binary-version compatibility

The setup contract compares the installed binary to this skill's `min-binary-version` on every run, before the `.version-check` TTL block. It uses the local `version --json` the contract already ran. It does not read `.version-check`, run `go list`, or fetch `supported-versions.txt`. A fresh cache must not skip it. This is the compatibility floor, not the advisory `[upgrade-available]` freshness check.

If the setup contract output contains a line starting with `[binary-below-min]`, parse:

- `PRESS_BINARY_INSTALLED=<installed version>`
- `PRESS_BINARY_REQUIRED=<min-binary-version declared by this skill>`

**Stop the skill immediately.** Do not proceed to research, generation, scoring, publishing, or any later phase. There is **no skip-and-continue**. The contract has already exited non-zero, before the `[repo-upgrade-available]` prompt, so surface the update instructions below instead of waiting for that prompt.

When `PRESS_REPO_MODE=true`, tell the user to update the printing-press checkout and rebuild its local binary. `<repo>` is that checkout root: the directory the setup contract calls `_scope_dir` (the git toplevel that contains `cmd/cli-printing-press` and `go.mod`). The contract's printed `git -C` lines already expand that path. Do not use the directory that contains `PRINTING_PRESS_BIN`. When the checkout has no executable local binary, `PRINTING_PRESS_BIN` is a global install, and that directory is something like `~/go/bin`.

```bash
git -C "<repo>" pull --ff-only origin main
(cd "<repo>" && go build -o ./cli-printing-press ./cmd/cli-printing-press)
```

After both commands succeed, tell the user to re-run `/printing-press`. If the pull is not a fast-forward, surface the failure. Do not merge, rebase, reset, stash, or switch branches. `go install` leaves this checkout binary unchanged, so the next run selects it again and stops.

When `PRESS_REPO_MODE=false`, tell the user:

> "cli-printing-press binary v\<installed\> is older than the minimum required v\<required\>. Rebuild from a verified checkout or install pinned v4.36.2 (`go install github.com/mvanhorn/cli-printing-press/v4/cmd/cli-printing-press@v4.36.2`) to update."

If the marker is absent, still compare this skill's YAML frontmatter `min-binary-version` to `<PRINTING_PRESS_BIN> version --json` (the absolute path from the preamble, not bare `cli-printing-press` or legacy bare `printing-press`). That command is local. If the installed binary is older, stop the same way and give the instructions for the captured `PRESS_REPO_MODE`. Skip the fallback only when `version --json` does not parse.

## 4.25. Skill-too-old-for-binary (skill drift) hard gate

This is the reverse of section 4. `min-binary-version` stops a skill that is newer than the binary. This section stops a **skill that is older than the binary** — the case where an upgraded binary still runs a frozen `version: 2.0.0` install whose Phase 1 text calls deleted commands.

Apply these in order:

1. If the setup contract output contains a line starting with `[skill-stale]`, parse:

   - `PRESS_SKILL_INSTALLED=<skill version declared by the running skill>`
   - `PRESS_SKILL_REQUIRED=<min_skill_version this binary expects>`
   - `PRESS_SKILL_REINSTALL=<skills-only install command>`

   **Stop the skill immediately.** Do not proceed to research, generation, scoring, publishing, or any later phase. The running skill text is older than this binary's floor; continuing would follow obsolete instructions. Tell the user:

   > "printing-press skill v\<installed\> is older than cli-printing-press binary v\<binary\> expects (>= \<required\>). Reinstall the skills, then restart the agent session before re-running /printing-press."

   Then give them the `PRESS_SKILL_REINSTALL` command (the skills-only installer). There is **no skip-and-continue**.

2. Independently, read this skill's YAML frontmatter `version:` field and parse `min_skill_version` from `<PRINTING_PRESS_BIN> version --json`. Compare using semver. If the frontmatter version is missing or lower than `min_skill_version`, treat it as `[skill-stale]` even if the contract did not emit the marker (older binaries omit `min_skill_version` — skip this comparison when the field is absent). Same stop, same reinstall path, no skip.

A current skill/binary pair emits no `[skill-stale]` marker, no stderr warning from `version --json`, and no extra human-facing output from this section.

If `<PRINTING_PRESS_BIN> version --json` printed a `warning:` about an installed skill in a well-known location (`~/.claude/skills/printing-press` or similar) whose `version:` is below `min_skill_version`, treat that as `[skill-stale]` too: the binary discovered a stale on-disk copy that this session may be executing. Stop and reinstall as above.

## 4.5. Required-minimum (currency floor) hard gate

If the setup contract output contains a line starting with `[upgrade-required]`, the installed binary is below the **currently supported** local minimum (`supported-versions.txt` in the verified repo checkout). Parse the follow-up lines:

- `PRESS_REQUIRED_MIN=<minimum supported version>`
- `PRESS_REQUIRED_INSTALLED=<installed version>`
- `PRESS_REQUIRED_REASON=<one-line reason>`

This is a hard gate. Do not proceed to research, generation, scoring, publishing, or any other workflow on a binary below the floor. Offer an explicit choice via `AskUserQuestion` before continuing:

- **question:** `"printing-press v<installed> is below the minimum supported v<minimum>. <reason> Rebuild or install v<minimum>+ now?"`
- **header:** `"Update required"`
- **multiSelect:** `false`
- **options:**
  1. **Yes — rebuild/install pinned release** — `"Rebuild from the verified repo checkout or install pinned v4.36.2."`
  2. **Cancel** — `"Stop the run; do not generate on a binary below the supported floor."`

If the user picks **Yes**, rebuild in the verified repo checkout (`(cd "$_scope_dir" && go build -o ./cli-printing-press ./cmd/cli-printing-press)`) or install pinned `v4.36.2`:

```bash
go install github.com/mvanhorn/cli-printing-press/v4/cmd/cli-printing-press@v4.36.2
```

Then **re-resolve `PRINTING_PRESS_BIN`** exactly as section 5 describes (the new binary may land at a different path than the one the contract captured), confirm with `<PRINTING_PRESS_BIN> version --json`, tell the user `"Upgraded to v<new>."`, and continue this run with the upgraded binary.

If the user picks **Cancel**, stop the skill immediately. Unlike section 5's `[upgrade-available]` advisory, there is **no skip-and-continue** — below the floor the only paths are upgrade or abort.

If the upgrade command fails (network, auth, missing Go toolchain), surface the failure and stop. Do not fall back to generating on the below-floor binary.

If no `[upgrade-required]` line was emitted, skip this section entirely.

## 5. Interactive standalone binary upgrade prompt

If the setup contract output contains a line starting with `[upgrade-available]`, parse the two follow-up lines for the version values:

- `PRESS_UPGRADE_AVAILABLE=<latest>`
- `PRESS_UPGRADE_INSTALLED=<installed>`

Then ask the user via `AskUserQuestion` before continuing setup:

- **question:** `"printing-press v<latest> is available (you have v<installed>). Upgrade now? Takes about 10 seconds."`
- **header:** `"Update available"`
- **multiSelect:** `false`
- **options:**
  1. **Yes — install pinned release** — `"Install pinned v4.36.2 and use it for this session."`
  2. **Skip — keep current version** — `"Continue with the current binary."`

If the user picks **Yes**, run:

```bash
go install github.com/mvanhorn/cli-printing-press/v4/cmd/cli-printing-press@v4.36.2
```

After `go install` completes, **re-resolve `PRINTING_PRESS_BIN`** before confirming. `go install` writes to `$(go env GOBIN)` if set, otherwise `$(go env GOPATH)/bin` — which may not be the same path the contract originally captured (e.g. when the pre-upgrade binary was the legacy `/opt/homebrew/bin/printing-press` or `/usr/local/bin/printing-press`, the new binary lives at `$GOPATH/bin/cli-printing-press` and the old one is unchanged). Run this re-resolution in a single Bash call so its stdout becomes the new captured value:

```bash
_gobin="$(go env GOBIN 2>/dev/null)"
[ -z "$_gobin" ] && _gobin="$(go env GOPATH 2>/dev/null)/bin"
if [ -x "$_gobin/cli-printing-press" ]; then
  echo "PRINTING_PRESS_BIN=$_gobin/cli-printing-press"
elif command -v cli-printing-press >/dev/null 2>&1; then
  echo "PRINTING_PRESS_BIN=$(command -v cli-printing-press)"
elif [ -x "$_gobin/printing-press" ] && "$_gobin/printing-press" version --json >/dev/null 2>&1; then
  echo "PRINTING_PRESS_BIN=$_gobin/printing-press"
else
  echo "PRINTING_PRESS_BIN=$(command -v cli-printing-press 2>/dev/null || true)"
fi
```

Capture the new `PRINTING_PRESS_BIN=<abs-path>` value and use it for every subsequent generator invocation in the rest of this run, overriding the value captured in the preamble. Then confirm with `<PRINTING_PRESS_BIN> version --json` and tell the user `"Upgraded to v<new>."` **Continue this current setup run with the freshly installed binary on disk — do not stop, do not reload the session, do not skip the remaining checks (min-binary-version compatibility, etc.).** Skill freshness was already handled by section 3, so this binary-only update does not require a session restart.

If the upgrade command fails (network error, auth error, etc.), surface the failure to the user and continue with the current binary — do not block the run on a failed upgrade. The user can re-run later.

If no `[upgrade-available]` line was emitted, skip this section entirely.

## 6. Interactive browser-sniff backend install prompt

If the setup contract output contains a line starting with `[browser-tools-missing]`, parse the follow-up lines:

- `PRESS_BROWSER_USE_MISSING=<true|false>`
- `PRESS_AGENT_BROWSER_MISSING=<true|false>`

Then ask the user via `AskUserQuestion` before continuing setup. The prompt fires every run when either tool is missing — there is no decline cache. Re-prompting is intentional: browser-use and agent-browser are the preferred Phase 1.7 backends, and mid-flight install gates during generation are more disruptive than one short preflight prompt.

- **question** (compose based on which are missing — pick the matching row):
  - Both missing: `"browser-use and agent-browser are not installed. These are the preferred Phase 1.7 browser-sniff backends — broadly useful for future runs and avoids mid-flight install prompts. (chrome-MCP is a narrow-case fallback, not a substitute.) Install now?"`
  - Only `browser-use` missing: `"browser-use is not installed. It is the preferred Phase 1.7 browser-sniff primary backend — broadly useful for future runs and avoids mid-flight install prompts. Install now?"`
  - Only `agent-browser` missing: `"agent-browser is not installed. It is the secondary browser-sniff backend (used for cookie capture from running Chrome) — broadly useful for future runs and avoids mid-flight install prompts. Install now?"`
- **header:** `"Browser-sniff backends"`
- **multiSelect:** `false`
- **options:** compose based on which are missing — see below.

**Option composition.**

- Both missing → (1) **Install both** (Recommended), (2) **Install browser-use only**, (3) **Install agent-browser only**, (4) **Skip for this run**.
- Only `browser-use` missing → (1) **Install browser-use** (Recommended), (2) **Skip for this run**.
- Only `agent-browser` missing → (1) **Install agent-browser** (Recommended), (2) **Skip for this run**.

If the user wants to install missing backends, display the manual installation commands below for the user to run in their own terminal rather than auto-installing packages from inside the skill:

**Manual install commands (for the user):**

For `browser-use`:

```text
# Use `uv tool install` (not `uv pip install`). `uv pip install` targets the
# active venv and won't put the binary in PATH outside it; `uv tool install`
# creates an isolated env and symlinks the entry-point into `~/.local/bin`.
uv tool install browser-use
```

For `agent-browser`:

```text
brew install agent-browser
# or with bun/node:
bun add -g agent-browser
```

After installing `agent-browser`, complete its browser-binary setup as a user-run step:

```text
! agent-browser install
```

The leading `!` is intentional: surface the command for the user to run manually instead of invoking it through the agent's shell tool. Do not treat `command -v agent-browser` alone as a complete install. Only do this post-install step when this section just installed `agent-browser`; if `PRESS_AGENT_BROWSER_MISSING=false`, skip redundant setup for the already-present binary. If the user declines the manual step, it fails, or completion is unclear, do not run it through the agent shell; if a later browser-sniff step reports missing browser binaries, surface `! agent-browser install` then. If `PRESS_AGENT_BROWSER_MISSING=false`, do not require post-install confirmation for the already-installed binary.

Never auto-run package managers (`pip`, `npm`, `uv`, `brew`) without explicit user-executed installation or direct consent. Wait for the user to confirm installation (verify with `command -v browser-use` / `command -v agent-browser`) or choose **Skip for this run**.

If the user picks **Skip for this run**, continue without prompting further this run. The decision is not cached — the prompt re-fires on the next run if the tool is still missing.

If no `[browser-tools-missing]` line was emitted, skip this section entirely.

## 7. Optional shadow advisory

If the setup contract output contains a line starting with `[binary-shadow]`, parse the follow-up lines:

- `PRESS_BIN_LOCAL_VERSION=<version reported by the local build>`
- `PRESS_BIN_GLOBAL_VERSION=<version reported by the differing global on PATH>`
- `PRESS_BIN_GLOBAL_PATH=<absolute path to the differing global>`

Surface a single-line note to the user before continuing — informational only, do not prompt:

> "Note: a global printing-press v`<global>` is installed at `<path>` but the local repo build is v`<local>`. This run will use the local build (the absolute path the preflight selected); the global is unchanged."

Then continue. Do not modify or remove the global. The note exists so the user can reconcile the divergence on their own time (typically by rebuilding from the checkout or installing a pinned release once they want the new version everywhere).

If no `[binary-shadow]` line was emitted, skip the advisory and continue.
