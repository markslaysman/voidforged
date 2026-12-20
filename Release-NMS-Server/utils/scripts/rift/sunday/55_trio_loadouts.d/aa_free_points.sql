-- Trio Loadouts: free AA points per character (REQUIRED with the prestige build; safe to run any time, idempotent).
-- The zone records every free grant (ignore_cost: plugin::GrantClassAA, auto grants, GM increments) in this table,
-- and ResetAA refunds only total cost minus these points. Without the table ResetAA refuses (and says so).
-- The backfill below covers grants made before this build, from plugin::GrantClassAA's rules
-- (runtime/plugins/NMS_multiclass_utils.pl): every owned row of a granted ability counts its ranks up to the granted
-- rank (at the character's current level) as free. Rerunning keeps the larger value per row (GREATEST), never sums.
CREATE TABLE IF NOT EXISTS character_aa_free_points (
  character_id INT UNSIGNED NOT NULL,
  aa_id        INT UNSIGNED NOT NULL COMMENT 'aa_ability.id',
  points       INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (character_id, aa_id)
) ENGINE=InnoDB;

DROP TEMPORARY TABLE IF EXISTS trio_grant_rules;
CREATE TEMPORARY TABLE trio_grant_rules (ability_id INT UNSIGNED, min_level INT, ranks INT);
-- plugin::GrantClassAA, any level (union over classes, max ranks)
INSERT INTO trio_grant_rules VALUES
 (3731,1,1),(800,1,1),(733,1,1),(552,1,1),(109,1,1),(41,1,1),(169,1,1),(254,1,1),(73,1,1),(3820,1,1),(6001,1,1),
 (84,1,1),(878,1,1),(219,1,1),(462,1,1),(697,1,1),(749,1,1),(125,1,1),(1215,1,1),(250,1,1),(6000,1,1),(185,1,1),
 (3815,1,1),(206,1,1),(468,1,1),(212,1,1),(187,1,5),(359,1,1),(94,1,1),(124,1,1),(204,1,1),(790,1,1),(9503,1,1),
 (447,1,1),(431,1,1),(52,1,1),(172,1,1),(776,1,1),(266,1,1),(8342,1,1),(55,1,1),(217,1,1),(8701,1,1),(195,1,3),
 (11080,1,1),(986,1,1);
-- level gated: Lay on Hands / Harm Touch rank 2..11 at 5..50, Archery Master 1/2 at 20/40, Distant Strike at 20
INSERT INTO trio_grant_rules VALUES
 (6001,5,2),(6001,10,3),(6001,15,4),(6001,20,5),(6001,25,6),(6001,30,7),(6001,35,8),(6001,40,9),(6001,45,10),(6001,50,11),
 (6000,5,2),(6000,10,3),(6000,15,4),(6000,20,5),(6000,25,6),(6000,30,7),(6000,35,8),(6000,40,9),(6000,45,10),(6000,50,11),
 (82,20,1),(82,40,2),(376,20,1);
-- level 50 with multiclassing (or seasonal)
INSERT INTO trio_grant_rules VALUES
 (2011,50,1),(735,50,1),(3500,50,1),(557,50,1),(825,50,1),(393,50,1),(206,50,2),(1246,50,1),(1174,50,1),(151,50,1),
 (710,50,1),(1211,50,1),(16001,50,1),(8700,50,1),(1240,50,1),(247,50,1),(133,50,1);

DROP TEMPORARY TABLE IF EXISTS trio_rank_chain;
CREATE TEMPORARY TABLE trio_rank_chain (first_id INT UNSIGNED, n INT, total INT, PRIMARY KEY (first_id, n));
INSERT INTO trio_rank_chain
WITH RECURSIVE chain(first_id, rank_id, n, total) AS (
    SELECT a0.first_rank_id, r0.id, 1, r0.cost FROM aa_ability a0 JOIN aa_ranks r0 ON r0.id = a0.first_rank_id
    UNION ALL
    SELECT chain.first_id, r1.id, chain.n + 1, chain.total + r1.cost
    FROM chain JOIN aa_ranks rp ON rp.id = chain.rank_id JOIN aa_ranks r1 ON r1.id = rp.next_id
    WHERE chain.n < 300 AND rp.next_id > 0
)
SELECT DISTINCT first_id, n, total FROM chain; -- aa_ability has duplicate first_rank_ids (same chain)

INSERT INTO character_aa_free_points (character_id, aa_id, points)
SELECT x.character_id, x.aa_id, x.points FROM (
  SELECT c.id AS character_id, a.id AS aa_id, ch.total AS points
  FROM character_alternate_abilities c
  JOIN character_data cd ON cd.id = c.id
  JOIN aa_ability a ON a.first_rank_id = c.aa_id
  JOIN (SELECT g.ability_id, d.id AS character_id, MAX(g.ranks) AS granted
        FROM trio_grant_rules g JOIN character_data d ON d.level >= g.min_level
        GROUP BY g.ability_id, d.id) gr ON gr.ability_id = a.id AND gr.character_id = c.id
  JOIN trio_rank_chain ch ON ch.first_id = a.first_rank_id AND ch.n = LEAST(c.aa_value, gr.granted)
  WHERE ch.total > 0
) x
ON DUPLICATE KEY UPDATE points = GREATEST(character_aa_free_points.points, VALUES(points));

SELECT COUNT(*) AS free_point_rows, COUNT(DISTINCT character_id) AS characters, COALESCE(SUM(points),0) AS free_points
FROM character_aa_free_points;
