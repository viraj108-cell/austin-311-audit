// Spatial join of missed-garbage 311 requests (2023-2025) to ARR garbage collection routes.
// Run in a browser console on https://data.austintexas.gov (same-origin Socrata API).
// Routes: BOUNDARIES_garbage_collection_routes (brxe-dmqm), field service_day.
// 311:    Austin 311 Public Data (xwdj-i9he), sr_type_desc = 'ARR - Garbage'.
// Point-in-polygon is a plain ray-casting test with bounding-box prefilter.
(async () => {
  const routes = await fetch('/resource/brxe-dmqm.json?$limit=1000').then(r => r.json());
  const polys = routes.map(r => {
    const g = r.the_geom, rings = [];
    (g.type === 'MultiPolygon' ? g.coordinates : [g.coordinates]).forEach(p => p.forEach(ring => rings.push(ring)));
    let bb = [1e9, 1e9, -1e9, -1e9];
    rings.forEach(ring => ring.forEach(([x, y]) => { bb = [Math.min(bb[0], x), Math.min(bb[1], y), Math.max(bb[2], x), Math.max(bb[3], y)]; }));
    return { day: (r.service_day || '').trim(), rings, bb };
  });
  const inRing = (x, y, ring) => { let c = false; for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) { const [xi, yi] = ring[i], [xj, yj] = ring[j]; if (((yi > y) !== (yj > y)) && (x < (xj - xi) * (y - yi) / (yj - yi) + xi)) c = !c; } return c; };
  const lookup = (x, y) => { for (const p of polys) { if (x < p.bb[0] || x > p.bb[2] || y < p.bb[1] || y > p.bb[3]) continue; let inside = false; for (const ring of p.rings) if (inRing(x, y, ring)) inside = !inside; if (inside) return p.day; } return null; };
  let rows = [], off = 0;
  while (true) {
    const q = "/resource/xwdj-i9he.json?$select=sr_number,sr_status_desc,sr_created_date,sr_closed_date,sr_location_council_district,sr_location_lat,sr_location_long&$where=sr_type_desc='ARR - Garbage' AND sr_created_date>='2023-01-01' AND sr_created_date<'2026-01-01'&$order=:id&$limit=50000&$offset=" + off;
    const b = await fetch(encodeURI(q)).then(r => r.json()); rows = rows.concat(b);
    if (b.length < 50000) break; off += 50000;
  }
  const out = [];
  for (const r of rows) {
    if (!r.sr_location_lat || !r.sr_location_long || /^Duplicate/.test(r.sr_status_desc || '') || !r.sr_closed_date) continue;
    const c = new Date(r.sr_created_date), h = (new Date(r.sr_closed_date) - c) / 3.6e6, d = +r.sr_location_council_district;
    if (h < 0 || !(d >= 1 && d <= 10)) continue;
    out.push({ sr: r.sr_number, district: d, service_day: lookup(+r.sr_location_long, +r.sr_location_lat), filed_dow: c.getDay(), hours: h });
  }
  console.log(`matched ${out.filter(r => r.service_day).length} of ${out.length}`);
  window.routeJoin = out; // aggregate as in analysis/route_join_results.json
})();
