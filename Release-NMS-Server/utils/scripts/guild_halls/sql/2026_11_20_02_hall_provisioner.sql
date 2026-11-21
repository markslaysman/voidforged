-- Guild hall amenity: the Hall Provisioner (npc 1200125), a merchant with food, drink and spell reagents.
-- No spawn2 row: plugins/guild_halls.pl (GuildHallAmenitiesSpawn, run from the Hall Doorman's timer) spawns it in a
-- guild's hall once that guild buys the "merchant" amenity at the Guild Steward.
-- Reagents: the most used buyable spell components for levels 1-70 (spells_new components1-4).

START TRANSACTION;

CREATE TEMPORARY TABLE gh_npc SELECT * FROM npc_types WHERE id = 1200120;   -- Hall_Banker: same look and flags
UPDATE gh_npc SET id = 1200125, name = 'Hall_Provisioner', lastname = 'Provisions', class = 41, merchant_id = 1200125,
	special_abilities = '19,1^20,1^24,1^35,1';
INSERT INTO npc_types SELECT * FROM gh_npc;
DROP TEMPORARY TABLE gh_npc;

INSERT INTO merchantlist (merchantid, slot, item) VALUES
	-- food, drink, bandages
	(1200125,  1, 13005),  -- Iron Ration
	(1200125,  2, 13007),  -- Ration
	(1200125,  3, 13006),  -- Water Flask
	(1200125,  4, 13087),  -- Bottle of Milk
	(1200125,  5, 13009),  -- Bandages
	-- spell reagents
	(1200125,  6, 13073),  -- Bone Chips
	(1200125,  7, 10015),  -- Malachite
	(1200125,  8, 10028),  -- Peridot
	(1200125,  9, 13080),  -- Tiny Dagger
	(1200125, 10, 10029),  -- Emerald
	(1200125, 11, 10024),  -- Pearl
	(1200125, 12, 10026),  -- Cat's Eye Agate
	(1200125, 13, 10019),  -- Bloodstone
	(1200125, 14, 10020),  -- Jasper
	(1200125, 15, 10022),  -- Amber
	(1200125, 16, 10025),  -- Topaz
	(1200125, 17, 10030),  -- Opal
	(1200125, 18, 10031),  -- Fire Opal
	(1200125, 19, 10034),  -- Sapphire
	(1200125, 20, 10035),  -- Ruby
	(1200125, 21, 10032),  -- Star Ruby
	(1200125, 22, 9962),   -- Tiny Jade Inlaid Coffin
	(1200125, 23, 10092),  -- Fuligan Soulstone of Innoruuk
	(1200125, 24, 16965),  -- Poison Vial
	(1200125, 25, 59654),  -- Lesser Scrying Stone
	(1200125, 26, 59655),  -- Scrying Stone
	(1200125, 27, 59656),  -- Greater Scrying Stone
	(1200125, 28, 13076);  -- Fish Scales

COMMIT;
