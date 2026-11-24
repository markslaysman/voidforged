-- 2026-11-23: Rift Guardian base HP 34500 -> 100000 (rogues killed it too fast). Tier scaling (+25% of base per tier) unchanged.
-- undo: UPDATE npc_types SET hp = 34500 WHERE id = 1200001;
UPDATE npc_types SET hp = 100000 WHERE id = 1200001 AND name = 'Rift_Guardian';
