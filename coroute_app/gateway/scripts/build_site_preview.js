'use strict';
/**
 * v3.62 static preview of the public website, for review (an artifact or a local folder). Never deployed.
 *
 *   node scripts/build_site_preview.js [outDir]
 *
 * - Renders the pages through src/pages.js loadSite (the same partials, platform blocks and asset hashing as the
 *   server), fills the per-request placeholders with harmless values (__ORIGIN__ -> https://coroute.example);
 * - rewrites absolute /assets/, /fonts/ and page links to relative file paths ("/rewards" -> "rewards.html"); links to
 *   pages that are not in the preview point at https://coroute.example;
 * - copies only the assets and fonts the pages and their stylesheets reference;
 * - adds preview-stub.js to the PREVIEW COPY ONLY: a fetch stub that answers /api/... with sample data (made-up
 *   usernames, rounded numbers) so the pages show a filled state offline. The real files are never changed.
 * No secrets: SUPPORT_EMAIL / SECURITY_CONTACT are blanked before config loads, so no address reaches the output.
 */
process.env.NODE_ENV = 'test';
process.env.SUPPORT_EMAIL = '';
process.env.SECURITY_CONTACT = '';
process.env.PLAY_STORE_URL = '';
process.env.APP_STORE_URL = '';
process.env.IOS_TESTFLIGHT_URL = '';
process.env.IOS_IPA_URL = '';

const fs = require('fs');
const path = require('path');
const { loadSite } = require('../src/pages');

const PUB = path.join(__dirname, '..', 'public');
const OUT = path.resolve(process.argv[2] || path.join(__dirname, '..', '.site_preview'));
const ORIGIN = 'https://coroute.example';

/** Route -> preview file. */
const PAGES = {
  '/': ['index.html', 'home.html'], // home.html: the preview folder keeps its own hand-written index page
  '/features': ['features.html', 'features.html'],
  '/clubs': ['clubs.html', 'clubs.html'],
  '/leaderboard': ['leaderboard.html', 'leaderboard.html'],
  '/rewards': ['rewards.html', 'rewards.html'],
  '/how-it-works': ['how-it-works.html', 'how-it-works.html'],
  '/safety': ['safety.html', 'safety.html'],
  '/about': ['about.html', 'about.html'],
  '/get': ['get.html', 'get.html'],
  '/guide': ['guide.html', 'guide.html'],
};
const LOCAL = new Map(Object.entries(PAGES).map(([route, [, out]]) => [route, out]));

/** Rewrites one rendered page to relative links. */
function relink(html) {
  return html
    // Assets and fonts: drop the leading slash and the cache-busting query.
    .replace(/(^|[\s"'(,=])\/(assets|fonts)\/([A-Za-z0-9_\-./]+?)(\?v=[A-Za-z0-9_.]*)?(?=["'\s),#])/g, '$1$2/$3')
    // Root files (icons, manifest, og image).
    .replace(/(href|src|content)="\/((?:favicon|apple-touch-icon|og-image|icon-)[^"]*|site\.webmanifest)"/g, '$1="$2"')
    // Page links: local pages become files; anything else goes to the example origin.
    .replace(/href="(\/[^"]*)"/g, (m, href) => {
      const hash = href.includes('#') ? href.slice(href.indexOf('#')) : '';
      const route = (href.split('#')[0].split('?')[0] || '/').replace(/\.html$/, '') || '/';
      if (LOCAL.has(route)) return `href="${LOCAL.get(route)}${hash}"`;
      return `href="${ORIGIN}${href}"`;
    })
    // The scene script of the home page is set through data-src.
    .replace(/data-src="\/assets\//g, 'data-src="assets/');
}

/** Every assets/ or fonts/ path referenced in a text. */
function refs(text) {
  const out = new Set();
  for (const m of text.matchAll(/(?:^|[\s"'(,=/])((?:assets|fonts)\/[A-Za-z0-9_\-./]+\.[a-z0-9]+)/g)) out.add(m[1]);
  return out;
}

/** The fetch stub (preview copy only). Sample data with made-up usernames; never real riders. */
const STUB = `/* Preview only (scripts/build_site_preview.js): answers /api/... with sample data. Not part of the site. */
(function () {
  'use strict';
  var now = Date.now();
  var lb = {
    updatedAt: now - 3600000,
    topScore: [
      { username: 'ghat_ganesh', score: 94, rides: 61 }, { username: 'meera.rides', score: 91, rides: 48 },
      { username: 'arjun_sweeps', score: 89, rides: 73 }, { username: 'karthik.rides', score: 86, rides: 41 },
      { username: 'lakshmi_r', score: 84, rides: 29 }, { username: 'deccan_dhruv', score: 81, rides: 35 },
      { username: 'ravi.thunder', score: 79, rides: 22 }, { username: 'nila_on_wheels', score: 77, rides: 18 }
    ],
    longestRide: [{ username: 'ladakh_lata', km: 1240 }, { username: 'arjun_sweeps', km: 980 }, { username: 'meera.rides', km: 760 }],
    mostKm: [{ username: 'arjun_sweeps', km: 18400 }, { username: 'ghat_ganesh', km: 15200 }, { username: 'meera.rides', km: 9100 }],
    mostHours: [{ username: 'arjun_sweeps', hours: 410 }, { username: 'night_owl_nk', hours: 312 }],
    mostRides: [{ username: 'arjun_sweeps', rides: 73 }, { username: 'ghat_ganesh', rides: 61 }]
  };
  var stats = { ok: true, enabled: true, stats: {
    ridersWithRide: 1200, kmRidden: 184000, movingHours: 5300, ridesCompleted: 2400, groupRides: 610, largestGroup: 24,
    longestTripKm: 1240, bikes: 900, updatedAt: now - 3600000,
    safety: { sosResolved: 30, crashAlerts: 20, alertsAnswered: 140, medianResponseSec: 150, roadReports: 4100 }
  } };
  var clubs = {
    invites: [{ inviteId: 'inv-demo', name: 'Ghat Owls', typeLabel: 'Riding club', city: 'Ananthagiri', expiresAt: now + 5 * 86400000 }],
    clubs: [{ operatorId: 'op-demo', name: 'Deccan Riders Club', typeLabel: 'Riding club', city: 'Hyderabad', members: 248, joinedAt: now - 200 * 86400000, role: 'MEMBER',
      upcoming: [{ title: 'Sunday breakfast ride to Ananthagiri', startsAt: now + 3 * 86400000, meetName: 'Gachibowli' }],
      broadcasts: [{ title: 'Rain gear', body: 'Monsoon is back: pack a rain liner for Sunday.', at: now - 86400000 }] }],
    privacy: 'Clubs see your username and first name, and your live position only during their rides. Your phone, e-mail and medical ID stay private (an emergency contact is shown to the organiser only while you have an open SOS in their ride).'
  };
  var routes = [
    [/^\\/api\\/public\\/leaderboard/, lb],
    [/^\\/api\\/public\\/(alltime|impact)-stats/, stats],
    [/^\\/api\\/public\\/live-now/, { ridersOnRide: 0, groupsRiding: 0, updatedAt: now }],
    [/^\\/api\\/public\\/community-stories/, { ok: true, stories: [] }],
    [/^\\/community-stories/, { ok: true, stories: [] }],
    [/^\\/api\\/public\\/board/, { ok: true, posts: [] }],
    [/^\\/api\\/membership\\/catalog/, { categories: {} }],
    [/^\\/api\\/clubs$/, clubs]
  ];
  function answer(url) {
    var p = String(url || '');
    try { p = new URL(p, 'https://coroute.example/').pathname + new URL(p, 'https://coroute.example/').search; } catch (e) { /* keep */ }
    for (var i = 0; i < routes.length; i++) if (routes[i][0].test(p)) return { status: 200, body: routes[i][1] };
    return { status: 404, body: { error: 'Not in the preview' } };
  }
  window.fetch = function (url) {
    var a = answer(typeof url === 'string' ? url : (url && url.url));
    return Promise.resolve(new Response(JSON.stringify(a.body), { status: a.status, headers: { 'Content-Type': 'application/json' } }));
  };
  try { navigator.sendBeacon = function () { return true; }; } catch (e) { /* ignore */ }
  // The clubs page shows a signed-in sample (a fake session key that only this stub accepts).
  if (/clubs\\.html$/.test(location.pathname)) {
    try { sessionStorage.setItem('coroute_session', 'preview-session-not-a-real-token'); sessionStorage.setItem('cr.web.lastActive', String(now)); } catch (e) { /* private mode */ }
  }
})();
`;

function main() {
  const site = loadSite(PUB);
  // Never wipe OUT: hand-written files there (such as a preview.html index) stay. Files are overwritten in place;
  // only an index.html this script wrote before (the home page, now home.html) is removed.
  fs.mkdirSync(OUT, { recursive: true });
  const stale = path.join(OUT, 'index.html');
  if (fs.existsSync(stale) && fs.readFileSync(stale, 'utf8').includes('preview-stub.js')) fs.rmSync(stale);
  const needed = new Set();
  const written = [];
  for (const [, [file, out]] of Object.entries(PAGES)) {
    let html = site.render(file, { __ORIGIN__: ORIGIN, __MAX_RIDERS__: '12', __CODE__: 'DEMO12' });
    html = relink(html);
    html = html.replace(/<meta charset="utf-8">/i, (m) => `${m}\n<script src="preview-stub.js"></script>`);
    if (!html.includes('preview-stub.js')) throw new Error(`${file}: no charset meta for the stub`);
    for (const r of refs(html)) needed.add(r);
    fs.writeFileSync(path.join(OUT, out), html);
    written.push(out);
  }
  fs.writeFileSync(path.join(OUT, 'preview-stub.js'), STUB);
  written.push('preview-stub.js');

  // Copy referenced assets; stylesheets are rewritten to relative url()s and add their own references.
  const queue = [...needed];
  const done = new Set();
  while (queue.length) {
    const rel = queue.shift();
    if (done.has(rel)) continue;
    done.add(rel);
    const src = path.join(PUB, rel);
    if (!fs.existsSync(src)) { console.warn(`skip missing ${rel}`); continue; }
    const dst = path.join(OUT, rel);
    fs.mkdirSync(path.dirname(dst), { recursive: true });
    if (rel.endsWith('.css')) {
      const depth = rel.split('/').length - 1;
      const up = '../'.repeat(depth);
      const css = fs.readFileSync(src, 'utf8').replace(/url\(\s*(["']?)\/(assets|fonts)\//g, (m, q, dir) => `url(${q}${up}${dir}/`);
      for (const m of css.matchAll(/url\(\s*["']?((?:\.\.\/)*)((?:assets|fonts)\/[^"')?#]+)/g)) queue.push(m[2]);
      fs.writeFileSync(dst, css);
    } else {
      fs.copyFileSync(src, dst);
    }
    written.push(rel);
  }
  for (const f of ['favicon.svg', 'favicon-32.png', 'apple-touch-icon.png']) {
    fs.copyFileSync(path.join(PUB, f), path.join(OUT, f));
    written.push(f);
  }
  // Privacy check: no e-mail address and no placeholder may leave in the preview pages.
  for (const f of written.filter((x) => x.endsWith('.html'))) {
    const t = fs.readFileSync(path.join(OUT, f), 'utf8');
    if (/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}/.test(t.replace(/[\w.-]+@[\w.-]*coroute\.(?:test|example)/g, ''))) throw new Error(`${f}: e-mail address in the preview`);
    if (/__[A-Z_]+__/.test(t)) throw new Error(`${f}: placeholder left`);
  }
  console.log(`${written.length} files in ${OUT}`);
  for (const f of written.sort()) console.log(`  ${f}`);
}

main();
