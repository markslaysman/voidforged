-- Guild hall NPCs stand out front, where the Porter drops members (-45, -9), in both T1 hall zones (version 60).
-- The rest stand in a line 15 ft west of the arrival point (+X is west), and the Doorman stands between that line
-- and the arrival point. All face east, toward the keep. Server FixZ settles them on the ground.
-- (First try at x -63/-55 put them on the keep's roof.)
UPDATE spawn2 s2 JOIN spawnentry se ON se.spawngroupID = s2.spawngroupID
SET s2.x = CASE se.npcID
		WHEN 1200123 THEN -38   -- Hall_Doorman
		ELSE -30 END,
	s2.y = CASE se.npcID
		WHEN 1200123 THEN -9
		WHEN 1200122 THEN -39   -- Hall_Hearthkeeper
		WHEN 1200119 THEN -29   -- Guild_Hall_Mystic
		WHEN 1200120 THEN -19   -- Hall_Banker
		WHEN 1200126 THEN 1     -- Hall_Guild_Banker
		WHEN 1200121 THEN 11    -- Hall_Tribute_Master
		END,
	s2.z = 18,
	s2.heading = 384
WHERE s2.zone IN ('highkeep', 'highpasskeep') AND s2.version = 60
	AND se.npcID IN (1200119, 1200120, 1200121, 1200122, 1200123, 1200126);
