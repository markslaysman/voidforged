-- Rift mobs: aggro and assist range 45 (were 60 / 85).
-- Every rift mob is a Rift_Anachronism of one faction and level 65+, so each one answers every other's call for
-- help (NPC::AIYellForHelp), and the helpers call their own neighbours in turn. With an 85 assist range at every
-- spawn point a single pull chained through whole areas; 45 matches the common aggro range of the zones' own mobs.
-- Applies to rifts opened afterwards.
UPDATE npc_types SET aggroradius = 45, assistradius = 45 WHERE id BETWEEN 1200020 AND 1200023 AND name = 'Rift_Anachronism';
