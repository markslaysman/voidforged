"""Spell descriptions for the rift item effects that have none (user 2026-11-21).

    python gen_spell_descriptions.py <client dir> <spells.tsv> [<spells.tsv> ...]

The tier weapon procs and sympathetics (44100-44579, gen_weapon_procs.py), the raid augment effects that have no
stock text (Prismatic Dominance, Impending Chronostorm, Impending Rune and their raid tier copies 44600-44679), the
raid augment proc ranks (44761-44784, rift/gen_raid_aug_procs_sql.py), and Radiant Cure get a description. Each one gets its own description id, 1100000 + (spell id mod 100000), with the
numbers of that rank written out.

The TSVs are `SELECT id, name, buffduration, aoerange, targettype, descnum, effectid1, effect_base_value1,
effect_limit_value1, max1, ... effectid12, ..., max12 FROM spells_new` with a header row, from the live DB (the raid
tier copies from a rolled-back run of 2026_11_15_01_raid_aug_effects.sql until it is applied).

Writes:
  - rift/sql/2026_11_21_04_spell_descriptions.sql: spells_new.descnum, and the text in db_str (type 6)
  - the client's dbstr_us.txt and Resources/dbstr_us.txt: the type 6 lines, replaced or appended
  - the client's spells_us.txt: field 156 (descnum) of each spell
Run it again after the procs or raid copies change; it replaces its own lines.
"""
import csv
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DESC_BASE = 1100000
DESCNUM_FIELD = 155  # 0-based: spells_us.txt field 156, spells_new column 156

client, tsvs = sys.argv[1], sys.argv[2:]
spells = {}
for path in tsvs:
    rows = list(csv.reader(open(path, encoding='utf-8'), delimiter='\t'))
    for r in rows[1:]:
        if len(r) == len(rows[0]) and r[0].isdigit():
            spells[int(r[0])] = dict(zip(rows[0], r))


def fx(sid, spa, nth=1):
    """(base, limit, max) of the nth slot with this SPA."""
    s = spells[sid]
    for k in range(1, 13):
        if int(s[f'effectid{k}']) == spa:
            nth -= 1
            if nth == 0:
                return int(s[f'effect_base_value{k}']), int(s[f'effect_limit_value{k}']), int(s[f'max{k}'])
    raise KeyError(f'{sid} has no SPA {spa}')


def amt(sid, spa=0, nth=1):
    return f'{abs(fx(sid, spa, nth)[0]):,}'


def dur(sid):
    sec = int(spells[sid]['buffduration']) * 6
    if sec >= 120 and sec % 60 == 0:
        return f'{sec // 60} minutes'
    return f'{sec} seconds'


def secs(n):
    return f'{n:g} second' + ('' if n == 1 else 's')


def slow(sid):
    return 100 - fx(sid, 11)[0]


# Group trickle heals of Voidlight Mend and Null Absolution (recourse spells 44785-44789 and 44260-44264,
# rift/sunday/make_heal_trickles_step.py, 2026-11-29): 100 x the gear tier multiplier
def trickle(sid):
    return f'{round(100 * [1.0, 1.5, 2.0, 2.5, 3.0][(sid - 44100) % 5]):,}'


# Tier weapon procs and sympathetics (each entry is a lambda so only family n's spells are read): id = 44100 + (n - 1) * 15 + role * 5 + (tier - 1); p, a, b = roles 0, 1, 2
def weapon(n, p, a, b):
    return {
        1: lambda: {p: f'Strikes your target with void energy for {amt(p)} damage. A quarter of the time the moment repeats a second later and hits again for {amt(a)} damage.',
            a: f'The severed moment repeats, striking for {amt(a)} damage.'},
        2: lambda: {p: f'Adds {amt(p, 92)} hate on your target and wraps you in a rune that absorbs {amt(a, 55)} damage for {dur(a)}. When the rune breaks it bursts for {amt(b)} damage to enemies within 30 feet of you.',
            a: f'Absorbs {amt(a, 55)} damage for {dur(a)}. When the rune breaks it bursts for {amt(b)} damage to enemies within 30 feet.',
            b: f'Void energy bursts outward for {amt(b)} damage to enemies within 30 feet.'},
        3: lambda: {p: f'Sears your target for {amt(p)} damage, heals your group for {trickle(p)} hit points, and promises your group a heal of {amt(b)} hit points 6 seconds later. Promises stack up to 5.',
            a: f'In 6 seconds this promise heals you for {amt(b)} hit points.',
            b: f'Heals you for {amt(b)} hit points.'},
        4: lambda: {p: f'Your group gains {amt(p, 119)}% melee haste and {amt(p, 15)} mana every 6 seconds for {dur(p)}.'},
        5: lambda: {p: f'Void arrows strike your target and enemies near it for {amt(p)} damage.'},
        6: lambda: {p: f'Unmakes your target for {amt(p)} damage, doubled against a target below 25% health. A killing blow in the next {dur(b)} sends you into a frenzy: {amt(a, 2)} attack and {amt(a, 119)}% melee haste for {dur(a)}.',
            a: f'Increases your attack by {amt(a, 2)} and melee haste by {amt(a, 119)}% for {dur(a)}.',
            b: f'A killing blow while this lasts sends you into an Unmaking Frenzy.'},
        7: lambda: {p: f'A wave of void water deals {amt(p)} damage and slows your target\'s movement by {amt(p, 3)}% for {dur(p)}. The undertow then deals {amt(a)} damage every 6 seconds for {dur(a)}.',
            a: f'Deals {amt(a)} damage every 6 seconds for {dur(a)}.'},
        8: lambda: {p: f'You slip out of time: deals {amt(p)} damage and lowers your hate by {amt(p, 92)}. Your next Backstab in the next {dur(a)} is a certain critical hit.',
            a: f'Your next Backstab in the next {dur(a)} is a certain critical hit.'},
        9: lambda: {p: f'A void disease deals {amt(p)} damage every 6 seconds and slows your target\'s attacks by {slow(p)}% for {dur(p)}.'},
        10: lambda: {p: f'Voices from the Void lower your target\'s accuracy by {amt(p, 216)} and attack by {amt(p, 2)}, and drain {amt(p, 15)} mana every 6 seconds, for {dur(p)}.'},
        11: lambda: {p: f'Heals your group for {trickle(p)} hit points and wards whoever your target is fighting for {dur(p)}. Each new ward adds a stack, up to 3, and restarts the timer. If they fall below 35% health while it lasts, they are healed for {amt(a)} hit points per stack.',
             a: f'Heals you for {amt(a)} hit points.'},
        12: lambda: {p: f'Strikes your target for {amt(p)} damage and returns {amt(a, 15)} mana to you.',
             a: f'Restores {amt(a, 15)} mana.'},
        13: lambda: {p: f'Wards your group for {dur(p)}: each time a member is struck, a chance to heal them for {amt(a)} hit points.',
             a: f'Heals you for {amt(a)} hit points.'},
        14: lambda: {p: f'Cracks your target\'s armor, lowering its AC by {amt(p, 1)} for {dur(p)}. While it is cracked, a detrimental spell landing on it sets off a void burst for {amt(a)} damage, at most once every 3 seconds.',
             a: f'Void energy bursts from the cracked armor for {amt(a)} damage.'},
        15: lambda: {p: f'Drains {amt(p)} hit points from your target to heal you, and heals your pet for {amt(a)} hit points.',
             a: f'Heals your pet for {amt(a)} hit points.'},
        16: lambda: {p: f'The Void pulls inward: deals {amt(p)} damage, stuns your target for {secs(fx(p, 21)[0] / 1000)}, and pulls nearby enemies already in the fight toward it.'},
        17: lambda: {p: f'Deals {amt(p)} damage and mesmerizes up to two other enemies near your target that are already in the fight. Your target itself is never mesmerized.',
             a: f'Mesmerizes the target for up to {dur(a)}. Works on targets up to level {fx(a, 31)[2]}.'},
        18: lambda: {p: f'Deals {amt(p)} damage and phases you half out of the world for {dur(a)}: each time you are struck, a chance to strike the attacker back for {amt(b)} damage.',
             a: f'Each time you are struck, a chance to strike the attacker back for {amt(b)} damage. Lasts {dur(a)}.',
             b: f'Strikes your attacker for {amt(b)} damage.'},
        19: lambda: {p: f'Opens a void well under your target that deals {amt(p)} damage every 6 seconds to every enemy near it for {dur(p)}.'},
        20: lambda: {p: f'Your group gains {amt(p, 294)}% spell critical chance and {amt(p, 15)} mana every 6 seconds for {dur(p)}.'},
        21: lambda: {p: f'Strikes your target for {amt(p)} damage and gives you {amt(a, 279)}% flurry chance and {amt(a, 177)}% double attack chance for {dur(a)}.',
             a: f'Increases your flurry chance by {amt(a, 279)}% and double attack chance by {amt(a, 177)}% for {dur(a)}.'},
        22: lambda: {p: f'A nightmare deals {amt(p)} damage every 6 seconds and lowers your target\'s attack by {amt(p, 2)} for {dur(p)}. If the target dies, the nightmare jumps to the nearest enemy.'},
        23: lambda: {p: f'The arrow tears a rift through your target and every enemy in a line behind it for {amt(p)} damage.'},
        24: lambda: {p: f'Strikes your target for {amt(p)} damage, interrupts its spell and silences it for {dur(p)}.'},
        25: lambda: {p: f'When you cast a damage spell, a chance to weave a void thread on your target that deals {amt(a)} damage every 6 seconds for {dur(a)}.',
             a: f'Deals {amt(a)} damage every 6 seconds for {dur(a)}.'},
        26: lambda: {p: f'When you cast a damage spell, a chance to release a pulse of void energy that hits every enemy near your target for {amt(a)} damage.',
             a: f'Void energy hits every enemy near the target for {amt(a)} damage.'},
        27: lambda: {p: f'When you cast a damage spell, a chance to strike your target for {amt(a)} more damage and return {amt(b, 15)} mana to you.',
             a: f'Strikes your target for {amt(a)} damage and returns {amt(b, 15)} mana to you.',
             b: f'Restores {amt(b, 15)} mana.'},
        28: lambda: {p: f'When you cast a damage spell, a chance to strike your target with void frost for {amt(a)} damage and slow its movement by {amt(a, 3)}% for {dur(a)}.',
             a: f'Deals {amt(a)} cold damage and slows movement by {amt(a, 3)}% for {dur(a)}.'},
        29: lambda: {p: f'When you cast a healing spell, a chance that whoever you healed is healed again for {amt(b)} hit points 6 seconds later.',
             a: f'In 6 seconds this promise heals for {amt(b)} hit points.',
             b: f'Heals you for {amt(b)} hit points.'},
        30: lambda: {p: f'When you cast a damage or healing spell, a chance to gain a rune that absorbs {amt(a, 55)} damage for {dur(a)}. When it breaks it pulses {amt(b)} damage and {amt(b, 92)} hate at enemies within 30 feet.',
             a: f'Absorbs {amt(a, 55)} damage for {dur(a)}. When the rune breaks it pulses {amt(b)} damage and {amt(b, 92)} hate at enemies within 30 feet.',
             b: f'Pulses {amt(b)} damage and {amt(b, 92)} hate at enemies within 30 feet.'},
        31: lambda: {p: f'When you cast a healing spell, a small chance to shelter your group for {dur(a)}: a member who would die is healed instead.',
             a: f'If you would die while this lasts ({dur(a)}), you are healed instead.'},
        32: lambda: {p: f'When you cast a damage spell, a chance to gain crystal embers for {dur(a)}: each time you are struck, a chance to throw crystal shards at the attacker for {amt(b)} damage.',
             a: f'Each time you are struck, a chance to throw crystal shards at the attacker for {amt(b)} damage. Lasts {dur(a)}.',
             b: f'Crystal shards strike your attacker for {amt(b)} damage.'},
    }[n]()


desc = {}
for n in range(1, 33):
    for tier in range(5):
        p = 44100 + (n - 1) * 15 + tier
        if p in spells:
            desc.update(weapon(n, p, p + 5, p + 10))


# Raid augment effects with no stock text: the stock spell, then raid tiers 1-4 at 44600 + (rt - 1) * 20 + offset
def raid(dom, lance, strike, ichrono, chrono, irune, rune):
    decay = fx(lance, 340, 1)[1]
    return {
        dom: f'Each detrimental spell you cast unleashes a Prismatic Lance on your target: Prismatic Decay ({amt(decay)} damage every 6 seconds for {dur(decay)}), Prismatic Strike ({amt(strike)} damage) or Prismatic Entropy (lowers all resists).',
        lance: f'Strikes with one of Prismatic Decay ({amt(decay)} damage every 6 seconds for {dur(decay)}), Prismatic Strike ({amt(strike)} damage) or Prismatic Entropy (lowers all resists).',
        strike: f'Strikes your target for {amt(strike)} damage.',
        ichrono: f'When you cast a detrimental spell, a {fx(ichrono, 339)[0]}% chance to call a Chronostorm that deals {amt(chrono)} damage and drains {amt(chrono, 15)} mana from enemies near your target.',
        chrono: f'Deals {amt(chrono)} damage and drains {amt(chrono, 15)} mana from enemies near the target.',
        irune: f'When you cast a beneficial spell, a {fx(irune, 339)[0]}% chance to cover your target in a Rune of Time that absorbs {rune_amount(rune)} damage.',
        rune: f'A shimmer of runes absorbs {rune_amount(rune)} damage.',
    }


def rune_amount(sid):
    base, _, cap = fx(sid, 55)
    return f'up to {cap:,}' if cap else f'{base:,}'


desc.update(raid(36863, 36870, 36865, 36875, 36872, 36877, 36876))
for rt in range(4):
    o = 44600 + rt * 20
    if o + 9 in spells:
        desc.update(raid(o + 9, o + 10, o + 12, o + 13, o + 14, o + 15, o + 16))
# Raid augment proc ranks (user 2026-11-23: tier copies keep the Legendary's proc, scaled): 44761 + family * 4 + (rt - 1)
for rt in range(4):
    h, g, r, b, u, s = (44761 + f * 4 + rt for f in range(6))
    if h in spells:
        desc.update({
            h: f'Each strike has a chance to heal you for {amt(h)} hit points.',
            g: f'Each strike has a chance to blast your target with frost for {amt(g)} damage.',
            r: f'Each strike has a chance to restore {amt(r, 15)} mana and {amt(r, 189)} endurance to you.',
            b: f'Each strike has a chance to give you {fx(b, 119)[0] - 100}% overhaste for {dur(b)}.',
            u: f'Each strike has a chance to cover you in a rune that absorbs {rune_amount(u)} damage for {dur(u)}.',
            s: f'Each strike has a chance to drain {amt(s)} hit points from your target and heal you for the same.',
        })
desc[3297] = 'Cures your group of up to 9 counters each of poison, disease and curse, and may remove a detrimental effect.'
# Vault Resonance (user 2026-11-24): its effects are blank, so the client said "mana regen by zero"
if 44690 in spells:
    desc[44690] = ('Carries the stats of the stat-only clickies in your vault (slots 61-80) in this one buff. '
                   'Your stats window cannot show them: type #vaultres to see what it carries and #mystats for '
                   'your real totals.')

missing = sorted(set(desc) - set(spells))
if missing:
    sys.exit(f'no spell data for {missing}')
descnum = {sid: DESC_BASE + sid % 100000 for sid in desc}
for sid, text in desc.items():
    assert '^' not in text and '\n' not in text, sid

# SQL
sql = ['-- Spell descriptions for rift item effects (user 2026-11-21). Generated by dynamic_items/gen_spell_descriptions.py.',
       '-- Run AFTER 2026_11_15_01_raid_aug_effects.sql (the 44600-44679 raid tier spells come from it).',
       'START TRANSACTION;',
       f"DELETE FROM db_str WHERE type = 6 AND id IN ({', '.join(str(d) for d in sorted(descnum.values()))});",
       'INSERT INTO db_str (id, type, value) VALUES']
sql.append(',\n'.join(f"({descnum[s]}, 6, '{desc[s].replace(chr(39), chr(39) * 2)}')" for s in sorted(desc)) + ';')
for s in sorted(desc):
    sql.append(f'UPDATE spells_new SET descnum = {descnum[s]} WHERE id = {s};')
sql += [f"SELECT COUNT(*) AS described FROM spells_new WHERE id IN ({', '.join(str(s) for s in sorted(desc))}) "
        f"AND descnum >= {DESC_BASE};", 'COMMIT;']
out = os.path.join(HERE, '..', 'rift', 'sql', '2026_11_21_04_spell_descriptions.sql')
open(out, 'w', newline='\n', encoding='utf-8').write('\n'.join(sql) + '\n')


# Client files: keep each file's own line endings
def rewrite(path, fn):
    raw = open(path, 'rb').read()
    nl = b'\r\n' if b'\r\n' in raw[:100000] else b'\n'
    lines = raw.split(nl)
    new = fn(lines)
    open(path, 'wb').write(nl.join(new))
    return len(new) - len(lines)


def dbstr(lines):
    want = {f'{descnum[s]}^6^'.encode(): f'{descnum[s]}^6^{desc[s]}^0'.encode() for s in desc}
    kept = [l for l in lines if b'^'.join(l.split(b'^')[:2]) + b'^' not in want]
    tail = []
    while kept and kept[-1] == b'':
        tail.append(kept.pop())
    return kept + [want[k] for k in sorted(want)] + tail


for rel in ('dbstr_us.txt', os.path.join('Resources', 'dbstr_us.txt')):
    path = os.path.join(client, rel)
    if os.path.exists(path):
        print(rel, 'lines', f'{rewrite(path, dbstr):+d}')

seen = set()


def spells_us(lines):
    out = []
    for l in lines:
        f = l.split(b'^')
        if f and f[0].isdigit() and int(f[0]) in descnum:
            f[DESCNUM_FIELD] = str(descnum[int(f[0])]).encode()
            seen.add(int(f[0]))
            l = b'^'.join(f)
        out.append(l)
    return out


rewrite(os.path.join(client, 'spells_us.txt'), spells_us)
not_in_client = sorted(set(desc) - seen)
print(out)
print(len(desc), 'descriptions;', len(seen), 'spells_us.txt lines updated;', 'not in spells_us.txt:', not_in_client or 'none')
