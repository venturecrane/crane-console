-- Migration 0058: Expect portfolio pages only from ventures that keep them
--
-- Context: Captain directive on 2026-12-29, from an ss-console session. SMD
-- Services retired its product-overview.md, metrics.md and design-spec.md: the
-- venture handbook, Product Definition and UI rules in ss-console replace them,
-- and no recorded ss session had opened any of the three. Other ventures keep
-- theirs, so the requirement rows stay and gain a condition instead.
--
-- 'has_portfolio_pages' is a capability in config/ventures.json, held by every
-- venture except ss. DEFAULT_DOC_REQUIREMENTS carries the same condition, so a
-- fresh environment and a migrated one agree. ensureDefaultsSeeded is INSERT OR
-- IGNORE and never updates an existing row, which is why this UPDATE is needed.
--
-- Idempotent: re-running sets the same value.

UPDATE doc_requirements
SET condition = 'has_portfolio_pages'
WHERE scope_type = 'all_ventures'
  AND doc_name_pattern IN ('product-overview.md', 'metrics.md', 'design-spec.md');
