-- Guild hall boss trophies (Phase 3, 2026-11-21). One trophy per raid portal boss (lua_modules/raid_portal.lua
-- portal.BOSSES, 43 bosses): a guild that has killed the boss in the raid portal buys it once at the Guild Steward,
-- and it upgrades by itself from the guild's record (plugins/guild_halls.pl GuildTrophyLook):
--   tint and name plate by highest raid tier: Bronze, Silver, Gold, Platinum, Void (tiers 1-5)
--   bigger at 10 and 25 kills, a glow at 50 and a stronger one at 100
-- A placed trophy is the Hall Trophy NPC (1200127) shown as the boss's own model (Hall_Trophy.lua).

CREATE TABLE IF NOT EXISTS nms_guild_trophy_bosses (
	boss_id      INT UNSIGNED NOT NULL,   -- the raid boss npc_types.id
	name         VARCHAR(64)  NOT NULL,
	roster_tier  TINYINT UNSIGNED NOT NULL,   -- the raid portal tier it is listed at
	race         SMALLINT UNSIGNED NOT NULL,
	gender       TINYINT UNSIGNED NOT NULL,
	texture      TINYINT UNSIGNED NOT NULL,
	helmtexture  TINYINT UNSIGNED NOT NULL,
	size         FLOAT NOT NULL,
	PRIMARY KEY (boss_id)
);

CREATE TABLE IF NOT EXISTS nms_guild_trophy_records (
	guild_id   INT UNSIGNED NOT NULL,
	boss_id    INT UNSIGNED NOT NULL,
	best_tier  TINYINT UNSIGNED NOT NULL DEFAULT 0,
	kills      INT UNSIGNED NOT NULL DEFAULT 0,
	last_kill  DATETIME NULL,
	PRIMARY KEY (guild_id, boss_id)
);

CREATE TABLE IF NOT EXISTS nms_guild_trophies (
	guild_id  INT UNSIGNED NOT NULL,
	boss_id   INT UNSIGNED NOT NULL,
	zone      VARCHAR(32) NULL,   -- NULL: in storage
	x FLOAT NOT NULL DEFAULT 0, y FLOAT NOT NULL DEFAULT 0, z FLOAT NOT NULL DEFAULT 0, heading FLOAT NOT NULL DEFAULT 0,
	bought_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
	PRIMARY KEY (guild_id, boss_id)
);

CREATE TEMPORARY TABLE gh_roster (boss_id INT UNSIGNED NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL, tier TINYINT UNSIGNED NOT NULL);
INSERT INTO gh_roster (boss_id, name, tier) VALUES
	(73057, 'Lady Vox', 1),
	(207001, 'Saryrn', 4),
	(214113, 'Rallos Zek the Warlord', 4),
	(32040, 'Lord Nagafen', 1),
	(89154, 'Trakanon', 1),
	(2000552, 'Innoruuk', 1),
	(108510, 'Phara Dar', 1),
	(108053, 'Xygoz', 1),
	(108047, 'Nexona', 1),
	(108509, 'Silverwing', 1),
	(114106, 'Lord Yelinak', 2),
	(124103, 'Lord Koi`Doken', 2),
	(124037, 'Dozekar the Cursed', 2),
	(112025, 'Velketor the Sorcerer', 2),
	(128045, 'The Final Arbiter', 2),
	(120005, 'Sontalak', 2),
	(124155, 'Vulak`Aerr', 2),
	(159691, 'Lord Inquisitor Seru', 3),
	(164078, 'Thought Horror Overfiend', 3),
	(162076, 'High Priest of Ssraeshza', 3),
	(162190, 'Xerkizh the Creator', 3),
	(158007, 'Kaas Thox Xi Aten Ha Ra', 3),
	(158096, 'Aten Ha Ra', 3),
	(217054, 'Fennin Ro', 4),
	(220006, 'Mithaniel Marr', 4),
	(200055, 'Bertoxxulous', 4),
	(127098, 'Tunare', 2),
	(113215, 'King Tormax', 2),
	(126160, 'Bristlebane', 2),
	(162227, 'Emperor Ssraeshza', 3),
	(215056, 'Xegony', 4),
	(212025, 'Solusek Ro', 4),
	(209026, 'Agnarr the Storm Lord', 4),
	(215053, 'Muzlakh the Chosen', 4),
	(223201, 'Quarm', 5),
	(223168, 'Rallos Zek', 5),
	(223075, 'Terris Thule', 5),
	(223078, 'Vallon Zek', 5),
	(223167, 'Innoruuk (Plane of Time)', 5),
	(296065, 'Noqufiel', 5),
	(298055, 'Tunat`Muram Cuu Vauax', 5),
	(297056, 'Ancient Cragbeast Matriarch', 5),
	(284080, 'Zun`Muram Votal', 5);

INSERT INTO nms_guild_trophy_bosses (boss_id, name, roster_tier, race, gender, texture, helmtexture, size)
SELECT r.boss_id, r.name, r.tier, n.race, n.gender, n.texture, n.helmtexture, n.size
FROM gh_roster r JOIN npc_types n ON n.id = r.boss_id
ON DUPLICATE KEY UPDATE name = VALUES(name), roster_tier = VALUES(roster_tier), race = VALUES(race),
	gender = VALUES(gender), texture = VALUES(texture), helmtexture = VALUES(helmtexture), size = VALUES(size);
DROP TEMPORARY TABLE gh_roster;

-- The Hall Trophy NPC: looks, name and glow come from its script; it can't be attacked or moved
CREATE TEMPORARY TABLE gh_npc SELECT * FROM npc_types WHERE id = 1200120;   -- Hall_Banker: same flags
UPDATE gh_npc SET id = 1200127, name = 'Hall_Trophy', lastname = '', class = 1, level = 1, runspeed = 0,
	walkspeed = 0, findable = 0, trackable = 0;
INSERT INTO npc_types SELECT * FROM gh_npc;
DROP TEMPORARY TABLE gh_npc;
