-- Timestream Angling revert. Only after voyages settle; keep vf_angling_% data buckets (open claims).
-- Do not delete items characters already hold (README step 8).
START TRANSACTION;
DELETE FROM zone WHERE zoneidnumber=69 AND version=77;
DELETE FROM npc_types WHERE id BETWEEN 1210300 AND 1210302;
DELETE FROM items WHERE id BETWEEN 982000 AND 982018;
DELETE FROM spells_new WHERE id BETWEEN 44905 AND 44911;
DELETE FROM titles WHERE title_set BETWEEN 300500 AND 300509;
COMMIT;
