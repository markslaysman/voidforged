-- Hold the Line vendor (2026-12-06): the Warden of the Line sells these for Chronal Marks (alternate currency 4),
-- all at 50,000 Marks, no cooldowns (the price is the throttle). Run AFTER 2026_12_05_01_laststand.sql (it deletes
-- items 810000-810099) and 2026_12_06_01_htl_spells.sql (spells 44850-44863). Safe to rerun.
-- Scripts: quests/global/items/810020.lua (level 65 + 1,000 AA under level 10), 810025/810026.lua (group / raid call,
-- lua_modules/htl_call.lua). 810022 Divine Aura, 810023 Divine Resurrection (full restore, no sickness, no XP loss),
-- 810024 Call of the Hero, all instant. Mounts are No Trade copies of the existing bridles.
START TRANSACTION;
DELETE FROM merchantlist WHERE merchantid = 1210000;
DELETE FROM items WHERE id BETWEEN 810020 AND 810049;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 40605;
UPDATE htl_item SET id = 810020, Name = 'Chronal Ascension', lore = 'Chronal Ascension', clickeffect = 11657, clicktype = 3, maxcharges = 1, stacksize = 1, nodrop = 1, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810021, Name = 'Lure of the Line', lore = 'Lure of the Line', clickeffect = 44863, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810022, Name = 'Sanctuary of the Line', lore = 'Sanctuary of the Line', clickeffect = 13835, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810023, Name = 'Breath of the Line', lore = 'Breath of the Line', clickeffect = 2738, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810024, Name = 'Call of the Line', lore = 'Call of the Line', clickeffect = 16531, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810025, Name = 'Call of Heroes', lore = 'Call of Heroes', clickeffect = 11657, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810026, Name = 'Avengers, Assemble', lore = 'Avengers, Assemble', clickeffect = 11657, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810030, Name = 'Chronal Bulwark Charm', lore = 'Chronal Bulwark Charm', clickeffect = 44850, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810031, Name = 'Chronal Mind Charm', lore = 'Chronal Mind Charm', clickeffect = 44851, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810032, Name = 'Chronal Fury Charm', lore = 'Chronal Fury Charm', clickeffect = 44852, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810033, Name = 'Prismatic Bastion Charm', lore = 'Prismatic Bastion Charm', clickeffect = 44853, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810034, Name = 'Chronal Thorns Charm', lore = 'Chronal Thorns Charm', clickeffect = 44854, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810035, Name = 'Chronal Guard Charm', lore = 'Chronal Guard Charm', clickeffect = 44855, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810036, Name = 'Chronal Sympathy Charm', lore = 'Chronal Sympathy Charm', clickeffect = 44856, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810037, Name = 'Chronal Aegis Charm', lore = 'Chronal Aegis Charm', clickeffect = 44857, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810038, Name = 'Chronal Stride Charm', lore = 'Chronal Stride Charm', clickeffect = 44858, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
UPDATE htl_item SET id = 810039, Name = 'Chronal Ascent Charm', lore = 'Chronal Ascent Charm', clickeffect = 44859, clicktype = 5, maxcharges = -1, stacksize = 1, nodrop = 0, casttime = 0, casttime_ = 0, recastdelay = 0, recasttype = 0, itemtype = 11;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 40603;
UPDATE htl_item SET id = 810040, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 40679;
UPDATE htl_item SET id = 810041, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 43970;
UPDATE htl_item SET id = 810042, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 43969;
UPDATE htl_item SET id = 810043, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 40604;
UPDATE htl_item SET id = 810044, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 41264;
UPDATE htl_item SET id = 810045, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 17721;
UPDATE htl_item SET id = 810046, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 17722;
UPDATE htl_item SET id = 810047, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 51872;
UPDATE htl_item SET id = 810048, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
CREATE TEMPORARY TABLE htl_item SELECT * FROM items WHERE id = 40644;
UPDATE htl_item SET id = 810049, nodrop = 0;
INSERT INTO items SELECT * FROM htl_item;
DROP TEMPORARY TABLE htl_item;
-- The Warden becomes a merchant (right-click opens the shop; hailing still talks)
UPDATE npc_types SET class = 70, merchant_id = 1210000, alt_currency_id = 4 WHERE id = 1210000;
INSERT INTO merchantlist (merchantid, slot, item, alt_currency_cost, classes_required, bucket_name, bucket_value, bucket_comparison) VALUES
  (1210000, 1, 810020, 50000, 65535, '', '', 0),
  (1210000, 2, 810021, 50000, 65535, '', '', 0),
  (1210000, 3, 810022, 50000, 65535, '', '', 0),
  (1210000, 4, 810023, 50000, 65535, '', '', 0),
  (1210000, 5, 810024, 50000, 65535, '', '', 0),
  (1210000, 6, 810025, 50000, 65535, '', '', 0),
  (1210000, 7, 810026, 50000, 65535, '', '', 0),
  (1210000, 8, 810030, 50000, 65535, '', '', 0),
  (1210000, 9, 810031, 50000, 65535, '', '', 0),
  (1210000, 10, 810032, 50000, 65535, '', '', 0),
  (1210000, 11, 810033, 50000, 65535, '', '', 0),
  (1210000, 12, 810034, 50000, 65535, '', '', 0),
  (1210000, 13, 810035, 50000, 65535, '', '', 0),
  (1210000, 14, 810036, 50000, 65535, '', '', 0),
  (1210000, 15, 810037, 50000, 65535, '', '', 0),
  (1210000, 16, 810038, 50000, 65535, '', '', 0),
  (1210000, 17, 810039, 50000, 65535, '', '', 0),
  (1210000, 18, 810040, 50000, 65535, '', '', 0),
  (1210000, 19, 810041, 50000, 65535, '', '', 0),
  (1210000, 20, 810042, 50000, 65535, '', '', 0),
  (1210000, 21, 810043, 50000, 65535, '', '', 0),
  (1210000, 22, 810044, 50000, 65535, '', '', 0),
  (1210000, 23, 810045, 50000, 65535, '', '', 0),
  (1210000, 24, 810046, 50000, 65535, '', '', 0),
  (1210000, 25, 810047, 50000, 65535, '', '', 0),
  (1210000, 26, 810048, 50000, 65535, '', '', 0),
  (1210000, 27, 810049, 50000, 65535, '', '', 0);
COMMIT;
SELECT (SELECT COUNT(*) FROM items WHERE id IN (810020, 810021, 810022, 810023, 810024, 810025, 810026, 810030, 810031, 810032, 810033, 810034, 810035, 810036, 810037, 810038, 810039, 810040, 810041, 810042, 810043, 810044, 810045, 810046, 810047, 810048, 810049)) AS items_27, (SELECT COUNT(*) FROM merchantlist WHERE merchantid = 1210000) AS merchant_rows_27;
