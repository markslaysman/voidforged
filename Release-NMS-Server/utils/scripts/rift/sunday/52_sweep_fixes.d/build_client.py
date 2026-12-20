# Client side of the 12-17 bug sweep: copies the live DB's cast/fade messages and effect base values into
# spells_us.txt for the given spell ids, and the live db_str text into both dbstr_us.txt files.
#   python3 build_client.py <spells.tsv> <dbstr.tsv> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>
# spells.tsv: id, cast_on_you, cast_on_other, spell_fades, effect_base_value1..12 (spells_us fields 6-8 and 20-31).
# dbstr.tsv: id, type, value.
import os, sys

spells_tsv, dbstr_tsv, spells_us, dbstr_a, dbstr_b, out = sys.argv[1:7]

rows = {}
for line in open(spells_tsv, encoding='latin-1'):
    f = line.rstrip('\n').split('\t')
    if len(f) == 16:
        rows[f[0]] = f
strs = {}
for line in open(dbstr_tsv, encoding='latin-1'):
    f = line.rstrip('\n').split('\t')
    if len(f) == 3:
        strs[(f[0], f[1])] = f[2]

def write(path, lines):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='latin-1', newline='') as fh:
        fh.writelines(lines)

done = set()
lines = []
for line in open(spells_us, encoding='latin-1', newline=''):
    end = '\r\n' if line.endswith('\r\n') else '\n'
    f = line.rstrip('\r\n').split('^')
    r = rows.get(f[0])
    if r and len(f) > 31:
        f[6], f[7], f[8] = r[1], r[2], r[3]
        f[20:32] = r[4:16]
        done.add(f[0])
        line = '^'.join(f) + end
    lines.append(line)
missing = set(rows) - done
if missing:
    sys.exit('spells missing from client file: ' + ' '.join(sorted(missing)))
write(os.path.join(out, 'spells_us.txt'), lines)

for src, rel in ((dbstr_a, 'dbstr_us.txt'), (dbstr_b, 'Resources/dbstr_us.txt')):
    seen, lines = set(), []
    for line in open(src, encoding='latin-1', newline=''):
        end = '\r\n' if line.endswith('\r\n') else '\n'
        f = line.rstrip('\r\n').split('^')
        if len(f) >= 3 and (f[0], f[1]) in strs:
            f[2] = strs[(f[0], f[1])]
            seen.add((f[0], f[1]))
            line = '^'.join(f) + end
        lines.append(line)
    if set(strs) - seen:
        sys.exit(rel + ' missing ' + str(sorted(set(strs) - seen)))
    write(os.path.join(out, rel), lines)
print('spells', len(done), 'strings', len(strs))
