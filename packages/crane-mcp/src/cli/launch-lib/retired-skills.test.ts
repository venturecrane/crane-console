import { describe, it, expect, beforeEach, afterEach } from 'vitest'
import { mkdtempSync, mkdirSync, writeFileSync, existsSync, readFileSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { fileURLToPath } from 'node:url'
import { retireRetiredSkills } from './skill-sync.js'

describe('retireRetiredSkills', () => {
  let repo: string

  beforeEach(() => {
    repo = mkdtempSync(join(tmpdir(), 'retired-skills-'))
    mkdirSync(join(repo, '.claude', 'commands'), { recursive: true })
    mkdirSync(join(repo, '.agents', 'skills', 'ship'), { recursive: true })
    mkdirSync(join(repo, '.claude', 'skills', 'ship'), { recursive: true })
    writeFileSync(join(repo, '.claude', 'commands', 'ship.md'), '# /ship')
    writeFileSync(join(repo, '.claude', 'commands', 'sos.md'), '# /sos')
    writeFileSync(join(repo, '.agents', 'skills', 'ship', 'SKILL.md'), '# ship')
    writeFileSync(join(repo, '.claude', 'skills', 'ship', 'SKILL.md'), '# venture-owned ship')
  })

  afterEach(() => rmSync(repo, { recursive: true, force: true }))

  it('removes the mirrored command and skill copies of a retired name', () => {
    expect(retireRetiredSkills(repo, ['ship'])).toBe(2)
    expect(existsSync(join(repo, '.claude', 'commands', 'ship.md'))).toBe(false)
    expect(existsSync(join(repo, '.agents', 'skills', 'ship'))).toBe(false)
  })

  it('leaves other commands and a venture-authored .claude/skills copy alone', () => {
    retireRetiredSkills(repo, ['ship'])
    expect(existsSync(join(repo, '.claude', 'commands', 'sos.md'))).toBe(true)
    expect(existsSync(join(repo, '.claude', 'skills', 'ship', 'SKILL.md'))).toBe(true)
  })

  it('is a no-op on a second run', () => {
    retireRetiredSkills(repo, ['ship'])
    expect(retireRetiredSkills(repo, ['ship'])).toBe(0)
  })
})

describe('config/retired-skills.json', () => {
  const root = fileURLToPath(new URL('../../../../../', import.meta.url))

  it('retires ship, and crane no longer ships a source for it', () => {
    const names: string[] = JSON.parse(
      readFileSync(join(root, 'config', 'retired-skills.json'), 'utf-8')
    )
    expect(names).toContain('ship')
    for (const name of names) {
      expect(existsSync(join(root, '.claude', 'commands', `${name}.md`))).toBe(false)
      expect(existsSync(join(root, '.agents', 'skills', name))).toBe(false)
    }
  })
})
