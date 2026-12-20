-- 2026-12-17 bug sweep item 4: Child of Bertoxxulous (pets type skel_pet_65_) ladder was out of order.
-- p25 = level 65, p30 (npc 921) = level 64 (mage/enchanter p30 pets are 66), p35 (npc 922) = a broken stock row
-- (5,830 HP, 23-95 damage, no resists), p40 = level 68. Put p30 at 66 and p35 between p30 and p40.
-- New pets after a zone restart (npc_types load per zone). Undo: restore from npc_types_bak_2026_12_17_necropet.
CREATE TABLE IF NOT EXISTS npc_types_bak_2026_12_17_necropet AS SELECT * FROM npc_types WHERE id IN (921, 922);
UPDATE npc_types SET level = 66 WHERE id = 921;
UPDATE npc_types SET level = 67, hp = 7750, mindmg = 175, maxdmg = 212, AC = 288,
       STR = 255, STA = 255, DEX = 255, AGI = 255, MR = 300, FR = 300, CR = 300, PR = 300, DR = 300,
       accuracy = 160, special_abilities = '2,1^5,1^6,1^7,1^8,1^9,1^10,1^14,1^17,1'
 WHERE id = 922;
SELECT id, name, level, hp, mindmg, maxdmg, AC, MR, accuracy, special_abilities FROM npc_types WHERE id IN (920, 921, 922, 1120001131);
