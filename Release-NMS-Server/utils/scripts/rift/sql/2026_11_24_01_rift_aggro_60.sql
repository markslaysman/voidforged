-- 2026-11-24: rift archetype aggro radius 45 -> 60 (players slipped past white cons); assist stays 45.
-- undo: UPDATE npc_types SET aggroradius = 45 WHERE id BETWEEN 1200020 AND 1200024 AND name = 'Rift_Anachronism';
UPDATE npc_types SET aggroradius = 60 WHERE id BETWEEN 1200020 AND 1200024 AND name = 'Rift_Anachronism';
