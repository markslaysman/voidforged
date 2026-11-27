-- Vault Resonance (44690) description (user 2026-11-24): its effects are blank, so the client said "mana regen by zero".
-- Same text as dynamic_items/gen_spell_descriptions.py; description id 1100000 + 44690 % 100000.
START TRANSACTION;
DELETE FROM db_str WHERE id = 1144690 AND type = 6;
INSERT INTO db_str (id, type, value) VALUES (1144690, 6, 'Carries the stats of the stat-only clickies in your vault (slots 61-80) in this one buff. Your stats window cannot show them: type #vaultres to see what it carries and #mystats for your real totals.');
UPDATE spells_new SET descnum = 1144690 WHERE id = 44690;
COMMIT;
