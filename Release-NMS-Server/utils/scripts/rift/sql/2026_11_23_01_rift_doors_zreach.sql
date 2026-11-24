-- 2026-11-23: rift aggro through walls and from above.
-- Doors aren't in the server map, so closed doors never blocked line of sight. Plain doors are removed from the
-- rift copy (instance version) of every rift zone; normal zones keep theirs. Teleport doors, doors a switch
-- opens (and the switches themselves) stay. The removed rows are kept in doors_bak_2026_11_23_riftdoors.
-- Aggro:MaxZDiff 35 -> 20 (all zones): mobs on ledges far above or below stop aggroing.
CREATE TABLE IF NOT EXISTS doors_bak_2026_11_23_riftdoors AS
SELECT * FROM doors WHERE ((zone='codecay' AND version=1) OR (zone='sebilis' AND version=1) OR (zone='chardok' AND version=1) OR (zone='befallen' AND version=1) OR (zone='karnor' AND version=1) OR (zone='mistmoore' AND version=1) OR (zone='fearplane' AND version=1) OR (zone='cazicthule' AND version=1) OR (zone='charasis' AND version=1) OR (zone='permafrost' AND version=1) OR (zone='sleeper' AND version=1) OR (zone='hateplaneb' AND version=2) OR (zone='akheva' AND version=1) OR (zone='griegsend' AND version=1) OR (zone='dreadspire' AND version=2) OR (zone='soldungb' AND version=2) OR (zone='kael' AND version=1) OR (zone='oldkaesoraa' AND version=1) OR (zone='anguish' AND version=1) OR (zone='frostcrypt' AND version=1) OR (zone='convorteum' AND version=1) OR (zone='somnium' AND version=1) OR (zone='riftseekers' AND version=1) OR (zone='chapterhouse' AND version=1) OR (zone='ashengate' AND version=1) OR (zone='stillmoona' AND version=10) OR (zone='stillmoonb' AND version=8) OR (zone='corathus' AND version=2) OR (zone='westkorlach' AND version=4) OR (zone='drachnidhive' AND version=6) OR (zone='eastkorlach' AND version=2) OR (zone='elddar' AND version=1) OR (zone='theater' AND version=1) OR (zone='bloodmoon' AND version=1) OR (zone='dragonscale' AND version=1) OR (zone='mechanotus' AND version=1) OR (zone='hillsofshade' AND version=1) OR (zone='bertoxtemple' AND version=1) OR (zone='fungalforest' AND version=1) OR (zone='shiningcity' AND version=1) OR (zone='lichencreep' AND version=1) OR (zone='underquarry' AND version=1) OR (zone='morellcastle' AND version=1) OR (zone='beastdomain' AND version=1) OR (zone='sarithcity' AND version=1) OR (zone='resplendent' AND version=1) OR (zone='cityofbronze' AND version=1) OR (zone='xorbb' AND version=1) OR (zone='crystalshard' AND version=1) OR (zone='kaelshard' AND version=1) OR (zone='grelleth' AND version=1) OR (zone='breedinggrounds' AND version=1) OR (zone='eviltree' AND version=1))
  AND (name LIKE '%DOOR%' OR name LIKE '%GATE%')
  AND name NOT LIKE '%SWITCH%' AND name NOT LIKE '%WHEEL%'
  AND (dest_zone IS NULL OR dest_zone IN ('', 'NONE'))
  AND triggerdoor = 0;
START TRANSACTION;
DELETE d FROM doors d JOIN doors_bak_2026_11_23_riftdoors b ON b.id = d.id;
UPDATE rule_values SET rule_value = '20' WHERE rule_name = 'Aggro:MaxZDiff';
COMMIT;
-- undo:
-- INSERT INTO doors SELECT * FROM doors_bak_2026_11_23_riftdoors;
-- UPDATE rule_values SET rule_value = '35' WHERE rule_name = 'Aggro:MaxZDiff';
