/**
 * Skill and Claude asset mirroring.
 *
 * Mirrors skills and Claude commands from crane-console to venture repos
 * and to the user's home directory on every launcher invocation.
 */

import {
  existsSync,
  copyFileSync,
  readFileSync,
  mkdirSync,
  readdirSync,
  rmSync,
  statSync,
} from 'node:fs'
import { join, basename } from 'node:path'
import { homedir } from 'node:os'
import { CRANE_CONSOLE_ROOT, venturesConfig } from './constants.js'

/**
 * Which command names a venture has taken ownership of.
 *
 * A venture that authors `.claude/skills/<name>/SKILL.md` has forked that
 * command and maintains it itself. Crane must then stop shipping its own
 * `.claude/commands/<name>.md` there, because two copies of one command is an
 * ambiguity nobody can see: both load, precedence between the two directories
 * is undocumented, and a session that resolves to the wrong one differs only by
 * the steps it silently fails to run.
 *
 * Ownership is read from the venture's own tree rather than from a list kept
 * here, so no crane-side config has to be maintained in step with a venture's
 * decisions. A venture forks a command by creating the directory and un-forks
 * it by deleting it. Nothing to update, nothing to drift.
 *
 * First user: ss-console forked /sos and /eos on 2026-09-18 so its session
 * lifecycle could carry a client-obligation register that is SMD-specific and
 * would misfire in ventures that have no such register.
 */
export function ventureOwnedCommands(repoPath: string): Set<string> {
  const owned = new Set<string>()
  try {
    const skillsDir = join(repoPath, '.claude', 'skills')
    for (const entry of readdirSync(skillsDir, { withFileTypes: true })) {
      if (!entry.isDirectory()) continue
      if (existsSync(join(skillsDir, entry.name, 'SKILL.md'))) owned.add(`${entry.name}.md`)
    }
  } catch {
    // No .claude/skills/ at all is the common case: the venture owns nothing.
  }
  return owned
}

/**
 * Remove crane's copy of every command the venture has taken over.
 *
 * Skipping the copy is not enough on its own: a copy already sitting in
 * `.claude/commands/` keeps loading and keeps the ambiguity alive, so the
 * venture would still have two of the same command forever.
 *
 * A copy we cannot delete is not worth failing a launch over. The venture still
 * has its own, and the next launch tries again.
 */
function retireOwnedCommands(repoPath: string, owned: Set<string>): number {
  let retired = 0
  for (const file of owned) {
    const stale = join(repoPath, '.claude', 'commands', file)
    if (!existsSync(stale)) continue
    try {
      rmSync(stale)
      retired++
    } catch {
      // Left in place; retried next launch.
    }
  }
  return retired
}

/**
 * Skill names crane has retired, from config/retired-skills.json.
 *
 * Deleting a skill from crane-console is not enough: both launcher syncs only
 * add and overwrite, so every venture keeps the copy it already has and keeps
 * loading it. A retired name is removed from each venture on its next launch.
 *
 * First entry: `ship`, retired 2026-11-30 because Claude Code now ships a
 * built-in /ship and refuses to load a project command of the same name.
 */
export function loadRetiredSkills(): string[] {
  try {
    const content = readFileSync(join(CRANE_CONSOLE_ROOT, 'config', 'retired-skills.json'), 'utf-8')
    const names: unknown = JSON.parse(content)
    return Array.isArray(names)
      ? names.filter((n): n is string => typeof n === 'string' && /^[a-z0-9-]+$/.test(n))
      : []
  } catch {
    return []
  }
}

/**
 * Remove crane's mirrored copies of retired skills from a venture repo:
 * `.claude/commands/<name>.md` and `.agents/skills/<name>/`.
 *
 * A venture that authored its own `.claude/skills/<name>/` is never touched:
 * that path is not one this removes. A copy we cannot delete is not worth
 * failing a launch over; the next launch tries again.
 */
export function retireRetiredSkills(repoPath: string, names: string[]): number {
  let removed = 0
  for (const name of names) {
    for (const target of [
      join(repoPath, '.claude', 'commands', `${name}.md`),
      join(repoPath, '.agents', 'skills', name),
    ]) {
      if (!existsSync(target)) continue
      try {
        rmSync(target, { recursive: true, force: true })
        removed++
      } catch {
        // Left in place; retried next launch.
      }
    }
  }
  return removed
}

/** Remove retired crane skills from a venture repo and say so when any went. */
function removeRetiredSkills(repoPath: string): void {
  const removed = retireRetiredSkills(repoPath, loadRetiredSkills())
  if (removed > 0) {
    console.log(`-> Removed ${removed} retired crane skill cop${removed > 1 ? 'ies' : 'y'}`)
  }
}

/** Load VC-only skill names from config/skill-exclusions.json */
function loadSkillExclusions(): Set<string> {
  try {
    const exclusionPath = join(CRANE_CONSOLE_ROOT, 'config', 'skill-exclusions.json')
    const content = readFileSync(exclusionPath, 'utf-8')
    const names: string[] = JSON.parse(content)
    return new Set(names.map((n) => `${n}.md`))
  } catch {
    return new Set()
  }
}

/**
 * Resolve the per-venture Claude Code auto-mode overlay, if one is authored.
 *
 * Why the launcher and not managed settings: `autoMode` is read only from user
 * settings, managed settings, and `--settings`. Managed settings is machine-wide,
 * so it structurally cannot carry venture-specific classifier prose — one machine
 * runs sessions for several ventures. `--settings` is the only venture-aware
 * scope, and the launcher already owns the agent's argv.
 *
 * Safe by construction: overlays merge with (rather than replace) the enterprise
 * floor in managed settings, so a missing overlay degrades to "floor only" — the
 * conservative direction. Ventures without a file are deliberately empty, not
 * overlooked; see config/claude-policy/README.md.
 *
 * Returns null when no overlay exists, so the caller omits the flag entirely
 * rather than passing a path Claude Code would fail to read.
 */
export function resolveVentureAutoModeOverlay(ventureCode: string): string | null {
  if (!/^[a-z0-9-]+$/.test(ventureCode)) return null

  const overlayPath = join(
    CRANE_CONSOLE_ROOT,
    'config',
    'claude-policy',
    'ventures',
    `${ventureCode}.json`
  )

  return existsSync(overlayPath) ? overlayPath : null
}

/**
 * Load launcher-managed Claude Code deny rules from config/claude-deny-rules.json.
 *
 * These rules are injected into user-scope ~/.claude/settings.json on every
 * `crane <venture>` launch by ensureClaudeUserDenyRules(). Adding a new rule
 * is a one-line config commit, not a launcher code change.
 *
 * Graceful fallback: a missing or malformed config file yields an empty list,
 * making the launcher a no-op rather than crashing.
 */
export function loadClaudeDenyRules(): string[] {
  try {
    const rulesPath = join(CRANE_CONSOLE_ROOT, 'config', 'claude-deny-rules.json')
    const content = readFileSync(rulesPath, 'utf-8')
    const rules = JSON.parse(content)
    return Array.isArray(rules) ? rules.filter((r): r is string => typeof r === 'string') : []
  } catch {
    return []
  }
}

/**
 * Sync .claude/commands/ and .claude/agents/ from crane-console to the target repo.
 * Overwrites stale files silently. Only copies .md files.
 * Skips sync when repoPath IS crane-console (source === target).
 */
export function syncClaudeAssets(repoPath: string): void {
  const resolvedRepo = readdirSync(repoPath).length >= 0 ? repoPath : repoPath // validate exists
  const resolvedConsole = CRANE_CONSOLE_ROOT

  try {
    if (statSync(resolvedRepo).ino === statSync(resolvedConsole).ino) return
  } catch {
    // If stat fails, proceed with sync anyway
  }

  const excluded = loadSkillExclusions()
  const owned = ventureOwnedCommands(resolvedRepo)
  const dirs = ['commands', 'agents'] as const
  let totalSynced = 0
  const totalRetired = retireOwnedCommands(resolvedRepo, owned)
  removeRetiredSkills(resolvedRepo)

  for (const dir of dirs) {
    const sourceDir = join(resolvedConsole, '.claude', dir)
    const targetDir = join(resolvedRepo, '.claude', dir)

    if (!existsSync(sourceDir)) continue

    const sourceFiles = readdirSync(sourceDir).filter(
      (f) => f.endsWith('.md') && (dir !== 'commands' || (!excluded.has(f) && !owned.has(f)))
    )
    if (!sourceFiles.length) continue

    mkdirSync(targetDir, { recursive: true })

    for (const file of sourceFiles) {
      const sourcePath = join(sourceDir, file)
      const targetPath = join(targetDir, file)

      if (existsSync(targetPath)) {
        const sourceContent = readFileSync(sourcePath, 'utf-8')
        const targetContent = readFileSync(targetPath, 'utf-8')
        if (sourceContent === targetContent) continue
      }

      copyFileSync(sourcePath, targetPath)
      totalSynced++
    }
  }

  if (totalSynced > 0) {
    console.log(
      `-> Synced ${totalSynced} Claude command/agent file${totalSynced > 1 ? 's' : ''} from crane-console`
    )
  }
  if (totalRetired > 0) {
    console.log(
      `-> Retired ${totalRetired} crane command${totalRetired > 1 ? 's' : ''} this venture now owns in .claude/skills/`
    )
  }
}

/**
 * Load skill names from config/global-skills.json.
 *
 * These skills are mirrored from crane-console/.agents/skills/<name>/ to
 * ~/.agents/skills/<name>/ on every launch. They are global tools (e.g.,
 * nav-spec, product-design) that must be available in any venture context,
 * not just when Claude Code runs from crane-console.
 *
 * Graceful fallback: missing or malformed config yields empty list, making
 * the sync a no-op rather than crashing.
 */
function loadGlobalSkills(): string[] {
  try {
    const configPath = join(CRANE_CONSOLE_ROOT, 'config', 'global-skills.json')
    const content = readFileSync(configPath, 'utf-8')
    const names = JSON.parse(content)
    return Array.isArray(names) ? names.filter((n): n is string => typeof n === 'string') : []
  } catch {
    return []
  }
}

/**
 * Recursively mirror a directory tree from source to target.
 *
 * - Creates target directories as needed.
 * - Skips files whose content is identical between source and target.
 * - Always overwrites stale files (source is authoritative).
 * - Returns the count of files actually copied.
 *
 * Does not delete files that exist in target but not in source — this keeps
 * local-only additions (e.g., user experiments) intact. Rename with caution.
 */
function mirrorDirectoryTree(sourceDir: string, targetDir: string): number {
  if (!existsSync(sourceDir)) return 0

  let copied = 0
  mkdirSync(targetDir, { recursive: true })

  for (const entry of readdirSync(sourceDir, { withFileTypes: true })) {
    const sourcePath = join(sourceDir, entry.name)
    const targetPath = join(targetDir, entry.name)

    if (entry.isDirectory()) {
      copied += mirrorDirectoryTree(sourcePath, targetPath)
    } else if (entry.isFile()) {
      if (existsSync(targetPath)) {
        const sourceContent = readFileSync(sourcePath, 'utf-8')
        const targetContent = readFileSync(targetPath, 'utf-8')
        if (sourceContent === targetContent) continue
      }
      copyFileSync(sourcePath, targetPath)
      copied++
    }
  }

  return copied
}

/**
 * Mirror version-controlled enterprise skills from crane-console to ~/.agents/skills/.
 *
 * Skills listed in config/global-skills.json are copied recursively from
 * crane-console/.agents/skills/<name>/ to ~/.agents/skills/<name>/. This keeps
 * the home-directory copies in sync with the source of truth across the fleet,
 * without requiring each venture repo to hold its own copy.
 *
 * Runs on every `crane <venture>` launch (via checkMcpSetup). Fast no-op when
 * everything is already current (identical files skipped by content compare).
 */
export function syncGlobalSkills(): void {
  const skills = loadGlobalSkills()
  if (skills.length === 0) return

  const sourceRoot = join(CRANE_CONSOLE_ROOT, '.agents', 'skills')
  const targetRoot = join(homedir(), '.agents', 'skills')

  let totalSynced = 0
  for (const skill of skills) {
    const sourceDir = join(sourceRoot, skill)
    const targetDir = join(targetRoot, skill)
    totalSynced += mirrorDirectoryTree(sourceDir, targetDir)
  }

  if (totalSynced > 0) {
    console.log(
      `-> Synced ${totalSynced} global skill file${totalSynced > 1 ? 's' : ''} to ~/.agents/skills/`
    )
  }
}

/**
 * Derive the venture code for a given repo path.
 *
 * Matches by repo directory name against the convention:
 *   {code}-console  (ke → ke-console, sc → sc-console, etc.)
 *   crane-console   (special case for vc, the infra venture)
 *
 * Returns null when no match is found (safe-default: scope-guarded skills skipped).
 */
function resolveVentureCodeFromPath(repoPath: string): string | null {
  const repoName = basename(repoPath)
  for (const v of venturesConfig.ventures as Array<{ code: string }>) {
    const expectedName = v.code === 'vc' ? 'crane-console' : `${v.code}-console`
    if (repoName === expectedName) return v.code
  }
  return null
}

/**
 * Extract the `scope:` value from a SKILL.md YAML frontmatter block.
 *
 * Handles both bare and quoted values:
 *   scope: global
 *   scope: "venture:ss"
 *   scope: enterprise
 *
 * Returns the trimmed, unquoted value, or null if absent or unreadable.
 */
export function parseSkillScope(skillMdPath: string): string | null {
  try {
    const content = readFileSync(skillMdPath, 'utf-8')
    // Match scope: inside a YAML frontmatter block (between the first two ---)
    const frontmatterMatch = /^---\n([\s\S]*?)\n---/.exec(content)
    if (!frontmatterMatch) return null
    const scopeMatch = /^scope:\s*["']?([^"'\n]+)["']?\s*$/m.exec(frontmatterMatch[1])
    if (!scopeMatch) return null
    return scopeMatch[1].trim()
  } catch {
    return null
  }
}

/**
 * Mirror .agents/skills/ from crane-console to a venture repo.
 *
 * Walks every skill directory in <crane-console>/.agents/skills/<name>/ and
 * recursively mirrors it to <venture-repo>/.agents/skills/<name>/.
 *
 * Safety checks applied per-skill:
 *  1. Scope filter: if the skill's SKILL.md declares `scope: venture:<code>`
 *     where <code> does NOT match the target venture, the skill is skipped.
 *  2. Content compare: mirrorDirectoryTree skips identical files — no needless I/O.
 *  3. Target-only preservation: files/dirs that exist in the venture repo but NOT
 *     in crane-console are never deleted.
 *
 * Env flag: CRANE_ENABLE_VENTURE_SKILL_SYNC — defaults to enabled ("1").
 * Set to "0" to disable for a session without code changes:
 *   CRANE_ENABLE_VENTURE_SKILL_SYNC=0 crane ke
 */
export function syncVentureSkills(repoPath: string): void {
  if (process.env['CRANE_ENABLE_VENTURE_SKILL_SYNC'] === '0') return

  const sourceRoot = join(CRANE_CONSOLE_ROOT, '.agents', 'skills')
  if (!existsSync(sourceRoot)) return

  try {
    if (statSync(repoPath).ino === statSync(CRANE_CONSOLE_ROOT).ino) return
  } catch {
    // If stat fails, proceed with sync anyway
  }

  const targetRoot = join(repoPath, '.agents', 'skills')
  const ventureCode = resolveVentureCodeFromPath(repoPath)

  let totalSynced = 0

  for (const entry of readdirSync(sourceRoot, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue

    const skillName = entry.name
    const sourceSkillDir = join(sourceRoot, skillName)
    const skillMdPath = join(sourceSkillDir, 'SKILL.md')

    const scope = parseSkillScope(skillMdPath)
    if (scope !== null && scope.startsWith('venture:')) {
      const scopeCode = scope.slice('venture:'.length)
      if (ventureCode === null || scopeCode !== ventureCode) continue
    }

    const targetSkillDir = join(targetRoot, skillName)
    totalSynced += mirrorDirectoryTree(sourceSkillDir, targetSkillDir)
  }

  if (totalSynced > 0) {
    console.log(
      `-> Synced ${totalSynced} venture skill file${totalSynced > 1 ? 's' : ''} to ${repoPath}/.agents/skills/`
    )
  }
}
