import { venturecraneEslintConfig } from '@venturecrane/eslint-config'
import { fileURLToPath } from 'node:url'
import { dirname } from 'node:path'
import tseslint from 'typescript-eslint'

const tsconfigRootDir = dirname(fileURLToPath(import.meta.url))

export default venturecraneEslintConfig({
  tsconfigRootDir,
  additional: [
    {
      // Guard against the legacy live-wrangler test pattern. Tests under
      // workers/*/test/harness/** and workers/*/test/canary/** must use the
      // crane-test-harness in-process invoker, not hit a wrangler dev server
      // on localhost:8787. The legacy test/integration/** folder is exempted
      // because it intentionally targets live wrangler.
      files: ['workers/*/test/harness/**/*.ts', 'workers/*/test/canary/**/*.ts'],
      rules: {
        'no-restricted-syntax': [
          'error',
          {
            selector: 'Literal[value=/localhost:8787/]',
            message:
              'Do not target live wrangler dev (localhost:8787) in harness or canary tests. Use the @venturecrane/crane-test-harness invoke() helper to call the worker in-process.',
          },
          {
            selector: 'TemplateElement[value.raw=/localhost:8787/]',
            message:
              'Do not target live wrangler dev (localhost:8787) in harness or canary tests. Use the @venturecrane/crane-test-harness invoke() helper to call the worker in-process.',
          },
        ],
      },
    },
    {
      // The root install does not include site/'s packages, so CI cannot
      // resolve the `astro/tsconfigs/strict` its tsconfig extends. Lint the
      // file without type information instead of failing to parse it.
      files: ['site/astro.config.mjs'],
      ...tseslint.configs.disableTypeChecked,
    },
    {
      ignores: [
        '**/dist/**',
        '**/node_modules/**',
        '**/.wrangler/**',
        '**/.astro/**',
        '**/.claude/worktrees/**',
        '**/bin/**',
        'site/scripts/**',
        'site/src/**',
      ],
    },
  ],
})
