-- Prismatic Core (2026-11-21): the augment for the Chronal Heart's one aug slot. The Raid Portal in The Void gives it
-- after a character's first raid portal clear. Its raid defenses grow with the character's raid clears (character
-- data bucket raid_score, each clear adds its raid tier), held to 100 x the highest raid tier cleared; the server
-- builds them (zone/dynamic_items.cpp BuildRaidCore). Aug slot type 23 (augtype bit 4194304) is used by nothing
-- else, so the Core only fits the Heart and the Heart only takes the Core. Needs the server build with
-- RAID_CORE_ITEM_ID = 980101. Copied from Dull Energeian Fire Orb (33764), a stat-less power source item.

UPDATE items SET augslot1type = 23, augslot1visible = 1 WHERE id = 980100;

CREATE TEMPORARY TABLE pc_item SELECT * FROM items WHERE id = 33764;
UPDATE pc_item SET id = 980101, Name = 'Prismatic Core', lore = '*Prismatic Core', loregroup = -1,
	itemtype = 54, augtype = 4194304, slots = 2097152, nodrop = 0, norent = 1, icon = 6478, weight = 0,
	reqlevel = 0, reclevel = 0, classes = 65535, races = 65535, clicktype = 0, clickeffect = 0;
INSERT INTO items SELECT * FROM pc_item;
DROP TEMPORARY TABLE pc_item;
