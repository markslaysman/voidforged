-- 2026-12-17 bug sweep item 7: Chronal reward spells kept the cast/fade text of the stock spells they were
-- copied from (Chronal Strike said it stuns, Lure said skin ignites, Aegolism/Avatar/Gift of Brilliance names).
-- Targeted: only these columns (the full generator SQL would also need descnum, now in htl_spells.json).
-- Spells load at boot: live at the next restart. Client spells_us.txt lines: rerun gen_htl_spells.py <spells_us.txt>.
CREATE TABLE IF NOT EXISTS spells_new_bak_2026_12_17_htlmsg AS SELECT * FROM spells_new WHERE id BETWEEN 44850 AND 44863;
UPDATE spells_new SET cast_on_you='Chronal power hardens around you.', cast_on_other='''s skin hardens with chronal power.', spell_fades='The chronal bulwark fades.' WHERE id=44850; -- Chronal Bulwark
UPDATE spells_new SET cast_on_you='Chronal fury surges through your body.', cast_on_other=' is filled with chronal fury.', spell_fades='The chronal fury fades.' WHERE id=44852; -- Chronal Fury
UPDATE spells_new SET cast_on_you='Your spells echo through time.', cast_on_other=' is surrounded by echoing time.', spell_fades='The chronal sympathy fades.' WHERE id=44856; -- Chronal Sympathy
UPDATE spells_new SET cast_on_you='You are struck by a shard of time.', cast_on_other=' is struck by a shard of time.', spell_fades='' WHERE id=44861; -- Chronal Strike
UPDATE spells_new SET cast_on_you='You are struck by an echo of time.', cast_on_other=' is struck by an echo of time.', spell_fades='' WHERE id=44862; -- Chronal Echo
UPDATE spells_new SET cast_on_you='Time pulls your attention elsewhere.', cast_on_other=' turns, drawn by the pull of time.', spell_fades='' WHERE id=44863; -- Chronal Lure
SELECT id,name,cast_on_you,cast_on_other,spell_fades,descnum FROM spells_new WHERE id BETWEEN 44850 AND 44863;
