#!/bin/bash
#
# Parallel Session Gate (PreToolUse hook)
#
# Enforces the worktree-first contract when SessionStart detected a peer.
# This is the cwd-verify gate that closes the existing P0 anti-pattern
# (verify-worktree-cwd-isolation-does-not-silently-fail): we don't trust
# EnterWorktree to have actually moved cwd — we observe it.
#
# Decision flow:
#   - No marker file present? Allow (no peer, primary-checkout mode).
#   - Tool is EnterWorktree? Allow (this is the path out).
#   - Cwd is inside the main checkout's .claude/worktrees/, or in any linked
#     worktree? Allow + clean up the marker (main's and the worktree's own).
#   - Otherwise? Deny with systemMessage instructing EnterWorktree.
#
# Wire protocol (Claude Code PreToolUse):
#   stdin:  JSON with .session_id, .cwd, .tool_name, .tool_input, .hook_event_name
#   stdout: JSON {"hookSpecificOutput": {"permissionDecision": "allow|deny",
#                                        "hookEventName": "PreToolUse"},
#                 "systemMessage": "..."}
#   exit 0

set -e

if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi

INPUT=$(cat)
SESSION_ID=$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null)
CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null)
TOOL=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null)

[ -z "$SESSION_ID" ] || [ -z "$CWD" ] && exit 0

# Resolve where the session is, and where the main checkout is.
#
# TOPLEVEL is the working tree that contains cwd. Inside a linked worktree
# (/repo/.claude/worktrees/foo) that is the worktree itself, NOT /repo, so it
# cannot answer "is cwd inside /repo/.claude/worktrees/?": the answer would
# always be no. That was the bug fixed 2026-11-30: after a /compact,
# SessionStart wrote the marker inside the worktree, this gate looked for
# "$TOPLEVEL/.claude/worktrees/*" under the worktree itself, never matched,
# and denied every tool. EnterWorktree to the current directory errors, so
# the session was wedged until the marker was deleted by hand.
#
# MAIN is the main checkout: the parent of the shared git dir
# (--git-common-dir), the same from every worktree of the repo.
# Not in a git repo: allow (fail open).
TOPLEVEL=$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null) || exit 0
COMMON_DIR=$(git -C "$CWD" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || COMMON_DIR=""
case "$COMMON_DIR" in
  */.git) MAIN="${COMMON_DIR%/.git}" ;;
  *) MAIN="$TOPLEVEL" ;; # bare repo or git < 2.31: previous behaviour
esac
# git reports physical paths; the hook's cwd may pass through a symlink
# (/tmp -> /private/tmp). Compare physical to physical.
CWD_REAL=$(cd "$CWD" 2>/dev/null && pwd -P) || CWD_REAL="$CWD"

MARKER_NAME="parallel-isolation-required-$SESSION_ID"
MARKER_FILE="$MAIN/.claude/$MARKER_NAME"
# A marker at a linked worktree's own toplevel (written by an older detector,
# e.g. on SessionStart:compact inside the worktree) is stale by definition.
WT_MARKER_FILE=""
if [ "$TOPLEVEL" != "$MAIN" ]; then
  WT_MARKER_FILE="$TOPLEVEL/.claude/$MARKER_NAME"
fi

# No marker = no peer detected at SessionStart. Allow.
if [ ! -f "$MARKER_FILE" ] && { [ -z "$WT_MARKER_FILE" ] || [ ! -f "$WT_MARKER_FILE" ]; }; then
  exit 0
fi

# Marker present. Enforcement logic.

# Path 1: EnterWorktree call. This is the way out — let it through.
if [ "$TOOL" = "EnterWorktree" ]; then
  exit 0
fi

# Path 2: Already in a worktree. Cwd-verify gate says: trust observed state,
# not the tool's claim. The session is isolated when cwd is inside
# $MAIN/.claude/worktrees/, or when cwd's working tree is any linked worktree
# (its toplevel differs from the main checkout).
ISOLATED=0
case "$CWD_REAL/" in
  "$MAIN/.claude/worktrees/"*) ISOLATED=1 ;;
esac
if [ "$TOPLEVEL" != "$MAIN" ]; then
  ISOLATED=1
fi

if [ "$ISOLATED" = "1" ]; then
  # Isolation observed. Marker can be retired (PostToolUse normally does
  # this, but if we got here it means the marker survived — clean it.)
  rm -f "$MARKER_FILE" 2>/dev/null || true
  if [ -n "$WT_MARKER_FILE" ]; then
    rm -f "$WT_MARKER_FILE" 2>/dev/null || true
  fi
  exit 0
fi

# Path 3: Marker present, not EnterWorktree, not in a worktree. Deny.
SYSTEM_MSG="[parallel-isolation] This session has a peer claude attached to the same repo. Working in the canonical checkout would contaminate the peer's working tree. Call EnterWorktree first; subsequent tools will be allowed once cwd is inside .claude/worktrees/. (Marker: $MARKER_FILE)"

jq -n --arg msg "$SYSTEM_MSG" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny"
  },
  systemMessage: $msg
}'

exit 0
