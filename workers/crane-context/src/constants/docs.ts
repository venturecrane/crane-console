export const DEFAULT_DOC_REQUIREMENTS = [
  {
    doc_name_pattern: '{venture}-project-instructions.md',
    scope_type: 'all_ventures',
    required: true,
    condition: null,
    auto_generate: true,
    generation_sources: '["claude_md","readme","package_json","docs_process","ventures_json"]',
    description: 'Project instructions - product vision, tech stack, principles, constraints.',
    staleness_days: 30,
  },
  {
    doc_name_pattern: '{venture}-api.md',
    scope_type: 'all_ventures',
    required: true,
    condition: 'has_api',
    auto_generate: true,
    generation_sources: '["route_files","openapi","tests"]',
    description: 'API reference - endpoints, auth, request/response shapes.',
    staleness_days: 60,
  },
  {
    doc_name_pattern: '{venture}-schema.md',
    scope_type: 'all_ventures',
    required: true,
    condition: 'has_database',
    auto_generate: true,
    generation_sources: '["migrations","schema_files","wrangler_toml"]',
    description: 'Database schema - tables, columns, relationships.',
    staleness_days: 60,
  },
  // Portfolio docs (hub-sourced, synced from docs/ventures/{code}/).
  // roadmap.md was retired as a requirement by migration 0057 (Captain, 2026-10-22).
  // Expected only where the venture keeps them (has_portfolio_pages): SMD Services
  // retired its three on 2026-12-29 (migration 0058); its handbook replaces them.
  {
    doc_name_pattern: 'product-overview.md',
    scope_type: 'all_ventures',
    required: true,
    condition: 'has_portfolio_pages',
    auto_generate: false,
    generation_sources: '[]',
    description: 'Product overview - what it is, target market, value prop, tech stack.',
    staleness_days: 90,
  },
  {
    doc_name_pattern: 'metrics.md',
    scope_type: 'all_ventures',
    required: true,
    condition: 'has_portfolio_pages',
    auto_generate: false,
    generation_sources: '[]',
    description: 'Product metrics - KPIs, stage-appropriate measurements, health signals.',
    staleness_days: 60,
  },
  {
    doc_name_pattern: 'design-spec.md',
    scope_type: 'all_ventures',
    required: true,
    condition: 'has_portfolio_pages',
    auto_generate: false,
    generation_sources: '[]',
    description: 'Design spec - tokens, colors, typography, component patterns, brand voice.',
    staleness_days: 90,
  },
  // Global enterprise docs.
  // strategic-planning.md was retired by migration 0057 (Captain, 2026-10-22).
  {
    doc_name_pattern: 'company-overview.md',
    scope_type: 'global',
    required: true,
    condition: null,
    auto_generate: false,
    generation_sources: '[]',
    description: 'Company structure, mission, entity overview.',
    staleness_days: 180,
  },
] as const
