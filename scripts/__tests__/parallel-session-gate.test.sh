#!/bin/bash
#
# Shell test for scripts/parallel-session-gate.sh (PreToolUse) and
# scripts/parallel-session-detect.sh (SessionStart).
#
# Run from repo root: bash scripts/__tests__/parallel-session-gate.test.sh
# Exit 0 = all tests pass; exit 1 = at least one failed.
#
# WHY THIS EXISTS. On 2026-11-30 a session was wedged: after a /compact,
# SessionStart fired with cwd already inside .claude/worktrees/<id>, the
# detector wrote its marker at the WORKTREE's toplevel, and the gate, which
# tested "$(git rev-parse --show-toplevel)/.claude/worktrees/*" (the worktree
# itself, so never a match), denied every tool. EnterWorktree to the current
# directory errors, so nothing short of deleting the marker by hand got out.
#
# Each case builds a real repo plus a real linked worktree under
# .claude/worktrees/, so git's own answers for --show-toplevel and
# --git-common-dir are what the hooks see. The detector's peer discovery
# (pgrep, lsof) is stubbed on PATH so a "peer" exists without a second claude.

set -u

# Under git's pre-push hook, GIT_DIR and friends beat `git -C` and would aim
# every git call below at the repo being pushed. Strip them first (see the
# provision suite for the 2026-10-12 incident this prevents).
while IFS= read -r v; do unset "$v"; done < <(env | sed -n 's/^\(GIT_[A-Z_]*\)=.*/\1/p')

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
GATE="$SCRIPTS/parallel-session-gate.sh"
DETECT="$SCRIPTS/parallel-session-detect.sh"
[ -f "$GATE" ] || { echo "fatal: gate not found at $GATE"; exit 2; }
[ -f "$DETECT" ] || { echo "fatal: detect not found at $DETECT"; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "fatal: jq required"; exit 2; }

PASS=0
FAIL=0
ROOT=$(mktemp -d -t gate-test.XXXXXX)
ROOT=$(cd "$ROOT" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

ok()  { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; }

SID="sess-1234"

# make_repo <name>: sets MAIN (main checkout) and WT (linked worktree at
# $MAIN/.claude/worktrees/wt), each with a .claude/ directory.
make_repo() {
  MAIN="$ROOT/$1"
  WT="$MAIN/.claude/worktrees/wt"
  mkdir -p "$MAIN/.claude"
  git -C "$MAIN" init -q
  echo x > "$MAIN/f"
  git -C "$MAIN" add f
  git -C "$MAIN" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m init
  git -C "$MAIN" worktree add -q -b wt "$WT" 2>/dev/null
  mkdir -p "$WT/.claude"
}

# gate <cwd> <tool>: prints the gate's stdout (empty = allow).
gate() {
  jq -n --arg s "$SID" --arg c "$1" --arg t "$2" '{session_id:$s, cwd:$c, tool_name:$t}' | bash "$GATE"
}

decision() {
  if [ -z "$1" ]; then echo allow; else jq -r '.hookSpecificOutput.permissionDecision // "allow"' <<<"$1"; fi
}

echo "== gate"

# (a) Marker inside the worktree + worktree cwd: allow, and the marker is gone.
make_repo a
echo '{}' > "$WT/.claude/parallel-isolation-required-$SID"
out=$(gate "$WT" Bash)
[ "$(decision "$out")" = "allow" ] && ok "worktree marker + worktree cwd: allow" || bad "worktree marker + worktree cwd: got $(decision "$out") ($out)"
[ ! -f "$WT/.claude/parallel-isolation-required-$SID" ] && ok "stale worktree marker removed" || bad "stale worktree marker still present"

# Same, from a subdirectory of the worktree.
echo '{}' > "$WT/.claude/parallel-isolation-required-$SID"
mkdir -p "$WT/sub"
out=$(gate "$WT/sub" Read)
[ "$(decision "$out")" = "allow" ] && ok "worktree marker + worktree subdir cwd: allow" || bad "worktree subdir: got $(decision "$out")"

# Main-checkout marker + worktree cwd: allow, and the main marker is retired.
echo '{}' > "$MAIN/.claude/parallel-isolation-required-$SID"
out=$(gate "$WT" Bash)
[ "$(decision "$out")" = "allow" ] && ok "main marker + worktree cwd: allow" || bad "main marker + worktree cwd: got $(decision "$out")"
[ ! -f "$MAIN/.claude/parallel-isolation-required-$SID" ] && ok "main marker retired from worktree" || bad "main marker still present"

# (b) Marker in the main checkout + primary cwd: deny.
make_repo b
echo '{}' > "$MAIN/.claude/parallel-isolation-required-$SID"
out=$(gate "$MAIN" Bash)
[ "$(decision "$out")" = "deny" ] && ok "main marker + primary cwd: deny" || bad "main marker + primary cwd: got $(decision "$out") ($out)"
[ -f "$MAIN/.claude/parallel-isolation-required-$SID" ] && ok "marker kept while not isolated" || bad "marker removed while not isolated"

# Primary subdirectory is still the primary.
mkdir -p "$MAIN/sub"
out=$(gate "$MAIN/sub" Edit)
[ "$(decision "$out")" = "deny" ] && ok "main marker + primary subdir cwd: deny" || bad "primary subdir: got $(decision "$out")"

# EnterWorktree is the way out.
out=$(gate "$MAIN" EnterWorktree)
[ "$(decision "$out")" = "allow" ] && ok "EnterWorktree allowed while gated" || bad "EnterWorktree: got $(decision "$out")"

# No marker anywhere: allow.
rm -f "$MAIN/.claude/parallel-isolation-required-$SID"
out=$(gate "$MAIN" Bash)
[ "$(decision "$out")" = "allow" ] && ok "no marker: allow" || bad "no marker: got $(decision "$out")"

# Outside a git repo: fail open.
mkdir -p "$ROOT/nogit"
out=$(gate "$ROOT/nogit" Bash)
[ "$(decision "$out")" = "allow" ] && ok "not a git repo: allow" || bad "not a git repo: got $(decision "$out")"

echo "== detect"

# Stub peer discovery: pgrep reports one pid, lsof reports $PEER_CWD as its cwd.
STUB="$ROOT/stub-bin"
mkdir -p "$STUB"
cat > "$STUB/pgrep" <<'EOF'
#!/bin/bash
echo 999999
EOF
cat > "$STUB/lsof" <<'EOF'
#!/bin/bash
echo "p999999"
echo "n$PEER_CWD"
EOF
chmod +x "$STUB/pgrep" "$STUB/lsof"

detect() {
  jq -n --arg s "$SID" --arg c "$1" '{session_id:$s, cwd:$c}' | PEER_CWD="$2" PATH="$STUB:$PATH" bash "$DETECT"
}

# Control: from the primary, with a peer in the primary, the marker IS written
# at the main checkout. Proves the stubbed peer is seen, so the absence below
# means something.
make_repo d
out=$(detect "$MAIN" "$MAIN")
[ -f "$MAIN/.claude/parallel-isolation-required-$SID" ] && ok "control: primary cwd + peer writes the marker in main" || bad "control: no marker written in main ($out)"
rm -f "$MAIN/.claude/parallel-isolation-required-$SID"

# (c) From a worktree cwd, with a peer in the same worktree (the
# SessionStart:compact case): no marker anywhere, no context injected.
out=$(detect "$WT" "$WT")
[ ! -f "$WT/.claude/parallel-isolation-required-$SID" ] && ok "worktree cwd: no marker in the worktree" || bad "worktree cwd: marker written in the worktree"
[ ! -f "$MAIN/.claude/parallel-isolation-required-$SID" ] && ok "worktree cwd: no marker in main" || bad "worktree cwd: marker written in main"
[ -z "$out" ] && ok "worktree cwd: no isolation context injected" || bad "worktree cwd: emitted $out"

# A stale worktree marker from an older detector is retired at SessionStart.
echo '{}' > "$WT/.claude/parallel-isolation-required-$SID"
detect "$WT" "$WT" >/dev/null
[ ! -f "$WT/.claude/parallel-isolation-required-$SID" ] && ok "worktree cwd: stale worktree marker retired" || bad "worktree cwd: stale marker left"

echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
