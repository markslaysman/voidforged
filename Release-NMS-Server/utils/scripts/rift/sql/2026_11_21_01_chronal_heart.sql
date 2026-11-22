-- Chronal Heart (2026-11-21): the power source item Zebuxoruk gives every character. Its stats and its Radiant
-- Cure click grow with the owner's deepest rift clear; the server builds them (zone/dynamic_items.cpp
-- BuildRiftHeart) and the power source slot counts for this item only (zone/bonuses.cpp). Needs the server build
-- with RIFT_HEART_ITEM_ID = 980100. The base row has no stats; clicktype 4 = must be equipped, no recast
-- delay (2026-11-21 user). Copied from Dull Energeian Fire Orb (33764), a power source item.

CREATE TEMPORARY TABLE ch_item SELECT * FROM items WHERE id = 33764;
UPDATE ch_item SET id = 980100, Name = 'Chronal Heart', lore = '*Chronal Heart', loregroup = -1,
	nodrop = 0, norent = 1, icon = 1003, weight = 0, reqlevel = 0, reclevel = 0, classes = 65535, races = 65535,
	clicktype = 4, clickeffect = 3297, clicklevel = 1, clicklevel2 = 1, casttime = 0, maxcharges = -1,
	recastdelay = 0, recasttype = 0, idfile = 'IT63';
INSERT INTO items SELECT * FROM ch_item;
DROP TEMPORARY TABLE ch_item;
