#!/bin/bash
#
# Setup a New Venture with Crane Infrastructure
#
# This script automates the setup of a new venture with all Crane infrastructure:
# - Creates GitHub repo with template structure
# - Creates standard labels and project board
# - Updates config/ventures.json venture registry (single source of truth)
# - Updates crane-watch with installation ID
# - Deploys to all dev machines
#
# Usage: ./scripts/setup-new-venture.sh <venture-code> <github-org> <installation-id>
# Example: ./scripts/setup-new-venture.sh xyz xyz-ventures 123456789
#
# Prerequisites:
# - gh CLI installed and authenticated
# - SSH access to dev machines (mbp27, think, mini)
# - GitHub App "Crane Relay" installed on org (get installation ID from settings)
#
# Manual Steps Required BEFORE Running:
# 1. Create GitHub organization (cannot be automated)
# 2. Install "Crane Relay" GitHub App on the org
# 3. Note the installation ID from app settings
#

set -e
set -o pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Script directory (for relative paths)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Parse arguments
VENTURE_CODE="${1:-}"
GITHUB_ORG="${2:-}"
INSTALLATION_ID="${3:-}"
DRY_RUN="${DRY_RUN:-false}"

# ============================================================================
# Validation
# ============================================================================

print_usage() {
  echo "Usage: $0 <venture-code> <github-org> <installation-id>"
  echo ""
  echo "Arguments:"
  echo "  venture-code     2-3 letter code (e.g., smd, dfg, ke)"
  echo "  github-org       GitHub organization name (e.g., smdurgan)"
  echo "  installation-id  GitHub App installation ID (from app settings)"
  echo ""
  echo "Environment Variables:"
  echo "  DRY_RUN=true     Preview actions without executing"
  echo ""
  echo "Example:"
  echo "  $0 xyz xyz-ventures 123456789"
  echo ""
  echo "Prerequisites:"
  echo "  1. Create GitHub org manually (cannot be automated)"
  echo "  2. Install 'Crane Relay' GitHub App on org"
  echo "  3. Get installation ID from GitHub App settings"
}

if [ -z "$VENTURE_CODE" ] || [ -z "$GITHUB_ORG" ] || [ -z "$INSTALLATION_ID" ]; then
  echo -e "${RED}Error: Missing required arguments${NC}"
  echo ""
  print_usage
  exit 1
fi

# Validate venture code format (2-3 lowercase letters)
if ! [[ "$VENTURE_CODE" =~ ^[a-z]{2,3}$ ]]; then
  echo -e "${RED}Error: Venture code must be 2-3 lowercase letters${NC}"
  echo "  Got: $VENTURE_CODE"
  exit 1
fi

# Validate installation ID format (numeric)
if ! [[ "$INSTALLATION_ID" =~ ^[0-9]+$ ]]; then
  echo -e "${RED}Error: Installation ID must be numeric${NC}"
  echo "  Got: $INSTALLATION_ID"
  exit 1
fi

# Check gh CLI
if ! command -v gh &> /dev/null; then
  echo -e "${RED}Error: gh CLI is required but not installed${NC}"
  echo "  Install: brew install gh"
  exit 1
fi

# Check gh authentication
if ! gh auth status &> /dev/null 2>&1; then
  echo -e "${RED}Error: gh CLI not authenticated${NC}"
  echo "  Run: gh auth login"
  exit 1
fi

# Check jq (needed for ventures.json update)
if ! command -v jq &> /dev/null; then
  echo -e "${RED}Error: jq is required but not installed${NC}"
  echo "  Install: brew install jq"
  exit 1
fi

# Derived values
CONSOLE_REPO="${VENTURE_CODE}-console"
VENTURE_CODE_UPPER=$(echo "$VENTURE_CODE" | tr '[:lower:]' '[:upper:]')
FULL_REPO="${GITHUB_ORG}/${CONSOLE_REPO}"

echo -e "${CYAN}==========================================${NC}"
echo -e "${CYAN}  New Venture Setup: ${VENTURE_CODE}${NC}"
echo -e "${CYAN}==========================================${NC}"
echo ""
echo -e "${BLUE}Venture Code:${NC}     $VENTURE_CODE"
echo -e "${BLUE}GitHub Org:${NC}       $GITHUB_ORG"
echo -e "${BLUE}Console Repo:${NC}     $CONSOLE_REPO"
echo -e "${BLUE}Installation ID:${NC}  $INSTALLATION_ID"
echo -e "${BLUE}Dry Run:${NC}          $DRY_RUN"
echo ""

if [ "$DRY_RUN" = "true" ]; then
  echo -e "${YELLOW}DRY RUN MODE - No changes will be made${NC}"
  echo ""
fi

# ============================================================================
# Helper Functions
# ============================================================================

run_cmd() {
  local desc="$1"
  shift

  echo -e "${BLUE}$desc${NC}"

  if [ "$DRY_RUN" = "true" ]; then
    echo -e "  ${YELLOW}[DRY RUN]${NC} $*"
    return 0
  fi

  if "$@"; then
    echo -e "  ${GREEN}Done${NC}"
    return 0
  else
    echo -e "  ${RED}Failed${NC}"
    return 1
  fi
}

# ============================================================================
# Step 1: Create GitHub Repository
# ============================================================================

echo -e "${CYAN}### Step 1: Create GitHub Repository${NC}"
echo ""

# Check if repo already exists
if gh repo view "$FULL_REPO" &> /dev/null 2>&1; then
  echo -e "${YELLOW}Repository $FULL_REPO already exists - skipping creation${NC}"
else
  run_cmd "Creating repository $FULL_REPO..." \
    gh repo create "$FULL_REPO" --public --description "Console for $VENTURE_CODE venture"
fi

echo ""

# ============================================================================
# Step 2: Initialize Repository Structure
# ============================================================================

echo -e "${CYAN}### Step 2: Initialize Repository Structure${NC}"
echo ""

if [ "$DRY_RUN" = "true" ]; then
  echo -e "${YELLOW}[DRY RUN] Would create directory structure:${NC}"
  echo "  .claude/commands/"
  echo "  .github/ISSUE_TEMPLATE/"
  echo "  docs/adr/"
  echo "  docs/design/"
  echo "  docs/pm/"
  echo "  docs/process/"
  echo "  docs/wireframes/"
  echo "  scripts/"
else
  # Clone the new repo temporarily
  TEMP_DIR=$(mktemp -d)
  echo -e "${BLUE}Cloning repo to initialize structure...${NC}"

  gh repo clone "$FULL_REPO" "$TEMP_DIR/$CONSOLE_REPO" 2>/dev/null || true
  cd "$TEMP_DIR/$CONSOLE_REPO"

  # Create directory structure
  mkdir -p .claude/commands
  mkdir -p .github/ISSUE_TEMPLATE
  mkdir -p docs/adr
  mkdir -p docs/design
  mkdir -p docs/pm
  mkdir -p docs/process
  mkdir -p docs/wireframes
  mkdir -p scripts

  # Create CLAUDE.md from venture template with variable substitution
  TEMPLATE_FILE="$REPO_ROOT/templates/venture/CLAUDE.md"
  if [ -f "$TEMPLATE_FILE" ]; then
    sed -e "s/{Venture Name}/${VENTURE_CODE_UPPER}/g" \
        -e "s/{CODE}/${VENTURE_CODE}/g" \
        -e "s/{Brief description of the product\/venture}/${VENTURE_CODE_UPPER} Console is the central infrastructure and documentation hub for the ${VENTURE_CODE} venture./g" \
        -e "s/{Next.js \/ React \/ etc.}/TBD/g" \
        -e "s/{Document key patterns, conventions, and architectural decisions here}/TBD - document as the project evolves./g" \
        "$TEMPLATE_FILE" > CLAUDE.md
    echo -e "  ${GREEN}CLAUDE.md created from venture template${NC}"
  else
    echo -e "  ${RED}Warning: venture template not found at $TEMPLATE_FILE${NC}"
    echo -e "  ${YELLOW}Creating minimal CLAUDE.md - customize after setup${NC}"
    cat > CLAUDE.md << EOF
# CLAUDE.md - ${VENTURE_CODE_UPPER}

This file provides guidance for Claude Code agents working in this repository.

## Session Start

Every session must begin with:

1. Call the \`crane_preflight\` MCP tool (no arguments)
2. Call the \`crane_sos\` MCP tool with \`venture: "${VENTURE_CODE}"\`

## Enterprise Rules

- **All changes through PRs.** Never push directly to main.
- **Never echo secret values.** Pipe from Infisical, never inline.
- **Verify secret VALUES, not just key existence.**
- **Never auto-save to VCMS** without explicit Captain approval.
- **Scope discipline.** Finish current scope, file new issues for discoveries.
- **Escalation triggers.** Credential not found in 2 min, same error 3 times, blocked >30 min - stop and escalate.
EOF
  fi

  # Create basic README
  cat > README.md << EOF
# ${VENTURE_CODE_UPPER} Console

Central infrastructure and documentation hub for the $VENTURE_CODE venture.

## Quick Start

\`\`\`bash
# Start a work session
/sos

# End a work session
/eos
\`\`\`

## Directory Structure

\`\`\`
${CONSOLE_REPO}/
├── .claude/commands/     # Claude Code slash commands
├── .github/              # Issue templates, workflows
├── docs/                 # Documentation
│   ├── adr/              # Architecture Decision Records
│   ├── pm/               # PM documents (PRD, specs)
│   ├── process/          # Process documentation
│   └── wireframes/       # UI wireframe prototypes
└── scripts/              # Utility scripts
\`\`\`
EOF

  # No .mcp.json for crane: the crane launcher registers crane-mcp at user
  # scope (~/.claude.json). A project-scope crane entry shadows it and is
  # killed by Claude Code after EnterWorktree + /clear (stale workspace root).

  # Create .claude/settings.json with pre-approved permissions
  cat > .claude/settings.json << 'SETTINGSEOF'
{
  "permissions": {
    "allow": [
      "Bash(*)",
      "Read",
      "Write",
      "Edit",
      "WebFetch",
      "WebSearch",
      "Skill",
      "Glob",
      "Grep",
      "Task",
      "NotebookEdit",
      "mcp__crane__*"
    ]
  }
}
SETTINGSEOF
  echo -e "  ${GREEN}.claude/settings.json created${NC}"

  # Copy slash commands from crane-console, excluding VC-only skills
  if ls "$REPO_ROOT/.claude/commands/"*.md 1>/dev/null 2>&1; then
    EXCLUSION_FILE="$REPO_ROOT/config/skill-exclusions.json"
    if [ -f "$EXCLUSION_FILE" ] && command -v jq &>/dev/null; then
      EXCLUDE_NAMES=$(jq -r '.[]' "$EXCLUSION_FILE")
      for cmd_file in "$REPO_ROOT/.claude/commands/"*.md; do
        base=$(basename "$cmd_file" .md)
        if ! echo "$EXCLUDE_NAMES" | grep -qx "$base"; then
          cp "$cmd_file" .claude/commands/
        fi
      done
    else
      cp "$REPO_ROOT/.claude/commands/"*.md .claude/commands/
    fi
  fi

  # Copy sos-universal.sh
  if [ -f "$REPO_ROOT/scripts/sos-universal.sh" ]; then
    cp "$REPO_ROOT/scripts/sos-universal.sh" scripts/
  fi

  # Copy dev guidelines (Prettier, ESLint, Husky, lint-staged)
  echo -e "${BLUE}Setting up dev guidelines...${NC}"
  if [ -f "$REPO_ROOT/templates/venture/package.json" ]; then
    cp "$REPO_ROOT/templates/venture/package.json" .
  fi
  if [ -f "$REPO_ROOT/templates/venture/.prettierrc" ]; then
    cp "$REPO_ROOT/templates/venture/.prettierrc" .
  fi
  if [ -f "$REPO_ROOT/templates/venture/eslint.config.js" ]; then
    cp "$REPO_ROOT/templates/venture/eslint.config.js" .
  fi
  if [ -f "$REPO_ROOT/templates/venture/.lintstagedrc.json" ]; then
    cp "$REPO_ROOT/templates/venture/.lintstagedrc.json" .
  fi
  if [ -d "$REPO_ROOT/templates/venture/.husky" ]; then
    mkdir -p .husky
    cp "$REPO_ROOT/templates/venture/.husky/pre-commit" .husky/
    cp "$REPO_ROOT/templates/venture/.husky/pre-push" .husky/
  fi
  if [ -f "$REPO_ROOT/templates/venture/.github/workflows/verify.yml" ]; then
    mkdir -p .github/workflows
    cp "$REPO_ROOT/templates/venture/.github/workflows/verify.yml" .github/workflows/
  fi
  if [ -f "$REPO_ROOT/templates/venture/.github/workflows/tick-acs-on-merge.yml" ]; then
    mkdir -p .github/workflows
    cp "$REPO_ROOT/templates/venture/.github/workflows/tick-acs-on-merge.yml" .github/workflows/
  fi
  if [ -f "$REPO_ROOT/templates/venture/.github/workflows/unmet-ac-on-close.yml" ]; then
    mkdir -p .github/workflows
    cp "$REPO_ROOT/templates/venture/.github/workflows/unmet-ac-on-close.yml" .github/workflows/
  fi
  if [ -f "$REPO_ROOT/templates/venture/.github/PULL_REQUEST_TEMPLATE.md" ]; then
    mkdir -p .github
    cp "$REPO_ROOT/templates/venture/.github/PULL_REQUEST_TEMPLATE.md" .github/
  fi

  # Copy design spec template and substitute venture prefix
  DESIGN_TEMPLATE="$REPO_ROOT/templates/venture/docs/design/design-spec.md"
  if [ -f "$DESIGN_TEMPLATE" ]; then
    sed -e "s/{VENTURE_NAME}/${VENTURE_CODE_UPPER}/g" \
        -e "s/{CODE}/${VENTURE_CODE}/g" \
        -e "s/{DATE}/$(date +%Y-%m-%d)/g" \
        -e "s/{TAGLINE}/TBD/g" \
        -e "s/{TARGET_AUDIENCE}/TBD/g" \
        -e "s/{BRAND_VOICE_DESCRIPTION}/TBD/g" \
        -e "s/{FRAMEWORK}/TBD/g" \
        -e "s/{CSS_APPROACH}/TBD/g" \
        -e "s/{TAILWIND_VERSION_OR_NA}/TBD/g" \
        -e "s/{DESCRIBE_CURRENT_STATE}/TBD/g" \
        -e "s/{HEX}/TBD/g" \
        "$DESIGN_TEMPLATE" > docs/design/design-spec.md
    echo -e "  ${GREEN}Design spec template created${NC}"
  else
    echo -e "  ${YELLOW}Design spec template not found - create docs/design/design-spec.md manually${NC}"
  fi

  # Create venture design spec directory in crane-console
  CRANE_DESIGN_DIR="$REPO_ROOT/docs/ventures/$VENTURE_CODE"
  if [ ! -d "$CRANE_DESIGN_DIR" ]; then
    mkdir -p "$CRANE_DESIGN_DIR"
    echo -e "  ${GREEN}Created $CRANE_DESIGN_DIR in crane-console${NC}"
  fi

  # Create .gitkeep files for empty directories
  touch docs/adr/.gitkeep
  touch docs/pm/.gitkeep
  touch docs/process/.gitkeep
  touch docs/wireframes/.gitkeep

  # Commit and push
  git add -A
  git commit -m "chore: initialize ${VENTURE_CODE} console structure

Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>" || true

  git push origin main || git push origin master || true

  cd "$REPO_ROOT"
  rm -rf "$TEMP_DIR"

  echo -e "  ${GREEN}Repository structure initialized${NC}"
fi

echo ""

# ============================================================================
# Step 3: Create Standard Labels
# ============================================================================

echo -e "${CYAN}### Step 3: Create Standard Labels${NC}"
echo ""

# Label definitions: name|color|description
LABELS=(
  "prio:P0|d73a4a|Drop everything - critical issue"
  "prio:P1|ff6b6b|High priority - address this week"
  "prio:P2|ffd93d|Medium priority - address this sprint"
  "prio:P3|6c757d|Low priority - backlog"
  "status:triage|c5def5|Needs triage and acceptance criteria"
  "status:ready|0e8a16|Ready for development"
  "status:in-progress|1d76db|Currently being worked on"
  "status:blocked|b60205|Blocked by external dependency"
  "status:qa|fbca04|Ready for QA verification"
  "status:done|0e8a16|Completed and verified"
  "type:feature|a2eeef|New feature or enhancement"
  "type:bug|d73a4a|Bug fix"
  "type:tech-debt|fef2c0|Technical debt cleanup"
  "type:docs|0075ca|Documentation"
  "force-close|5319E7|Approved close despite unchecked acceptance criteria"
  "closed-with-unmet-ac|D93F0B|Auto-applied when an issue is reopened due to unchecked ACs"
  "scope-deferred|c5def5|PR defers one or more acceptance criteria with rationale"
)

for label_def in "${LABELS[@]}"; do
  IFS='|' read -r name color description <<< "$label_def"

  if [ "$DRY_RUN" = "true" ]; then
    echo -e "  ${YELLOW}[DRY RUN]${NC} Would create label: $name"
  else
    gh label create "$name" --repo "$FULL_REPO" --color "$color" --description "$description" 2>/dev/null || \
    gh label edit "$name" --repo "$FULL_REPO" --color "$color" --description "$description" 2>/dev/null || true
    echo -e "  ${GREEN}Created/updated:${NC} $name"
  fi
done

echo ""

# ============================================================================
# Step 4: Create Project Board
# ============================================================================

echo -e "${CYAN}### Step 4: Create Project Board${NC}"
echo ""

PROJECT_NAME="${VENTURE_CODE_UPPER} Sprint Board"

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would create project: $PROJECT_NAME"
else
  # Check if project exists
  EXISTING_PROJECT=$(gh project list --owner "$GITHUB_ORG" --format json 2>/dev/null | jq -r ".projects[] | select(.title == \"$PROJECT_NAME\") | .number" 2>/dev/null || echo "")

  if [ -n "$EXISTING_PROJECT" ]; then
    echo -e "  ${YELLOW}Project '$PROJECT_NAME' already exists (#{$EXISTING_PROJECT})${NC}"
  else
    # Create project
    gh project create --owner "$GITHUB_ORG" --title "$PROJECT_NAME" 2>/dev/null && \
      echo -e "  ${GREEN}Created project: $PROJECT_NAME${NC}" || \
      echo -e "  ${YELLOW}Could not create project (may need manual setup)${NC}"
  fi
fi

echo ""

# ============================================================================
# Step 5: Update crane-watch
# ============================================================================

echo -e "${CYAN}### Step 5: Update crane-watch Configuration${NC}"
echo ""

WRANGLER_TOML="$REPO_ROOT/workers/crane-watch/wrangler.toml"

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would add to GH_INSTALLATIONS_JSON: \"$GITHUB_ORG\":\"$INSTALLATION_ID\""
else
  # Read current installations JSON
  CURRENT_JSON=$(grep 'GH_INSTALLATIONS_JSON' "$WRANGLER_TOML" | sed "s/.*= '//;s/'$//")

  # Check if org already exists
  if echo "$CURRENT_JSON" | grep -q "\"$GITHUB_ORG\""; then
    echo -e "  ${YELLOW}$GITHUB_ORG already in wrangler.toml - updating installation ID${NC}"
    # Update existing entry
    NEW_JSON=$(echo "$CURRENT_JSON" | sed "s/\"$GITHUB_ORG\":\"[^\"]*\"/\"$GITHUB_ORG\":\"$INSTALLATION_ID\"/")
  else
    # Add new entry (before closing brace)
    NEW_JSON=$(echo "$CURRENT_JSON" | sed "s/}$/,\"$GITHUB_ORG\":\"$INSTALLATION_ID\"}/")
  fi

  # Update wrangler.toml
  sed -i.bak "s|GH_INSTALLATIONS_JSON = '.*'|GH_INSTALLATIONS_JSON = '$NEW_JSON'|" "$WRANGLER_TOML"
  rm -f "${WRANGLER_TOML}.bak"

  echo -e "  ${GREEN}Updated wrangler.toml${NC}"
fi

echo ""

# ============================================================================
# Step 6: Update config/ventures.json (single source of truth)
# ============================================================================

echo -e "${CYAN}### Step 6: Update Venture Registry (config/ventures.json)${NC}"
echo ""

VENTURES_JSON="$REPO_ROOT/config/ventures.json"

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would add to config/ventures.json: $VENTURE_CODE ($GITHUB_ORG)"
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would rebuild crane-mcp (INFISICAL_PATHS derived from ventures.json)"
else
  # Check if venture already exists
  if jq -e ".ventures[] | select(.code == \"$VENTURE_CODE\")" "$VENTURES_JSON" > /dev/null 2>&1; then
    echo -e "  ${YELLOW}$VENTURE_CODE already in config/ventures.json${NC}"
  else
    # Backup before editing
    cp "$VENTURES_JSON" "${VENTURES_JSON}.bak"

    # Convert org name to title case for display name (macOS-compatible)
    VENTURE_NAME=$(echo "$GITHUB_ORG" | awk '{for(i=1;i<=NF;i++) $i=toupper(substr($i,1,1)) substr($i,2)}1')

    # Append new venture entry with defaults
    jq --arg code "$VENTURE_CODE" \
       --arg name "$VENTURE_NAME" \
       --arg org "$GITHUB_ORG" \
       --arg repo "$CONSOLE_REPO" \
       '.ventures += [{
         code: $code,
         name: $name,
         org: $org,
         repos: [$repo],
         capabilities: ["has_portfolio_pages"],
         portfolio: {
           status: "building",
           bvmStage: "IDEATION",
           tagline: null,
           description: null,
           techStack: [],
           url: null,
           showInPortfolio: false
         }
       }]' "$VENTURES_JSON" > "${VENTURES_JSON}.tmp" && mv "${VENTURES_JSON}.tmp" "$VENTURES_JSON"

    # Validate JSON
    if jq empty "$VENTURES_JSON" 2>/dev/null; then
      rm -f "${VENTURES_JSON}.bak"
      echo -e "  ${GREEN}Added $VENTURE_CODE to config/ventures.json${NC}"
    else
      echo -e "  ${RED}JSON validation failed - restoring backup${NC}"
      mv "${VENTURES_JSON}.bak" "$VENTURES_JSON"
      exit 1
    fi
  fi

  # Rebuild crane-mcp (INFISICAL_PATHS is derived from ventures.json at runtime)
  echo -e "${BLUE}Rebuilding crane-mcp...${NC}"
  cd "$REPO_ROOT/packages/crane-mcp"
  if npm run build 2>&1; then
    echo -e "  ${GREEN}crane-mcp rebuilt${NC}"
  else
    echo -e "  ${YELLOW}crane-mcp build failed - rebuild manually: cd packages/crane-mcp && npm run build${NC}"
  fi
  cd "$REPO_ROOT"
fi

echo ""

# ============================================================================
# Step 7: Update upload-doc-to-context-worker.sh
# ============================================================================

echo -e "${CYAN}### Step 7: Update upload-doc-to-context-worker.sh${NC}"
echo ""

UPLOAD_SCRIPT="$REPO_ROOT/scripts/upload-doc-to-context-worker.sh"

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would add scope: *$GITHUB_ORG/${CONSOLE_REPO}*) SCOPE=\"$VENTURE_CODE\""
else
  # Check if mapping already exists
  if grep -q "$GITHUB_ORG/$CONSOLE_REPO" "$UPLOAD_SCRIPT"; then
    echo -e "  ${YELLOW}$GITHUB_ORG already in upload-doc-to-context-worker.sh${NC}"
  else
    # Add new case before the wildcard default
    sed -i.bak "s|        \*)|        *$GITHUB_ORG/$CONSOLE_REPO*)\\
          SCOPE=\"$VENTURE_CODE\"\\
          ;;\\
        *)|" "$UPLOAD_SCRIPT"
    rm -f "${UPLOAD_SCRIPT}.bak"
    echo -e "  ${GREEN}Added scope mapping${NC}"
  fi
fi

echo ""

echo ""

# ============================================================================
# Step 8: Deploy Cloudflare Workers
# ============================================================================

echo -e "${CYAN}### Step 8: Deploy Cloudflare Workers${NC}"
echo ""

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would deploy crane-context"
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would deploy crane-watch"
else
  # Deploy crane-context first (venture registry)
  cd "$REPO_ROOT/workers/crane-context"
  echo -e "${BLUE}Deploying crane-context...${NC}"
  if npx wrangler deploy 2>&1; then
    echo -e "  ${GREEN}crane-context deployed${NC}"
  else
    echo -e "  ${YELLOW}crane-context deployment failed - may need manual deploy${NC}"
  fi

  # Deploy crane-watch
  cd "$REPO_ROOT/workers/crane-watch"
  echo -e "${BLUE}Deploying crane-watch...${NC}"
  if npx wrangler deploy 2>&1; then
    echo -e "  ${GREEN}crane-watch deployed${NC}"
  else
    echo -e "  ${YELLOW}crane-watch deployment failed - may need manual deploy${NC}"
  fi

  cd "$REPO_ROOT"
fi

echo ""

# ============================================================================
# Step 9: Deploy to Fleet
# ============================================================================

echo -e "${CYAN}### Step 9: Clone to Dev Machines${NC}"
echo ""

if [ -f "$SCRIPT_DIR/deploy-to-fleet.sh" ]; then
  if [ "$DRY_RUN" = "true" ]; then
    echo -e "  ${YELLOW}[DRY RUN]${NC} Would run: deploy-to-fleet.sh $GITHUB_ORG $CONSOLE_REPO"
  else
    bash "$SCRIPT_DIR/deploy-to-fleet.sh" "$GITHUB_ORG" "$CONSOLE_REPO"
  fi
else
  echo -e "  ${YELLOW}deploy-to-fleet.sh not found - skipping fleet deployment${NC}"
  echo -e "  Run manually: git clone https://github.com/$FULL_REPO on each machine"
fi

echo ""

# ============================================================================
# Step 10: Copy .infisical.json to New Repo
# ============================================================================

echo -e "${CYAN}### Step 10: Copy .infisical.json to New Repo${NC}"
echo ""

LOCAL_REPO="$HOME/dev/$CONSOLE_REPO"
INFISICAL_JSON="$REPO_ROOT/.infisical.json"

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would copy .infisical.json to $LOCAL_REPO/"
else
  if [ ! -d "$LOCAL_REPO" ]; then
    echo -e "  ${YELLOW}$LOCAL_REPO not found locally - skipping${NC}"
    echo -e "  After cloning, run: cp $INFISICAL_JSON $LOCAL_REPO/"
  elif [ -f "$LOCAL_REPO/.infisical.json" ]; then
    echo -e "  ${YELLOW}.infisical.json already exists in $LOCAL_REPO${NC}"
  elif [ -f "$INFISICAL_JSON" ]; then
    cp "$INFISICAL_JSON" "$LOCAL_REPO/.infisical.json"
    echo -e "  ${GREEN}Copied .infisical.json to $LOCAL_REPO/${NC}"
  else
    echo -e "  ${YELLOW}No .infisical.json found in crane-console - run 'infisical init' in $LOCAL_REPO${NC}"
  fi
fi

echo ""

# ============================================================================
# Step 10.5: Create Infisical Folder + Sync Shared Secrets
# ============================================================================

echo -e "${CYAN}### Step 10.5: Create Infisical Folder + Sync Shared Secrets${NC}"
echo ""

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would create Infisical folder: /$VENTURE_CODE (prod + dev)"
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would sync shared secrets to /$VENTURE_CODE"
else
  # Create Infisical folders in both environments
  for env in prod dev; do
    if infisical secrets folders create --name "$VENTURE_CODE" --env "$env" 2>/dev/null; then
      echo -e "  ${GREEN}Created Infisical folder /$VENTURE_CODE (env: $env)${NC}"
    else
      echo -e "  ${YELLOW}Infisical folder /$VENTURE_CODE may already exist (env: $env)${NC}"
    fi
  done

  # Sync shared secrets
  SYNC_SCRIPT="$REPO_ROOT/scripts/sync-shared-secrets.sh"
  if [ -f "$SYNC_SCRIPT" ]; then
    for env in prod dev; do
      echo -e "${BLUE}Syncing shared secrets to /$VENTURE_CODE (env: $env)...${NC}"
      if bash "$SYNC_SCRIPT" --fix --venture "$VENTURE_CODE" --env "$env" 2>&1; then
        echo -e "  ${GREEN}Shared secrets synced (env: $env)${NC}"
      else
        echo -e "  ${YELLOW}Shared secrets sync failed (env: $env) - run manually: bash scripts/sync-shared-secrets.sh --fix --venture $VENTURE_CODE --env $env${NC}"
      fi
    done
  else
    echo -e "  ${YELLOW}sync-shared-secrets.sh not found - add shared secrets manually${NC}"
  fi
fi

echo ""

# ============================================================================
# Step N: Apply canonical branch protection
# ============================================================================
#
# Sets the canonical "Main Branch Protection" ruleset on the new repo's
# default branch. Profile lives at config/github-ruleset-main-protection.json
# (notably strict_required_status_checks_policy=false; see git-guardrails.md
# for why).
#
# Precondition: main must exist on the remote. The push at the end of Step 2
# is what creates it; if that step was skipped, this step skips with a
# non-fatal warning rather than blocking new-venture flow.

echo -e "${CYAN}### Step N: Apply branch protection${NC}"
echo ""

if [ "$DRY_RUN" = "true" ]; then
  echo -e "  ${YELLOW}[DRY RUN]${NC} Would apply canonical branch protection to $FULL_REPO"
else
  branch_check=$(gh api "repos/$FULL_REPO/branches/main" --jq '.name' 2>/dev/null || echo "")
  if [ "$branch_check" != "main" ]; then
    echo -e "  ${YELLOW}main branch not found on $FULL_REPO yet — skipping${NC}"
    echo -e "  ${YELLOW}Re-run later: bash scripts/fleet-branch-protection.sh --apply --repo $FULL_REPO${NC}"
  else
    if bash "$REPO_ROOT/scripts/fleet-branch-protection.sh" --apply --repo "$FULL_REPO"; then
      echo -e "  ${GREEN}Branch protection applied${NC}"
    else
      echo -e "  ${YELLOW}fleet-branch-protection.sh exited non-zero — review output above${NC}"
      echo -e "  ${YELLOW}Re-run later: bash scripts/fleet-branch-protection.sh --apply --repo $FULL_REPO${NC}"
    fi
  fi
fi

echo ""

# ============================================================================
# Summary
# ============================================================================

echo -e "${CYAN}==========================================${NC}"
echo -e "${CYAN}  Setup Complete!${NC}"
echo -e "${CYAN}==========================================${NC}"
echo ""
echo -e "${GREEN}Automated steps completed:${NC}"
echo "  - Repository created: $FULL_REPO"
echo "  - Directory structure initialized"
echo "  - Labels created"
echo "  - Project board created"
echo "  - Venture registry updated (config/ventures.json)"
echo "  - crane-context updated (venture registry)"
echo "  - crane-watch updated (installation ID)"
echo "  - crane-mcp rebuilt (INFISICAL_PATHS derived from ventures.json)"
echo "  - Workers deployed"
echo "  - upload-doc-to-context-worker.sh updated"
echo "  - Repo cloned to dev machines"
echo "  - .infisical.json copied to local repo"
echo "  - Infisical folder created + shared secrets synced"
echo "  - Branch protection applied (canonical ruleset)"
echo ""
echo "  - Design spec template created in new repo"
echo "  - Venture design directory created in crane-console"
echo ""
echo -e "${YELLOW}Manual steps remaining:${NC}"
echo "  1. Verify crane-watch deployment:"
echo "     curl https://crane-watch.automation-ab6.workers.dev/health"
echo ""
echo "  2. Test auto-classification:"
echo "     gh issue create --repo $FULL_REPO --title \"TEST: Classifier\" --body \"AC: test\""
echo ""
echo "  3. Seed venture documentation:"
echo "     CRANE_ADMIN_KEY=\$KEY ./scripts/upload-doc-to-context-worker.sh docs/my-doc.md $VENTURE_CODE"
echo ""
echo "  4. Test /sos on a dev machine:"
echo "     ssh mbp27 \"cd ~/dev/$CONSOLE_REPO && claude\""
echo ""
echo "  5. Define venture design system:"
echo "     Run /design-brief for full process, or populate docs/design/design-spec.md manually"
echo ""
echo "  6. Upload design spec to crane-context:"
echo "     # Design specs sync to D1 automatically via GitHub Action on merge to main"
echo ""
echo -e "${BLUE}Quick Reference:${NC}"
echo "  Venture Code:     $VENTURE_CODE"
echo "  GitHub Org:       $GITHUB_ORG"
echo "  Console Repo:     https://github.com/$FULL_REPO"
echo "  Installation ID:  $INSTALLATION_ID"
echo ""
