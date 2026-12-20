-- Trio Loadouts (prestige AAs, 2026-12-16): ONE-TIME cleanup of legacy orphan AA rows. PRE-PRESTIGE ONLY.
--
-- Run it ONCE, with the world DOWN, after a full dump, BEFORE the prestige build boots for the first time
-- (tools/deploy_trioloadouts.sh --sql does the checks and the dump). Order: stop old world -> dump -> this script
-- -> aa_free_points.sql -> first boot of the prestige build.
--
-- Why: before prestige, removing a class refunded its AAs (RefundUnusuableAA) but left the rows. With prestige those
-- rows would load again, free. After prestige is live, rows of absent classes are LEGITIMATE dormant AAs (bought,
-- kept, never refunded): this script would delete them with no refund. So it refuses when:
--   * rule_values has any Custom:TrioSwap* row (world boot injects them: the prestige world has booted), or
--   * the data bucket trio_prestige_orphan_cleanup_done exists (it already ran), or
--   * any trio_saved / trio_gems_* bucket exists (players have used Trio Loadouts).
-- Rule (same as orphan_aa_preview.sql): per character, a row whose ability no current class can use (with the zone's
-- multiclass overrides, and Fury of Magic 7+ needing a pure caster) and whose total cost is above 0. Zero-cost rows
-- were refunded 0, so keeping them can't create free points. Kept: grant_only, spent expendables, Mnemonic Retention,
-- abilities no class can use. Only THIS run's rows are deleted (staged in a temporary table), then archived in
-- character_alternate_abilities_orphans_20261216. The mariadb CLI stops at the first error: never use --force.
DELIMITER //
BEGIN NOT ATOMIC
  IF EXISTS (SELECT 1 FROM rule_values WHERE rule_name LIKE 'Custom:TrioSwap%')
     OR EXISTS (SELECT 1 FROM data_buckets WHERE `key` IN ('trio_prestige_orphan_cleanup_done', 'trio_prestige_live_since'))
     OR EXISTS (SELECT 1 FROM data_buckets WHERE `key` = 'trio_saved' OR `key` LIKE 'trio\_gems\_%') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
      'Trio orphan cleanup refused: the prestige world has booted or the cleanup already ran. Dormant AA rows are legitimate now.';
  END IF;
END //
DELIMITER ;

CREATE TABLE IF NOT EXISTS character_alternate_abilities_orphans_20261216 LIKE character_alternate_abilities;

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

DROP TEMPORARY TABLE IF EXISTS trio_orphans_run;
CREATE TEMPORARY TABLE trio_orphans_run LIKE character_alternate_abilities;
INSERT INTO trio_orphans_run
SELECT c.* FROM character_alternate_abilities c
JOIN aa_ability a ON a.first_rank_id = c.aa_id
LEFT JOIN trio_rank_chain ch ON ch.first_id = a.first_rank_id AND ch.n = c.aa_value
JOIN (SELECT d.id, COALESCE(CAST(b.value AS UNSIGNED), 1 << (d.class - 1)) AS bits
      FROM character_data d LEFT JOIN data_buckets b ON b.character_id = d.id AND b.`key` = 'GestaltClasses') cls ON cls.id = c.id
WHERE a.grant_only = 0
  AND NOT (a.charges > 0 AND c.charges < 1)
  AND a.first_rank_id <> 1071
  AND a.id NOT IN (494, 144, 285, 9301)
  AND COALESCE(ch.total, 0) > 0
  AND (CASE WHEN a.id IN (500, 316) THEN 15906 WHEN a.id = 153 THEN 550 WHEN a.id = 271 THEN 320 ELSE a.classes END) <> 0
  AND (((CASE WHEN a.id IN (500, 316) THEN 15906 WHEN a.id = 153 THEN 550 WHEN a.id = 271 THEN 320 ELSE a.classes END) & cls.bits) = 0
       -- Fury of Magic (637): ranks 7+ (aa_value > 6, rank id > 772) need a pure caster (15906), as CanUseAlternateAdvancementRank
       OR (a.first_rank_id = 637 AND c.aa_value > 6 AND (cls.bits & 15906) = 0));

START TRANSACTION;
DELETE c FROM character_alternate_abilities c
JOIN trio_orphans_run o ON o.id = c.id AND o.aa_id = c.aa_id;
INSERT IGNORE INTO character_alternate_abilities_orphans_20261216 SELECT * FROM trio_orphans_run;
INSERT INTO data_buckets (`key`, value, expires)
SELECT 'trio_prestige_orphan_cleanup_done', CONCAT(NOW(), ' rows=', COUNT(*)), 0 FROM trio_orphans_run;
COMMIT;

SELECT value AS cleanup_done FROM data_buckets WHERE `key` = 'trio_prestige_orphan_cleanup_done';
