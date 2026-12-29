/**
 * Portfolio pages (product-overview, metrics, design-spec) are expected only
 * from ventures with the has_portfolio_pages capability (migration 0058).
 */
import { describe, it, expect } from 'vitest'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  createTestD1,
  discoverNumericMigrations,
  runMigrations,
} from '@venturecrane/crane-test-harness'
import { runDocAudit } from '../../src/audit'

const migrationsDir = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'migrations')
const PAGES = ['product-overview.md', 'metrics.md', 'design-spec.md']

describe('doc audit: portfolio pages', () => {
  it('expects them from a venture that keeps them and not from ss', async () => {
    const db = createTestD1()
    await runMigrations(db, { files: discoverNumericMigrations(migrationsDir) })

    const names = async (venture: string) =>
      (await runDocAudit(db, venture)).missing.map((m) => m.doc_name)

    expect(await names('ke')).toEqual(expect.arrayContaining(PAGES))
    const ss = await names('ss')
    expect(ss.filter((n) => PAGES.includes(n))).toEqual([])
    expect(ss).toContain('ss-api.md')
  })
})
