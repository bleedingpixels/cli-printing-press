# Codex Delegation

> **When to read:** This file is referenced by Phase 3 and Phase 4 of the printing-press skill.
> Read it when `CODEX_MODE` is true to delegate code-writing and bug-fix tasks to Codex CLI.

Codex mode is opt-in: [preflight](../phases/01-preflight.md) sets `CODEX_MODE` from
the invocation arguments (`codex` or `--codex`, e.g. `/printing-press Discord codex`)
and clears it when the Codex CLI is missing or the run is already inside a Codex
sandbox. It moves pure code-writing off Claude and leaves judgment on it.

Use Codex for:
- writing store/data-layer code
- writing workflow commands
- fixing dead flags / dead code / path issues
- README cookbook edits

Keep on Claude:
- research and product positioning
- choosing which gaps matter
- verification results and ship decisions

**IMPORTANT:** Delegate via `echo "$CODEX_PROMPT" | codex exec --sandbox workspace-write -` in Bash. Never bypass sandbox or approval controls, and do NOT use the Skill tool with `codex:codex-cli-runtime` — that skill is only for the rescue subagent, not general delegation.

## Phase 3: Codex Delegation

When `CODEX_MODE` is true, delegate code-writing tasks to Codex CLI. Claude still decides WHAT to build and in what order. Codex does the hands — writing Go functions.

**Delegation loop for each priority task:**

1. **Decompose** the current priority level into discrete tasks (one per command/feature from the absorb manifest).

2. **For each task**, follow this delegation cycle:

   a. **Read context** — Read the relevant source files from the generated CLI to extract actual code for the prompt. Use `head -50`, `grep -A 20`, or `cat` to get real code, not descriptions.

   b. **Verify clean working tree** — Never run broad `git add -A && git stash` operations that sweep unrelated dirty state. Require a clean working tree and record the baseline commit + explicit `ALLOWED_FILES` list before delegating:
   ```bash
   cd "$PRESS_LIBRARY/<api>-pp-cli"
   if [ -n "$(git status --porcelain)" ]; then
     echo "Working tree in $PWD is not clean; commit or resolve local changes before Codex delegation." >&2
     false
   fi
   BASE_SHA=$(git rev-parse HEAD)
   ```

   c. **Assemble prompt** — Build a `CODEX_PROMPT` using the appropriate task type template (see below). Pass only the exact snippets needed for the task rather than dumping unrelated repository secrets or config.

   d. **Delegate (sandboxed)** — Pipe to Codex with workspace-write sandboxing (no approval/sandbox bypass flags):
   ```bash
   # Model and reasoning effort inherit from ~/.codex/config.toml. Do not pin -m / -c here.
   cd "$PRESS_LIBRARY/<api>-pp-cli" && printf '%s\n' "$CODEX_PROMPT" | codex exec \
     --sandbox workspace-write \
     -
   ```

   e. **Validate scope & require diff review before build/exec** — Do NOT trust writable completion marker files in the workspace. Verify process exit code `0`, verify a non-empty diff, and verify every modified/untracked file is strictly within the task's `ALLOWED_FILES` allowlist:
   ```bash
   cd "$PRESS_LIBRARY/<api>-pp-cli"
   CHANGED_FILES=$(git status --porcelain | awk '{print $NF}')
   if [ -z "$CHANGED_FILES" ]; then
     echo "codex produced an empty diff" >&2
     false
   fi
   # Compare CHANGED_FILES against ALLOWED_FILES; fail if any path is outside the allowlist.
   for f in $CHANGED_FILES; do
     if ! printf '%s\n' "$ALLOWED_FILES" | grep -Fxq "$f"; then
       echo "out-of-scope file modified by codex: $f" >&2
       false
     fi
   done
   git diff
   ```
   Present the `git diff` (and any new allowlisted file contents) to the user via `AskUserQuestion` for explicit approval **before** running `go build ./... && go vet ./...` or executing any generated code. Only after the user approves the diff:
   ```bash
   go build ./... && go vet ./...
   ```

   f. **On success** — Stage and commit only the approved allowlisted files (`git add -- <allowed-files>`), then set `CODEX_CONSECUTIVE_FAILURES=0`.

   g. **On failure** (non-zero Codex exit, empty diff, out-of-scope file, user rejects diff, build fails, or vet fails) — Revert only the task's changes without touching anything else:
   ```bash
   cd "$PRESS_LIBRARY/<api>-pp-cli" && git reset --hard "$BASE_SHA" && git clean -fd
   ```
   Increment `CODEX_CONSECUTIVE_FAILURES`. Claude implements this task directly (standard non-codex path).

   h. **Circuit breaker** — If `CODEX_CONSECUTIVE_FAILURES` reaches 3:
   ```bash
   echo "Codex disabled after 3 consecutive failures — completing in standard mode."
   CODEX_MODE=false
   ```
   All remaining tasks in Phase 3 (and Phase 4) use Claude directly.

3. **After each priority level**, run the same quality checks as non-codex mode (e.g., Priority 1 Review Gate).

**Task type prompt templates:**

All templates follow this structure. Paste ACTUAL CODE in the CURRENT CODE section — never descriptions of code.

All CONVENTIONS lists apply the empty-collection rule to every list-shaped
output: initialize empty result slices so JSON output is `[]`, not `null`.

**Store table task:**
```
TASK: Add <entity> table with Upsert and Search methods to the SQLite store.

FILES TO MODIFY:
- internal/store/store.go

CURRENT CODE (existing table pattern):
$(grep -A 30 "CREATE TABLE IF NOT EXISTS" internal/store/store.go | head -40)

EXPECTED CHANGE:
Create a new table for <entity> with columns: <fields from spec>.
Add Upsert<Entity>(ctx, item) and Search<Entity>(ctx, query) methods following the existing pattern.
Add FTS5 virtual table if entity has searchable text fields.

CONVENTIONS:
- Package: store
- Use the same CreateTable/Upsert/Search pattern as existing tables
- Error handling: return fmt.Errorf("upsert <entity>: %w", err)
- All table names are snake_case

CONSTRAINTS:
- Do NOT run git commit, git push, or git add
- Do NOT modify files outside internal/store/store.go
- Keep changes under 200 lines
- Do NOT run builds or execute generated code; the parent workflow validates after diff review.
```

**Workflow command task:**
```
TASK: Create the <command> subcommand for <api>-pp-cli.

FILES TO MODIFY:
- internal/cli/<command>.go (create new)
- internal/cli/root.go

CURRENT CODE (cobra command pattern from an existing command):
$(cat internal/cli/<existing-command>.go | head -60)

CURRENT CODE (root command registration):
$(grep -A 5 "AddCommand" internal/cli/root.go)

EXPECTED CHANGE:
Create a <command> command that:
<plain English description of what the command does, from the absorb manifest>

Must support: --json, --select, --compact, --limit, --dry-run (for mutations).
Must have realistic --help examples with domain-specific values.

CONVENTIONS:
- EMPTY-COLLECTION CONVENTION:
  When the command's primary output is a list/array/cluster, declare it
  as `results := make([]T, 0)` (not `var results []T`). Nil-slice marshals
  to JSON `null`, which breaks `jq '.[]'` agent pipelines; an initialized
  empty slice marshals to `[]` and lets downstream consumers iterate
  uniformly across empty and non-empty results.
- Package: cli
- Use cobra.Command pattern matching existing commands
- Error handling: return fmt.Errorf with context
- Progress output: fmt.Fprintf(os.Stderr, ...)
- Register with rootCmd.AddCommand in root.go

CONSTRAINTS:
- Do NOT run git commit, git push, or git add
- Do NOT modify files outside internal/cli/<command>.go and internal/cli/root.go
- Keep changes under 200 lines per file
- Do NOT run builds or execute generated code; the parent workflow validates after diff review.
```

**Transcendence command task:**
```
TASK: Create the <command> transcendence command — a compound query across local SQLite data.

FILES TO MODIFY:
- internal/cli/<command>.go (create new)
- internal/cli/root.go

CURRENT CODE (available store methods):
$(grep -E "^func \(db \*DB\)" internal/store/store.go | head -20)

CURRENT CODE (cobra pattern):
$(cat internal/cli/<existing-command>.go | head -40)

EXPECTED CHANGE:
Create a <command> command that:
<plain English description — what entities it joins, what insight it produces>

This command ONLY works because all data is in local SQLite.
Must support: --json, --select, --compact, --limit.

CONVENTIONS:
- EMPTY-COLLECTION CONVENTION:
  When the command's primary output is a list/array/cluster, declare it
  as `results := make([]T, 0)` (not `var results []T`). Nil-slice marshals
  to JSON `null`, which breaks `jq '.[]'` agent pipelines; an initialized
  empty slice marshals to `[]` and lets downstream consumers iterate
  uniformly across empty and non-empty results.
- Package: cli
- Query across tables using db methods, not raw SQL in CLI layer
- Format output as a table by default, JSON with --json

CONSTRAINTS:
- Do NOT run git commit, git push, or git add
- Do NOT modify files outside internal/cli/<command>.go and internal/cli/root.go
- Keep changes under 200 lines per file
- Do NOT run builds or execute generated code; the parent workflow validates after diff review.
```

## Phase 4: Codex Delegation (Fixes)

When `CODEX_MODE` is true, delegate each bug fix to Codex. The shipcheck tools themselves (dogfood, verify, scorecard) always run on Claude — they are Go binary executions. Only the CODE FIXES are delegated.

**For each bug identified from dogfood/verify/scorecard output:**

1. **Read the finding** — identify the exact file, the issue, and what needs to change.

2. **Read the code** — extract the actual broken code for context:
   ```bash
   grep -n -A 10 "<broken pattern or function name>" "$PRESS_LIBRARY/<api>-pp-cli/<file>"
   ```

3. **Verify clean working tree** before Codex writes:
   ```bash
   cd "$PRESS_LIBRARY/<api>-pp-cli"
   if [ -n "$(git status --porcelain)" ]; then
     echo "Working tree in $PWD is not clean; commit or resolve local changes before Codex delegation." >&2
     false
   fi
   BASE_SHA=$(git rev-parse HEAD)
   ```

4. **Assemble and delegate** using the fix prompt template:
   ```
   TASK: Fix <finding summary from dogfood/verify>.

   FILES TO MODIFY:
   - <exact file path>

   CURRENT CODE (the broken section):
   <actual code from the file — use grep -A or head/tail, not descriptions>

   BUG:
   <the dogfood/verify finding, verbatim>

   EXPECTED FIX:
   <plain English description of the correct behavior>

   CONSTRAINTS:
   - Do NOT run git commit, git push, or git add
   - Do NOT modify files outside the listed path
   - Keep changes under 50 lines
   - Do NOT run builds or execute generated code; the parent workflow validates after diff review.
   ```

   ```bash
   # Model and reasoning effort inherit from ~/.codex/config.toml. Do not pin -m / -c here.
   cd "$PRESS_LIBRARY/<api>-pp-cli" && printf '%s\n' "$CODEX_PROMPT" | codex exec \
     --sandbox workspace-write \
     -
   ```

5. **Validate scope & require diff review before build/exec** — verify exit code `0`, non-empty diff, and strict `ALLOWED_FILES` containment, present `git diff` to the user for explicit approval, then build and vet:
   ```bash
   cd "$PRESS_LIBRARY/<api>-pp-cli"
   CHANGED_FILES=$(git status --porcelain | awk '{print $NF}')
   if [ -z "$CHANGED_FILES" ]; then
     echo "codex produced an empty diff" >&2
     false
   fi
   for f in $CHANGED_FILES; do
     if ! printf '%s\n' "$ALLOWED_FILES" | grep -Fxq "$f"; then
       echo "out-of-scope file modified by codex: $f" >&2
       false
     fi
   done
   git diff
   ```
   After user approval of the diff:
   ```bash
   go build ./... && go vet ./...
   ```

6. **On success** — stage and commit the approved allowlisted files (`git add -- <allowed-files>`), reset `CODEX_CONSECUTIVE_FAILURES=0`.

7. **On failure** — revert only the task's changes (`git reset --hard "$BASE_SHA" && git clean -fd`), increment `CODEX_CONSECUTIVE_FAILURES`, Claude fixes this bug directly.

8. **Circuit breaker** — shares the same counter from Phase 3. If already disabled, all fixes use Claude.
