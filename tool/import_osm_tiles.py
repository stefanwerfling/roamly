#!/usr/bin/env python3
"""Builds the detail tiles (paths, tracks, small roads, forest, water, settlements) and village names of a region from
an OpenStreetMap extract.

    python3 tool/import_osm_tiles.py ~/.cache/roamly-osm/thueringen-latest.osm.pbf [--region de-th]
    python3 tool/import_osm_tiles.py --selftest

Needs pyosmium (`pip install --user osmium`). Writes assets/regions/<region>/tiles/<x>_<y>.json (same format as a town
plan: layers of polyline strings, lon before lat, 1e-5°), tiles/index.json and villages.json.

Data © OpenStreetMap contributors, ODbL.
"""

import json
import math
import os
import sys
from collections import defaultdict

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
UNIT = 100000  # 1e-5°
TILE = 0.1  # tile size in degrees
ATTRIBUTION = '© OpenStreetMap-Mitwirkende, ODbL'

# layer -> simplification tolerance (m)
LINE_LAYERS = {'minor': 2.0, 'track': 3.0, 'path': 2.0, 'stream': 3.0}
# layer -> (tolerance m, minimum area m²)
AREA_LAYERS = {'forest': (6.0, 2000), 'green': (6.0, 2000), 'settlement': (5.0, 0), 'water': (4.0, 500)}

MINOR = {'tertiary', 'tertiary_link', 'unclassified', 'residential', 'living_street', 'service', 'pedestrian'}
PATHS = {'path', 'footway', 'bridleway', 'steps', 'cycleway'}
STREAMS = {'stream', 'ditch', 'canal', 'drain'}
GREEN = {'meadow', 'grass', 'orchard', 'vineyard', 'village_green', 'recreation_ground', 'allotments'}
SETTLEMENT = {'residential', 'retail', 'commercial', 'industrial', 'farmyard'}
PLACES = {'town', 'village', 'suburb', 'hamlet', 'isolated_dwelling'}


# ---- geometry -------------------------------------------------------------------------------------------------------

def simplify(pts, metres):
    """Douglas-Peucker on (lon, lat) points, tolerance in metres."""
    n = len(pts)
    if n < 3:
        return pts
    kx = math.cos(math.radians(pts[0][1])) * 111320
    ky = 110540
    xs = [p[0] * kx for p in pts]
    ys = [p[1] * ky for p in pts]
    eps2 = metres * metres
    keep = bytearray(n)
    keep[0] = keep[-1] = 1
    stack = [(0, n - 1)]
    while stack:
        a, b = stack.pop()
        ax, ay, dx, dy = xs[a], ys[a], xs[b] - xs[a], ys[b] - ys[a]
        l2 = dx * dx + dy * dy
        best, at = -1.0, -1
        for i in range(a + 1, b):
            px, py = xs[i] - ax, ys[i] - ay
            t = (px * dx + py * dy) / l2 if l2 > 0 else 0.0
            t = 0.0 if t < 0 else 1.0 if t > 1 else t
            ex, ey = px - t * dx, py - t * dy
            d = ex * ex + ey * ey
            if d > best:
                best, at = d, i
        if best > eps2:
            keep[at] = 1
            stack.append((a, at))
            stack.append((at, b))
    return [p for i, p in enumerate(pts) if keep[i]]


def ring_area_m2(ring):
    if len(ring) < 3:
        return 0.0
    kx = math.cos(math.radians(ring[0][1])) * 111320
    ky = 110540
    s = 0.0
    for i in range(len(ring)):
        x1, y1 = ring[i - 1]
        x2, y2 = ring[i]
        s += (x1 * kx) * (y2 * ky) - (x2 * kx) * (y1 * ky)
    return abs(s) / 2


def clip_line(pts, x0, y0, x1, y1):
    """Clips a polyline to a rectangle (Liang-Barsky per segment); returns the pieces inside."""
    out, cur = [], []
    for i in range(len(pts) - 1):
        (ax, ay), (bx, by) = pts[i], pts[i + 1]
        dx, dy = bx - ax, by - ay
        t0, t1 = 0.0, 1.0
        ok = True
        for p, q in ((-dx, ax - x0), (dx, x1 - ax), (-dy, ay - y0), (dy, y1 - ay)):
            if p == 0:
                if q < 0:
                    ok = False
                    break
            else:
                r = q / p
                if p < 0:
                    if r > t1:
                        ok = False
                        break
                    t0 = max(t0, r)
                else:
                    if r < t0:
                        ok = False
                        break
                    t1 = min(t1, r)
        if not ok:
            if len(cur) > 1:
                out.append(cur)
            cur = []
            continue
        s = (ax + t0 * dx, ay + t0 * dy)
        e = (ax + t1 * dx, ay + t1 * dy)
        if not cur or cur[-1] != s:
            if len(cur) > 1:
                out.append(cur)
            cur = [s]
        cur.append(e)
        if t1 < 1.0:
            out.append(cur)
            cur = []
    if len(cur) > 1:
        out.append(cur)
    return out


def clip_ring(ring, x0, y0, x1, y1):
    """Sutherland-Hodgman clip of one ring against a rectangle."""
    def clip(points, inside, cross):
        if not points:
            return points
        res = []
        prev = points[-1]
        for cur in points:
            if inside(cur):
                if not inside(prev):
                    res.append(cross(prev, cur))
                res.append(cur)
            elif inside(prev):
                res.append(cross(prev, cur))
            prev = cur
        return res

    def at_x(x):
        return lambda a, b: (x, a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0]))

    def at_y(y):
        return lambda a, b: (a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]), y)

    r = ring
    r = clip(r, lambda p: p[0] >= x0, at_x(x0))
    r = clip(r, lambda p: p[0] <= x1, at_x(x1))
    r = clip(r, lambda p: p[1] >= y0, at_y(y0))
    r = clip(r, lambda p: p[1] <= y1, at_y(y1))
    return r


def tile_of(lon, lat):
    return math.floor(lon / TILE + 1e-9), math.floor(lat / TILE + 1e-9)


def tile_rect(tx, ty):
    return tx * TILE, ty * TILE, (tx + 1) * TILE, (ty + 1) * TILE


def bbox(pts):
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    return min(xs), min(ys), max(xs), max(ys)


def encode(pts):
    """Polyline string of delta-encoded integers (lon, lat), 1e-5°. Consecutive duplicates are dropped."""
    out = []
    px = py = 0
    last = None
    for lon, lat in pts:
        x, y = round(lon * UNIT), round(lat * UNIT)
        if (x, y) == last:
            continue
        last = (x, y)
        for v in (x - px, y - py):
            v = ~(v << 1) if v < 0 else v << 1
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1f)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        px, py = x, y
    return ''.join(out), 0 if last is None else len(out)


def decode(s):
    pts, i, x, y = [], 0, 0, 0
    vals = []
    while i < len(s):
        shift = res = 0
        while True:
            b = ord(s[i]) - 63
            i += 1
            res |= (b & 0x1f) << shift
            shift += 5
            if b < 0x20:
                break
        vals.append(~(res >> 1) if res & 1 else res >> 1)
    for k in range(0, len(vals), 2):
        x += vals[k]
        y += vals[k + 1]
        pts.append((x / UNIT, y / UNIT))
    return pts


# ---- plan exclusion -------------------------------------------------------------------------------------------------

class Plans:
    """Town plan circles from base.json: inside them the town plan draws the details."""

    def __init__(self, plans):
        self.items = [(p['lon'], p['lat'], p['r'] * 0.95) for p in plans]

    def covers(self, lon, lat):
        for plon, plat, r in self.items:
            dx = (lon - plon) * math.cos(math.radians(plat)) * 111320
            dy = (lat - plat) * 110540
            if dx * dx + dy * dy < r * r:
                return True
        return False


# ---- build ----------------------------------------------------------------------------------------------------------

def line_layer(tags):
    h = tags.get('highway')
    if h:
        if h in MINOR:
            if h == 'service' and tags.get('service') in ('parking_aisle', 'driveway', 'drive-through'):
                return None
            if tags.get('area') == 'yes':
                return None
            return 'minor'
        if h == 'track':
            return 'track'
        if h in PATHS:
            return 'path'
        return None
    w = tags.get('waterway')
    if w in STREAMS and tags.get('tunnel') not in ('yes', 'culvert'):
        return 'stream'
    return None


def area_layer(tags):
    lu = tags.get('landuse')
    nat = tags.get('natural')
    if lu == 'forest' or nat == 'wood':
        return 'forest'
    if nat == 'water' or lu in ('reservoir', 'basin'):
        return 'water'
    if lu in SETTLEMENT:
        return 'settlement'
    if lu in GREEN or tags.get('leisure') in ('park', 'garden'):
        return 'green'
    return None


def build(pbf, region):
    import osmium

    out_dir = os.path.join(ROOT, 'assets', 'regions', region)
    base = json.load(open(os.path.join(out_dir, 'base.json'), encoding='utf-8'))
    plans = Plans(base['plans'])
    plan_names = {p['n'] for p in base['plans']}

    tiles = defaultdict(lambda: defaultdict(list))  # (tx, ty) -> layer -> [encoded]
    stats = defaultdict(lambda: [0, 0])  # layer -> [features, bytes]
    villages = []

    def add_line(layer, pts):
        pts = simplify(pts, LINE_LAYERS[layer])
        x0, y0, x1, y1 = bbox(pts)
        ta, tb = tile_of(x0, y0), tile_of(x1, y1)
        for tx in range(ta[0], tb[0] + 1):
            for ty in range(ta[1], tb[1] + 1):
                if ta == tb:
                    pieces = [pts]
                else:
                    pieces = clip_line(pts, *tile_rect(tx, ty))
                for piece in pieces:
                    mid = piece[len(piece) // 2]
                    if plans.covers(mid[0], mid[1]):
                        continue
                    enc, n = encode(piece)
                    if len(enc) < 4:
                        continue
                    tiles[(tx, ty)][layer].append(enc)
                    stats[layer][0] += 1
                    stats[layer][1] += len(enc) + 3

    def add_ring(layer, ring, min_area):
        tol, _ = AREA_LAYERS[layer]
        if min_area and ring_area_m2(ring) < min_area:
            return
        ring = simplify(ring, tol)
        if len(ring) < 4:
            return
        x0, y0, x1, y1 = bbox(ring)
        ta, tb = tile_of(x0, y0), tile_of(x1, y1)
        for tx in range(ta[0], tb[0] + 1):
            for ty in range(ta[1], tb[1] + 1):
                part = ring if ta == tb else clip_ring(ring, *tile_rect(tx, ty))
                if len(part) < 3:
                    continue
                cx = sum(p[0] for p in part) / len(part)
                cy = sum(p[1] for p in part) / len(part)
                if plans.covers(cx, cy):
                    continue
                enc, n = encode(part)
                if len(enc) < 6:
                    continue
                tiles[(tx, ty)][layer].append(enc)
                stats[layer][0] += 1
                stats[layer][1] += len(enc) + 3

    keys = ('highway', 'waterway', 'landuse', 'natural', 'leisure', 'place')
    fp = osmium.FileProcessor(pbf).with_locations().with_areas().with_filter(osmium.filter.KeyFilter(*keys))
    count = 0
    for o in fp:
        count += 1
        if count % 500000 == 0:
            print(f'  {count:,} objects …', file=sys.stderr)
        tags = o.tags
        if o.is_node():
            place = tags.get('place')
            name = tags.get('name')
            if place in PLACES and name and not (place == 'town' and name in plan_names):
                v = {'n': name, 'k': place, 'lat': round(o.location.lat, 5), 'lon': round(o.location.lon, 5)}
                pop = tags.get('population')
                if pop and pop.isdigit():
                    v['pop'] = int(pop)
                villages.append(v)
        elif o.is_way():
            layer = line_layer(tags)
            if layer is None:
                continue
            try:
                pts = [(n.lon, n.lat) for n in o.nodes]
            except osmium.InvalidLocationError:
                continue
            if len(pts) >= 2:
                add_line(layer, pts)
        elif o.is_area():
            layer = area_layer(tags)
            if layer is None:
                continue
            _, min_area = AREA_LAYERS[layer]
            try:
                for outer in o.outer_rings():
                    ring = [(n.lon, n.lat) for n in outer]
                    if min_area and ring_area_m2(ring) < min_area:
                        continue
                    add_ring(layer, ring, 0)
                    for inner in o.inner_rings(outer):
                        add_ring(layer, [(n.lon, n.lat) for n in inner], min_area)
            except osmium.InvalidLocationError:
                continue

    # ---- write ----
    tiles_dir = os.path.join(out_dir, 'tiles')
    os.makedirs(tiles_dir, exist_ok=True)
    for f in os.listdir(tiles_dir):
        if f.endswith('.json'):
            os.remove(os.path.join(tiles_dir, f))
    s, w, n, e = 50.19, 9.86, 51.66, 12.67
    index = []
    total = 0
    order = ['settlement', 'green', 'forest', 'water', 'stream', 'track', 'path', 'minor']
    for (tx, ty), layers in sorted(tiles.items()):
        x0, y0, x1, y1 = tile_rect(tx, ty)
        if x1 < w or x0 > e or y1 < s or y0 > n:
            continue
        key = f'{tx}_{ty}'
        doc = {'attribution': ATTRIBUTION, 'unit': UNIT, 'id': f't:{key}', 'n': '', 'x': tx, 'y': ty,
               'layers': {k: layers[k] for k in order if layers.get(k)}}
        txt = json.dumps(doc, ensure_ascii=False, separators=(',', ':'))
        with open(os.path.join(tiles_dir, key + '.json'), 'w', encoding='utf-8') as f:
            f.write(txt)
        index.append(key)
        total += len(txt.encode('utf-8'))
    with open(os.path.join(tiles_dir, 'index.json'), 'w', encoding='utf-8') as f:
        json.dump({'attribution': ATTRIBUTION, 'size': TILE, 'tiles': index}, f, separators=(',', ':'))

    villages.sort(key=lambda v: (PLACE_RANK[v['k']], -v.get('pop', 0), v['n']))
    with open(os.path.join(out_dir, 'villages.json'), 'w', encoding='utf-8') as f:
        json.dump({'attribution': ATTRIBUTION, 'villages': villages}, f, ensure_ascii=False, separators=(',', ':'))

    reg_path = os.path.join(ROOT, 'assets', 'regions', 'index.json')
    reg = json.load(open(reg_path, encoding='utf-8'))
    for r in reg['regions']:
        if r['id'] == region:
            r['tiles'] = f'assets/regions/{region}/tiles/'
            r['villages'] = f'assets/regions/{region}/villages.json'
    with open(reg_path, 'w', encoding='utf-8') as f:
        json.dump(reg, f, ensure_ascii=False, indent=1)
        f.write('\n')

    print(f'{count:,} OSM objects read')
    print(f'{len(index)} tiles, {total / 1e6:.1f} MB, {len(villages)} villages')
    for layer in order:
        c, b = stats[layer]
        print(f'  {layer:<11} {c:>8,} features  {b / 1e6:6.1f} MB')


PLACE_RANK = {'town': 0, 'village': 1, 'suburb': 2, 'hamlet': 3, 'isolated_dwelling': 4}


# ---- self test ------------------------------------------------------------------------------------------------------

def selftest():
    # line crossing a tile: enters at x=0, leaves at x=1
    pieces = clip_line([(-1, 0.5), (2, 0.5)], 0, 0, 1, 1)
    assert pieces == [[(0.0, 0.5), (1.0, 0.5)]], pieces
    # line leaving and re-entering gives two pieces
    pieces = clip_line([(0.5, 0.5), (1.5, 0.5), (1.5, 0.8), (0.5, 0.8)], 0, 0, 1, 1)
    assert len(pieces) == 2 and pieces[0][-1] == (1.0, 0.5) and pieces[1][0] == (1.0, 0.8), pieces
    # fully inside stays untouched
    assert clip_line([(0.2, 0.2), (0.4, 0.4)], 0, 0, 1, 1) == [[(0.2, 0.2), (0.4, 0.4)]]
    # outside gives nothing
    assert clip_line([(2, 2), (3, 3)], 0, 0, 1, 1) == []
    # square ring half outside is cut at x=1
    r = clip_ring([(0.5, 0.2), (1.5, 0.2), (1.5, 0.8), (0.5, 0.8)], 0, 0, 1, 1)
    assert max(p[0] for p in r) == 1.0 and len(r) == 4, r
    # hole fully inside survives unchanged
    hole = [(0.4, 0.4), (0.6, 0.4), (0.6, 0.6), (0.4, 0.6)]
    assert clip_ring(hole, 0, 0, 1, 1) == hole
    # encode/decode round trip
    pts = [(11.12345, 50.98765), (11.12355, 50.98760), (11.2, 50.9)]
    enc, _ = encode(pts)
    assert decode(enc) == pts, decode(enc)
    # simplify keeps endpoints and drops a collinear point
    assert simplify([(11.0, 50.0), (11.0005, 50.0), (11.001, 50.0)], 1) == [(11.0, 50.0), (11.001, 50.0)]
    # area of ~100 m x 100 m
    a = ring_area_m2([(11.0, 50.0), (11.0014, 50.0), (11.0014, 50.0009), (11.0, 50.0009)])
    assert 9000 < a < 11000, a
    assert tile_of(11.27, 50.93) == (112, 509), tile_of(11.27, 50.93)
    print('selftest ok')


if __name__ == '__main__':
    args = sys.argv[1:]
    if not args or args[0] in ('-h', '--help'):
        print(__doc__)
        sys.exit(0)
    if args[0] == '--selftest':
        selftest()
        sys.exit(0)
    region = 'de-th'
    if '--region' in args:
        region = args[args.index('--region') + 1]
    build(os.path.expanduser(args[0]), region)
