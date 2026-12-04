"""Collect every converted Ryzom model out of the finished zone .eqg files into one library.

    python build_library.py

Writes C:\\NMS\\riftzones\\library\\ryzom\\
    models\\<name>.mod + the .dds textures each one uses
    previews\\<name>.png       (side view, flat shaded)
    catalog.json               (name, zones it came from, triangles, size, textures, source shape)
    index.html                 (browsable catalogue)
    CREDITS.txt                (Ryzom Core, CC-BY-SA 3.0 / FAL 1.3)
"""
import glob
import html
import json
import os
import re
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, r'C:\NMS\lego\lib')
import pfs  # noqa: E402
import ryzom_world as rw  # noqa: E402
import ryzom_zone as rz  # noqa: E402
import ryzom_shape as rs  # noqa: E402

ZONES = ['rzsilan', 'rzdesert', 'rzverdant', 'rzwither', 'rzabyss']
OUT = r'C:\NMS\riftzones\library\ryzom'


def preview(shp, path, S=240):
    """Side view, flat shaded, painter's order (PIL only)."""
    from PIL import Image, ImageDraw
    lod = shp['lods'][0]
    P = lod['P'].astype(float)
    T = np.concatenate([t for _, t in lod['passes']]) if lod['passes'] else np.zeros((0, 3), int)
    ang = np.radians(-35)
    R = np.array([[np.cos(ang), -np.sin(ang), 0], [np.sin(ang), np.cos(ang), 0], [0, 0, 1]])
    Q = P @ R.T
    tri = Q[T]
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
    L = np.array([0.4, -0.7, 0.6]); L /= np.linalg.norm(L)
    shade = 0.3 + 0.7 * np.abs(n @ L)
    u, v = Q[:, 0], Q[:, 2] - 0.25 * Q[:, 1]
    lo, hi = np.array([u.min(), v.min()]), np.array([u.max(), v.max()])
    k = (S - 16) / max((hi - lo).max(), 1e-6)
    X = 8 + (u - lo[0]) * k + (S - 16 - (hi[0] - lo[0]) * k) / 2
    Y = S - 8 - (v - lo[1]) * k
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0)); d = ImageDraw.Draw(img)
    for i in np.argsort(-tri[:, :, 1].mean(1)):
        a_, b_, c_ = T[i]; g = shade[i]
        d.polygon([(X[a_], Y[a_]), (X[b_], Y[b_]), (X[c_], Y[c_])], fill=(int(110 * g), int(150 * g), int(95 * g), 255))
    img.save(path)


def main():
    os.makedirs(os.path.join(OUT, 'models'), exist_ok=True)
    os.makedirs(os.path.join(OUT, 'previews'), exist_ok=True)
    shapes = {}
    for f in glob.glob(os.path.join(rw.MAIN, '*_shapes.bnp')):
        idx = rz.bnp_index(f)
        for k in idx:
            shapes.setdefault(k.lower(), (f, idx))
    cat = {}
    for z in ZONES:
        eqg = os.path.join(HERE, 'imports', z, f'{z}.eqg')
        if not os.path.exists(eqg):
            continue
        files = dict(pfs.read(eqg))
        low = {k.lower(): k for k in files}
        for name, data in files.items():
            if not name.lower().endswith('.mod') or name.lower().startswith('water_'):
                continue
            key = name[:-4].lower()
            e = cat.setdefault(key, {'name': key, 'zones': [], 'textures': []})
            if z not in e['zones']:
                e['zones'].append(z)
            if 'triangles' in e:
                continue
            open(os.path.join(OUT, 'models', name.lower()), 'wb').write(data)
            tex = sorted({t.lower() for t in re.findall(rb'[\w\-]+\.dds', data, re.I) for t in [t.decode()]})
            for t in tex:
                if t in low:
                    open(os.path.join(OUT, 'models', t), 'wb').write(files[low[t]])
            e['textures'] = tex
            src = key + '.shape'
            e['source'] = src
            if src in shapes:
                f, idx = shapes[src]
                shp = rs.parse_shape(rz.bnp_read(f, src, idx))
                if shp and shp['lods']:
                    lod = shp['lods'][0]
                    e['triangles'] = int(sum(len(t) for _, t in lod['passes']))
                    ext = lod['P'].max(0) - lod['P'].min(0)
                    e['size_m'] = [round(float(v), 1) for v in ext]
                    try:
                        preview(shp, os.path.join(OUT, 'previews', key + '.png'))
                        e['preview'] = f'previews/{key}.png'
                    except Exception as ex:  # noqa: BLE001
                        print('  no preview for', key, ex)
            e.setdefault('triangles', 0)
            print(f'  {key}: {e["triangles"]} tris from {z}')
    items = sorted(cat.values(), key=lambda e: e['name'])
    json.dump(items, open(os.path.join(OUT, 'catalog.json'), 'w'), indent=1)
    open(os.path.join(OUT, 'CREDITS.txt'), 'w').write(
        'Models and textures from Ryzom Core (https://github.com/ryzom/ryzomcore_graphics),\n'
        'licensed CC-BY-SA 3.0 and Free Art License 1.3. Converted files are under the same licence.\n'
        'Any zone using them must ship this credit.\n')
    cards = ''.join(
        f'<figure><img src="{e.get("preview", "")}" alt=""><figcaption><b>{html.escape(e["name"])}</b><br>'
        f'{e["triangles"]} tris'
        + (f' &middot; {e["size_m"][0]}x{e["size_m"][1]}x{e["size_m"][2]} m' if 'size_m' in e else '')
        + f'<br><small>{", ".join(e["zones"])}</small></figcaption></figure>' for e in items)
    open(os.path.join(OUT, 'index.html'), 'w').write(
        '<!doctype html><meta charset="utf-8"><title>Ryzom Model Library</title><style>'
        'body{font:14px system-ui;background:#1b1d22;color:#ddd;margin:16px}'
        'div{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:12px}'
        'figure{margin:0;background:#262931;border-radius:8px;padding:8px;text-align:center}'
        'img{width:100%;aspect-ratio:1;object-fit:contain}small{color:#999}</style>'
        f'<h1>Ryzom Model Library ({len(items)} models)</h1><p>Ryzom Core, CC-BY-SA 3.0 / FAL 1.3</p>'
        f'<div>{cards}</div>')
    print(f'{len(items)} models -> {OUT}')


if __name__ == '__main__':
    main()
