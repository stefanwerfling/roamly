// Imports the Thuringia data of jsNGraph (examples/thueringen*.{html,js}) into Roamly's region assets.
//
//   node tool/import_jsngraph.mjs [path/to/jsNGraph]      (default: ../jsNGraph next to this repo)
//
// Writes assets/regions/index.json and assets/regions/de-th/{base,places,categories}.json + plans/<slug>.json.
// Geometry stays in the polyline encoding of jsNGraph's scripts/thueringen.mjs (zig-zag deltas in 5-bit chunks + 63,
// lon before lat): 1e-4° for the state map, 1e-5° for the town plans.
// Data © OpenStreetMap contributors, ODbL.

import {readFileSync, writeFileSync, mkdirSync, readdirSync, rmSync} from 'node:fs';
import {join, dirname, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const SRC = resolve(process.argv[2] ?? join(ROOT, '..', 'jsNGraph'), 'examples');
const OUT = join(ROOT, 'assets', 'regions');
const REGION = 'de-th';
const ATTRIBUTION = '© OpenStreetMap-Mitwirkende, ODbL';

// ---- load sources --------------------------------------------------------------------------------------------------
const runScript = (file, ctx) => vm.runInNewContext(readFileSync(file, 'utf8'), ctx, {filename: file});

const dataCtx = {window: {}};
runScript(join(SRC, 'thueringen-data.js'), dataCtx);
const D = dataCtx.window.THUERINGEN_DATA;

const html = readFileSync(join(SRC, 'thueringen.html'), 'utf8');
/** Cuts `const NAME = <literal>;` out of the page script and evaluates the literal. */
function literal(name) {
    const start = html.indexOf(`const ${name} = `);
    if (start < 0) throw new Error(`${name} not found in thueringen.html`);
    let i = html.indexOf('=', start) + 1, depth = 0, quote = null;
    const from = i;
    for (; i < html.length; i++) {
        const c = html[i];
        if (quote) {
            if (c === '\\') i++;
            else if (c === quote) quote = null;
            continue;
        }
        if (c === "'" || c === '"' || c === '`') quote = c;
        else if (c === '/' && html[i + 1] === '/') i = html.indexOf('\n', i);
        else if (c === '[' || c === '{' || c === '(') depth++;
        else if (c === ']' || c === '}' || c === ')') depth--;
        else if (c === ';' && depth === 0) break;
    }
    return vm.runInNewContext(`(${html.slice(from, i)})`);
}
const CATS = literal('CATS');
const PLACES = literal('PLACES');
const HAND_TRAILS = literal('HAND_TRAILS');
const TRAIL_NAMES = literal('TRAIL_NAMES');

// ---- helpers -------------------------------------------------------------------------------------------------------
const norm = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/ß/g, 'ss');
const km = (a, b) => {
    const R = 6371, r = Math.PI / 180;
    const dLat = (b.lat - a.lat) * r, dLon = (b.lon - a.lon) * r;
    const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * r) * Math.cos(b.lat * r) * Math.sin(dLon / 2) ** 2;
    return 2 * R * Math.asin(Math.sqrt(h));
};
const fmtKm = (v) => v < 10 ? v.toFixed(1).replace('.', ',') + ' km' : Math.round(v) + ' km';
function encode(points, unit) { // points: [[lat, lon], …]
    let out = '', px = 0, py = 0;
    const put = (v) => {
        v = v < 0 ? ~(v << 1) : v << 1;
        while (v >= 0x20) {
            out += String.fromCharCode((0x20 | (v & 0x1f)) + 63);
            v >>= 5;
        }
        out += String.fromCharCode(v + 63);
    };
    for (const [lat, lon] of points) {
        const x = Math.round(lon * unit), y = Math.round(lat * unit);
        put(x - px);
        put(y - py);
        px = x;
        py = y;
    }
    return out;
}
const clean = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined && v !== null && v !== '' &&
    !(Array.isArray(v) && v.length === 0)));
const round5 = (v) => Math.round(v * 1e5) / 1e5;

// ---- places: curated highlights + OSM (same merge as thueringen.html) ---------------------------------------------
const KIND = {altstadt: 'Altstadt', burg: 'Burg / Schloss', ruine: 'Ruine', kirche: 'Kirche', wandern: 'Wanderweg',
    wasser: 'Wasser & Höhle', natur: 'Natur', park: 'Park', museum: 'Museum', freizeit: 'Freizeit'};
const BY_ID = new Map();
for (const p of PLACES) {
    p.curated = true;
    p.kind = KIND[p.cat];
    BY_ID.set(p.id, p);
}
const STOP = new Set(['burg', 'burgruine', 'ruine', 'schloss', 'park', 'kloster', 'museum', 'der', 'die', 'das', 'und', 'von', 'zum', 'zur',
    'am', 'an', 'im', 'in', 'bad', 'grosser', 'kleiner', 'deutsches', 'garten', 'see', 'schlosspark', 'stadt', 'wasserfall', 'hoehle', 'hohle']);
const words = (s) => norm(s ?? '').replace(/[^a-z0-9]+/g, ' ').split(' ').filter((w) => w.length >= 4 && !STOP.has(w));
const curatedWords = PLACES.map((p) => ({p, w: new Set([...words(p.n), ...words(p.ort)])}));
const DEFAULT_H = {Großstadt: 4, Stadt: 2, Burg: 1.5, Schloss: 1.5, Festung: 1.5, Burgruine: 1, Ruine: 0.5, Kloster: 1, Kirche: 0.5, Dom: 1,
    Museum: 1.5, Galerie: 1, Gipfel: 1.5, Aussichtsturm: 1, Aussichtspunkt: 0.5, Höhle: 1, Wasserfall: 0.5, Quelle: 0.3, Park: 1, Garten: 1,
    'Zoo / Tierpark': 3, Wildpark: 2.5, Freizeitpark: 4, Freizeit: 2};
const towns = [];
const plans = new Set(D.plans);
for (const [id, n, cat, kind, lat, lon, star, extra] of D.places) {
    const p = {id, n, cat, kind, lat, lon, star, osm: extra, h: DEFAULT_H[kind] ?? 1, tier: star === 2 ? 2 : 3};
    if (cat === 'altstadt') {
        p.town = extra.town;
        p.tier = (extra.pop ?? 0) > 20000 ? 1 : 2;
        const base = (x) => norm(x.split(/[/(]/)[0].trim());
        const same = PLACES.find((c) => c.cat === 'altstadt' && base(c.n) === base(n));
        towns.push(same ?? p);
        if (same) {
            same.town = extra.town;
            same.osm = extra;
            continue;
        }
    } else {
        const w = words(n);
        const twin = curatedWords.find(({p: c}) => c.cat !== 'altstadt' && km(c, p) < 0.9) ?? null;
        if (twin && (w.some((x) => twin.w.has(x)) || km(twin.p, p) < 0.15)) {
            twin.p.osm = {...extra, ...(twin.p.osm ?? {})};
            continue;
        }
    }
    BY_ID.set(id, p);
}
for (const p of PLACES) if (p.cat === 'altstadt' && !p.town) towns.push(p);

// Trails: OSM hiking relations + hand-drawn ones.
const trails = [];
for (const t of D.trails) {
    trails.push(clean({id: t.id, n: t.n, net: t.net, km: t.km, sym: t.sym, lines: t.lines}));
    const curated = Object.entries(TRAIL_NAMES).find(([, name]) => name === t.n);
    if (curated) {
        BY_ID.get(curated[0]).trail = t.id;
        continue;
    }
    const net = t.net === 'nwn' || t.net === 'iwn' ? 'Fernwanderweg' : 'Regionaler Wanderweg';
    BY_ID.set(t.id, {id: t.id, n: t.n, cat: 'wandern', kind: net, lat: t.lat, lon: t.lon, star: t.net === 'rwn' ? 1 : 2,
        tier: t.net === 'rwn' ? 3 : 2, h: Math.min(8, Math.max(2, t.km / 4)), km: t.km, trail: t.id,
        osm: {web: t.web || undefined, wiki: t.wiki || undefined, from: t.from, to: t.to}});
}
for (const [id, pts] of Object.entries(HAND_TRAILS)) {
    trails.push({id, n: BY_ID.get(id).n, net: 'lwn', lines: [encode(pts, 1e4)]});
    BY_ID.get(id).trail = id;
}
for (const p of PLACES) p.tier = p.star === 3 ? 0 : 1;

const whereOf = (p) => {
    if (p.ort) return p.ort;
    if (p.cat === 'altstadt') return 'Stadt in Thüringen';
    let best = null, bd = Infinity;
    for (const t of towns) {
        const d = km(t, p);
        if (d < bd) { bd = d; best = t; }
    }
    return bd < 1.5 ? best.n : `bei ${best.n} (${fmtKm(bd)})`;
};
const tagsOf = (p) => {
    if (p.tags) return [...p.tags, ...(p.unesco && !p.tags.includes('Welterbe') ? ['Welterbe'] : [])];
    const out = [];
    if (p.cat === 'freizeit' || /Höhle|Wasserfall|Zoo|Wildpark/.test(p.kind)) out.push('Familie');
    if (p.cat === 'museum' || p.cat === 'kirche' || p.kind === 'Höhle' || p.kind === 'Schloss') out.push('Regentag');
    if (/Aussicht|Gipfel|Burg/.test(p.kind)) out.push('Aussicht');
    return out;
};

const places = [...BY_ID.values()].map((p) => clean({
    id: p.id, n: p.n, cat: p.cat, kind: p.kind, ort: whereOf(p), lat: round5(p.lat), lon: round5(p.lon), star: p.star, tier: p.tier,
    h: p.h, km: p.km, t: p.t, unesco: p.unesco || undefined, curated: p.curated || undefined, tags: tagsOf(p),
    trail: p.trail, town: p.town && plans.has(p.town) ? p.town : undefined,
    ele: p.osm?.ele, pop: p.osm?.pop, wiki: p.osm?.wiki, web: p.osm?.web, from: p.osm?.from, to: p.osm?.to
}));

// ---- town plans ----------------------------------------------------------------------------------------------------
rmSync(join(OUT, REGION, 'plans'), {recursive: true, force: true});
mkdirSync(join(OUT, REGION, 'plans'), {recursive: true});
const planIndex = [];
for (const file of readdirSync(join(SRC, 'thueringen')).filter((f) => f.endsWith('.js')).sort()) {
    let city = null;
    runScript(join(SRC, 'thueringen', file), {window: {THUERINGEN_CITY: (c) => { city = c; }}});
    if (!city) continue;
    planIndex.push({id: city.id, n: city.n, lat: city.lat, lon: city.lon, r: city.r});
    // Waterways come as {big, p}: split into river / stream so every layer is a plain list of polylines.
    const {waterway = [], ...layers} = city.layers;
    layers.river = waterway.filter((w) => w.big).map((w) => w.p);
    layers.stream = waterway.filter((w) => !w.big).map((w) => w.p);
    for (const [k, v] of Object.entries(layers)) {
        if (!v.every((s) => typeof s === 'string')) throw new Error(`${city.id}: layer ${k} is not a list of polylines`);
    }
    const streets = (city.streets ?? []).map(([n, major, line]) => [n, major ? 1 : 0, line]);
    writeFileSync(join(OUT, REGION, 'plans', `${city.id}.json`),
        JSON.stringify({attribution: ATTRIBUTION, unit: 1e5, id: city.id, n: city.n, lat: city.lat, lon: city.lon, r: city.r, layers, streets}));
}

// ---- write ---------------------------------------------------------------------------------------------------------
const center = {lat: 50.9, lon: 11.0};
const base = {
    attribution: ATTRIBUTION, id: REGION, unit: 1e4,
    outline: D.outline, states: D.states, kreise: D.kreise,
    lakes: D.lakes.map((l) => clean({n: l.n, a: l.a, rings: l.rings})),
    parks: D.parks.map((p) => clean({n: p.n, rings: p.rings})),
    rivers: Object.entries(D.rivers).map(([n, lines]) => ({n, lines})),
    roads: D.roads, rail: D.rail, trails, plans: planIndex
};
mkdirSync(join(OUT, REGION), {recursive: true});
writeFileSync(join(OUT, REGION, 'base.json'), JSON.stringify(base));
writeFileSync(join(OUT, REGION, 'places.json'), JSON.stringify({attribution: ATTRIBUTION, places}));
writeFileSync(join(OUT, REGION, 'categories.json'), JSON.stringify({categories: CATS}, null, 1));
writeFileSync(join(OUT, 'index.json'), JSON.stringify({
    regions: [{
        id: REGION, name: 'Thüringen', country: 'DE', center, bbox: [50.19, 9.86, 51.66, 12.67],
        base: `assets/regions/${REGION}/base.json`, places: `assets/regions/${REGION}/places.json`,
        categories: `assets/regions/${REGION}/categories.json`, plans: `assets/regions/${REGION}/plans/`
    }]
}, null, 1));

// Fixture for the Dart polyline decoder test: a few encoded lines with the coordinates jsNGraph decodes.
const decode = (str, unit) => {
    const out = [];
    let i = 0, x = 0, y = 0;
    const read = () => {
        let result = 0, shift = 0, b;
        do {
            b = str.charCodeAt(i++) - 63;
            result |= (b & 0x1f) << shift;
            shift += 5;
        } while (b >= 0x20);
        return (result & 1) ? ~(result >> 1) : (result >> 1);
    };
    while (i < str.length) {
        x += read();
        y += read();
        out.push([y / unit, x / unit]);
    }
    return out;
};
const samples = [D.outline[0], D.rail[0], D.kreise[10], trails[0].lines[0]].map((s) => ({s, unit: 1e4, latlon: decode(s, 1e4)}));
mkdirSync(join(ROOT, 'test', 'fixtures'), {recursive: true});
writeFileSync(join(ROOT, 'test', 'fixtures', 'polyline.json'), JSON.stringify(samples));

console.log(`${places.length} places (${PLACES.length} curated), ${trails.length} trails, ${planIndex.length} town plans → ${OUT}`);
