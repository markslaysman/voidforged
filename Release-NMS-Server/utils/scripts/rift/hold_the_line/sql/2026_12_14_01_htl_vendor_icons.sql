-- Hold the Line vendor icons (user 2026-12-14): every clicky the Warden sells had the same icon (2045, copied from
-- item 40605). Each gets its own. Mounts keep their bridle/saddle icons. Run after 2026_12_06_02_htl_vendor.sql.
-- Revert: UPDATE items SET icon = 2045 WHERE id BETWEEN 810020 AND 810039;
START TRANSACTION;
UPDATE items SET icon = 2233 WHERE id = 810020;  -- Chronal Ascension: gold crest on blue
UPDATE items SET icon = 1052 WHERE id = 810021;  -- Lure of the Line: hook and lure
UPDATE items SET icon = 1327 WHERE id = 810022;  -- Sanctuary of the Line: pale glowing sphere
UPDATE items SET icon = 1474 WHERE id = 810023;  -- Breath of the Line: blue droplet
UPDATE items SET icon = 1296 WHERE id = 810024;  -- Call of the Line: horn
UPDATE items SET icon = 593  WHERE id = 810025;  -- Call of Heroes: long war horn
UPDATE items SET icon = 2262 WHERE id = 810026;  -- Avengers, Assemble: horned crest
UPDATE items SET icon = 1305 WHERE id = 810030;  -- Chronal Bulwark Charm: gold shield crest
UPDATE items SET icon = 2085 WHERE id = 810031;  -- Chronal Mind Charm: purple swirl orb
UPDATE items SET icon = 2361 WHERE id = 810032;  -- Chronal Fury Charm: flaming orb
UPDATE items SET icon = 2099 WHERE id = 810033;  -- Prismatic Bastion Charm: rainbow orb
UPDATE items SET icon = 736  WHERE id = 810034;  -- Chronal Thorns Charm: spiked star
UPDATE items SET icon = 1306 WHERE id = 810035;  -- Chronal Guard Charm: eye shield
UPDATE items SET icon = 2256 WHERE id = 810036;  -- Chronal Sympathy Charm: blue sigil orb
UPDATE items SET icon = 1413 WHERE id = 810037;  -- Chronal Aegis Charm: silver round shield
UPDATE items SET icon = 2128 WHERE id = 810038;  -- Chronal Stride Charm: boots
UPDATE items SET icon = 2312 WHERE id = 810039;  -- Chronal Ascent Charm: blue feather
COMMIT;
