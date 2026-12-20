-- Trio Loadouts (prestige AAs, 2026-12-16): PREVIEW of the legacy orphan AA rows (SELECT only).
-- Meaningful only BEFORE the prestige build first boots: afterwards rows of absent classes are legitimate dormant AAs.
-- Zero-cost rows are not listed (they were refunded 0; the cleanup keeps them).
-- Before prestige, removing a class refunded its AAs (RefundUnusuableAA) but left their rows in
-- character_alternate_abilities. With prestige those rows would become active again (free) when the class returns.
-- Rule: per character, a row whose ability no current class can use was refunded at removal -> it is an orphan.
-- Kept: grant_only abilities and spent expendables (never refunded), abilities no class can use (classes 0, incl.
-- the multiclass overrides 494/144/285/9301), Mnemonic Retention (always usable). Fury of Magic follows the class rule, and its ranks 7+ also need a pure caster
-- (mask 15906): a rank 7+ row without one was refunded whole by RefundUnusuableAA, so it is an orphan too.
-- Classes come from the GestaltClasses bucket (or the base class when there is none), with the zone's multiclass
-- overrides applied (500/316 -> 15906, 153 -> 550, 271 -> 320).
WITH RECURSIVE chain(first_id, rank_id, n, total) AS (
    SELECT DISTINCT a0.first_rank_id, r0.id, 1, r0.cost FROM aa_ability a0 JOIN aa_ranks r0 ON r0.id = a0.first_rank_id
    UNION ALL
    SELECT chain.first_id, r1.id, chain.n + 1, chain.total + r1.cost
    FROM chain JOIN aa_ranks rp ON rp.id = chain.rank_id JOIN aa_ranks r1 ON r1.id = rp.next_id
    WHERE chain.n < 300 AND rp.next_id > 0
)
SELECT c.id AS char_id, cd.name, cls.bits, a.id AS ability, a.name AS ability_name, c.aa_value, c.charges,
       COALESCE(ch.total, 0) AS points
FROM character_alternate_abilities c
JOIN character_data cd ON cd.id = c.id
JOIN aa_ability a ON a.first_rank_id = c.aa_id
LEFT JOIN chain ch ON ch.first_id = a.first_rank_id AND ch.n = c.aa_value
JOIN (SELECT d.id, COALESCE(CAST(b.value AS UNSIGNED), 1 << (d.class - 1)) AS bits
      FROM character_data d LEFT JOIN data_buckets b ON b.character_id = d.id AND b.`key` = 'GestaltClasses') cls ON cls.id = c.id
WHERE a.grant_only = 0
  AND NOT (a.charges > 0 AND c.charges < 1)
  AND a.first_rank_id <> 1071
  AND COALESCE(ch.total, 0) > 0
  AND a.id NOT IN (494, 144, 285, 9301)
  AND (CASE WHEN a.id IN (500, 316) THEN 15906 WHEN a.id = 153 THEN 550 WHEN a.id = 271 THEN 320 ELSE a.classes END) <> 0
  AND (((CASE WHEN a.id IN (500, 316) THEN 15906 WHEN a.id = 153 THEN 550 WHEN a.id = 271 THEN 320 ELSE a.classes END) & cls.bits) = 0
       -- Fury of Magic (637): ranks 7+ (aa_value > 6, rank id > 772) need a pure caster (15906), as CanUseAlternateAdvancementRank
       OR (a.first_rank_id = 637 AND c.aa_value > 6 AND (cls.bits & 15906) = 0))
ORDER BY c.id, a.id;
