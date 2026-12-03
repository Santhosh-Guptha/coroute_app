/* Preview only (scripts/build_site_preview.js): answers /api/... with sample data. Not part of the site. */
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
    [/^\/api\/public\/leaderboard/, lb],
    [/^\/api\/public\/(alltime|impact)-stats/, stats],
    [/^\/api\/public\/live-now/, { ridersOnRide: 0, groupsRiding: 0, updatedAt: now }],
    [/^\/api\/public\/community-stories/, { ok: true, stories: [] }],
    [/^\/community-stories/, { ok: true, stories: [] }],
    [/^\/api\/public\/board/, { ok: true, posts: [] }],
    [/^\/api\/membership\/catalog/, { categories: {} }],
    [/^\/api\/clubs$/, clubs]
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
  if (/clubs\.html$/.test(location.pathname)) {
    try { sessionStorage.setItem('coroute_session', 'preview-session-not-a-real-token'); sessionStorage.setItem('cr.web.lastActive', String(now)); } catch (e) { /* private mode */ }
  }
})();
