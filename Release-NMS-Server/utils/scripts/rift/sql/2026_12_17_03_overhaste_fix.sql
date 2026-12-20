-- 2026-12-17 bug sweep item 1: overhaste (SPA 119) values under 100 act as a slow.
-- NMS stores positive v3 haste as value - 100 (zone/bonuses.cpp SE_AttackSpeed3), which fits stock data
-- (Taelosian Guard 108, Desperation 130) but turns small values into -70..-95 haste. Add 100 to every
-- SPA 119 value between 1 and 99: Cascading Rage IV-XIII (50), Hollow Refrain I-V, Unmaking Frenzy I-V,
-- Chronal Fury (60 rows on 12-17). Generators fixed too (gen_weapon_procs.py 10->110, htl_spells.json 30->130).
-- Spells load at boot: live at the next restart. Undo: restore from spells_new_bak_2026_12_17_overhaste.
CREATE TABLE IF NOT EXISTS spells_new_bak_2026_12_17_overhaste AS
  SELECT * FROM spells_new WHERE 119 IN (effectid1,effectid2,effectid3,effectid4,effectid5,effectid6,
                                         effectid7,effectid8,effectid9,effectid10,effectid11,effectid12);
UPDATE spells_new SET effect_base_value1 = effect_base_value1 + 100 WHERE effectid1 = 119 AND effect_base_value1 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value2 = effect_base_value2 + 100 WHERE effectid2 = 119 AND effect_base_value2 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value3 = effect_base_value3 + 100 WHERE effectid3 = 119 AND effect_base_value3 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value4 = effect_base_value4 + 100 WHERE effectid4 = 119 AND effect_base_value4 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value5 = effect_base_value5 + 100 WHERE effectid5 = 119 AND effect_base_value5 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value6 = effect_base_value6 + 100 WHERE effectid6 = 119 AND effect_base_value6 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value7 = effect_base_value7 + 100 WHERE effectid7 = 119 AND effect_base_value7 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value8 = effect_base_value8 + 100 WHERE effectid8 = 119 AND effect_base_value8 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value9 = effect_base_value9 + 100 WHERE effectid9 = 119 AND effect_base_value9 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value10 = effect_base_value10 + 100 WHERE effectid10 = 119 AND effect_base_value10 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value11 = effect_base_value11 + 100 WHERE effectid11 = 119 AND effect_base_value11 BETWEEN 1 AND 99;
UPDATE spells_new SET effect_base_value12 = effect_base_value12 + 100 WHERE effectid12 = 119 AND effect_base_value12 BETWEEN 1 AND 99;
-- Expect 0 rows left:
SELECT COUNT(*) still_under_100 FROM spells_new WHERE (effectid1=119 AND effect_base_value1 BETWEEN 1 AND 99) OR (effectid2=119 AND effect_base_value2 BETWEEN 1 AND 99) OR (effectid3=119 AND effect_base_value3 BETWEEN 1 AND 99) OR (effectid4=119 AND effect_base_value4 BETWEEN 1 AND 99) OR (effectid5=119 AND effect_base_value5 BETWEEN 1 AND 99) OR (effectid6=119 AND effect_base_value6 BETWEEN 1 AND 99) OR (effectid7=119 AND effect_base_value7 BETWEEN 1 AND 99) OR (effectid8=119 AND effect_base_value8 BETWEEN 1 AND 99) OR (effectid9=119 AND effect_base_value9 BETWEEN 1 AND 99) OR (effectid10=119 AND effect_base_value10 BETWEEN 1 AND 99) OR (effectid11=119 AND effect_base_value11 BETWEEN 1 AND 99) OR (effectid12=119 AND effect_base_value12 BETWEEN 1 AND 99);
