-- The Waypoints map's Guild Hall entry (category 8, beside The Void). Nobody unlocks it: the server lights it for a
-- member whose guild has a hall copy open (data bucket gh_hall_current_<guild>) and sends them into that copy at these
-- coordinates, the T1 hall's front doors (zone/nms_waypoints.cpp, NMS_GUILD_HALL_WAYPOINT). Before that server build
-- is live the entry shows greyed out for everyone. Zones read the list when they boot.

INSERT INTO nms_waypoints (shortname, long_name, category, x, y, z, heading)
VALUES ('nms_guild_hall', 'Guild Hall', 8, -45, -9, 18, 384);
