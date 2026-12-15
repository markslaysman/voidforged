-- Seb: the Way Home portal (npc 1210103), a copy of the rift exit portal 1200009. Rerunnable; no restart needed.
-- Also part of 2026_12_10_01_seb_siege.sql for fresh installs.
DELETE FROM npc_types WHERE id = 1210103;
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 1200009;
UPDATE sb_npc SET id = 1210103, name = 'Way_Home', lastname = 'Back to The Void', loottable_id = 0;
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;
SELECT id, name, race, size FROM npc_types WHERE id IN (1200009, 1210103);
