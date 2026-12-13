-- Silan Breach (911): EverQuest campfire (global model IT78, gequip) at the camp and the Hunting Grounds. Rerunnable.
DELETE FROM object WHERE zoneid = 911 AND objectname = 'IT78_ACTORDEF';
INSERT INTO object (zoneid, version, xpos, ypos, zpos, heading, itemid, charges, objectname, type, icon, size_percentage,
  unknown24, unknown60, unknown64, unknown68, unknown72, unknown76, unknown84, size, solid_type, incline, tilt_x, tilt_y,
  display_name, min_expansion, max_expansion)
VALUES
 (911, 0, -1050, 40, 103.9, 0, 0, 0, 'IT78_ACTORDEF', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0, 0, NULL, -1, -1),
 (911, 0, -260, 1330, 99.4, 0, 0, 0, 'IT78_ACTORDEF', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0, 0, NULL, -1, -1);
SELECT id, xpos, ypos, zpos, objectname FROM object WHERE zoneid = 911;
