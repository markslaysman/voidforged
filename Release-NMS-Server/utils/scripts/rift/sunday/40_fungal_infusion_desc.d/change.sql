-- Fungal Infusion (2644) description (user 2026-11-25): the stock text only named the mana, but the spell also gives
-- endurance and removes 4 x 25 curse counters. Only this spell uses description 2644.
START TRANSACTION;
UPDATE db_str SET value = 'Covers you with regenerating fungal spores, increasing your mana by #1 and your endurance by #2, and removes up to 100 curse counters.' WHERE id = 2644 AND type = 6;
COMMIT;
