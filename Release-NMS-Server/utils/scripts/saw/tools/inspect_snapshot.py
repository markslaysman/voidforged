"""Read only: report schema and zone names from the bundled SQL archive."""
import re
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[3]
with zipfile.ZipFile(root / 'Release-NMS-Server/database/release-peq.zip') as z:
    with z.open('release-peq.sql') as src:
        capture = False
        zones = False
        for raw in src:
            line = raw.decode('utf-8', errors='replace')
            if line.startswith('INSERT INTO '):
                zones = line.startswith('INSERT INTO ' + chr(96) + 'zone' + chr(96))
            if zones and any("'" + name + "'" in line for name in ['freportw', 'ecommons', 'commons', 'nektulos', 'nro']):
                print('ZONE:', line[:1000].rstrip())
            if line.startswith('CREATE TABLE'):
                capture = any('`' + t + '`' in line for t in ['titles', 'npc_types', 'spawn2', 'spawnentry', 'spawngroup', 'zone'])
            if capture:
                print(line.rstrip())
                if line.startswith(')'):
                    capture = False
            if line.startswith('INSERT INTO `zone`'):
                for name in ['freportw', 'ecommons', 'commons', 'nektulos', 'nro']:
                    hit = re.search(r'\([^()]*\x27' + name + r'\x27[^()]*\)', line)
                    if hit:
                        print('ZONE:', hit.group(0)[:1200])
