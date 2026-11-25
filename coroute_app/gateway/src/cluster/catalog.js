'use strict';
/**
 * v3.57.9 cluster placement (docs/CLUSTER_PLACEMENT.md): the services CoRoute can place on its nodes (4 OCI VMs and
 * any Raspberry Pi that registers), with what each one needs and where it may run.
 *
 * kind
 *   live    rides, sockets, SOS, ride control. In-memory rooms: NOT moved per click (a move is the live switchover of
 *           deploy/RUNBOOK.md: drain, promote, twin). Shown, measured, pinned to the live node.
 *   voice   intercom (/voice): a separate voice node process (src/voice_node.js, VOICE_RELAY_MODE=remote on the live
 *           node). Heavy audio fan-out moved off the live node; the floor and membership stay with the live node.
 *   web     database-only HTTP routes (all WEB in deploy/route_split.md), routed by Caddy on vm1 to the placed nodes.
 *   job     leased background jobs (src/job_lease.js): the placed nodes are the job's preferred nodes; any other web
 *           node still takes it over when the placed ones are gone (fail safe).
 *   tool    software that runs where it is installed (routing engine, monitoring): placement is informational.
 *
 * profile: rough cost used by the planner when there is no measured load yet (today's traffic; measured load
 *   replaces it as riders grow). cpu = share of one reference core, memMb = resident memory, netMbps = steady traffic.
 * cloudOnly: never placed on home hardware (a Pi): live / SOS and payments.
 */
const SERVICES = Object.freeze([
  { id: 'live', name: 'Live rides and SOS', kind: 'live', cloudOnly: true, pinned: true,
    about: 'Ride rooms, positions, SOS fan-out, ride control. Stays on the live node; moving it is a planned switchover.',
    routeClasses: ['/ws', '/api/convoys', '/api/guardian', '/api/v1', '/api/sos', '/api/operator', '/api/ride-invites', '/e', '/watch', '/ride', '/join'],
    profile: { cpu: 0.12, memMb: 320, netMbps: 2 } },
  { id: 'voice', name: 'Intercom (voice)', kind: 'voice', cloudOnly: true, port: 3010,
    about: 'Group talk audio. Runs as its own voice node; the live node still decides who may talk.',
    routeClasses: ['/voice'], profile: { cpu: 0.08, memMb: 140, netMbps: 6 } },
  { id: 'web.trips', name: 'Planned trips', kind: 'web', paths: ['/api/trips', '/api/trips/*'], routeClasses: ['/api/trips'],
    about: 'My trips, trip page, RSVP, checklist, trip reports.', profile: { cpu: 0.02, memMb: 60, netMbps: 0.3 } },
  { id: 'web.chat', name: 'Chats', kind: 'web', paths: ['/api/chats', '/api/chats/*'], routeClasses: ['/api/chats'],
    about: 'Friend, crew and trip chats.', profile: { cpu: 0.02, memMb: 50, netMbps: 0.3 } },
  { id: 'web.social', name: 'Friends, crews, clubs, score', kind: 'web',
    paths: ['/api/friends*', '/api/crews*', '/api/communities*', '/api/clubs*', '/api/blocks*', '/api/users*', '/api/leaderboard*', '/api/score*', '/api/people*'],
    routeClasses: ['/api/friends', '/api/crews', '/api/communities', '/api/clubs', '/api/blocks', '/api/users', '/api/leaderboard', '/api/leaderboards', '/api/score', '/api/people'],
    about: 'Social features and leaderboards.', profile: { cpu: 0.015, memMb: 50, netMbps: 0.2 } },
  { id: 'web.explore', name: 'Explore, places, roads, routing', kind: 'web',
    paths: ['/api/explore*', '/api/places*', '/api/destinations*', '/api/road-hazards*', '/api/road-risk*', '/api/intel*', '/api/geo*', '/api/essentials*'],
    routeClasses: ['/api/explore', '/api/places', '/api/destinations', '/api/road-hazards', '/api/road-risk', '/api/intel', '/api/geo', '/api/essentials'],
    about: 'Route planning, weather, places, road warnings (CPU and network heavy).', profile: { cpu: 0.04, memMb: 90, netMbps: 1 } },
  { id: 'web.account', name: 'Accounts and profile', kind: 'web', paths: ['/api/me', '/api/me/*', '/api/auth/*'],
    routeClasses: ['/api/me', '/api/auth'], about: 'Sign-in, sessions, profile, settings.', profile: { cpu: 0.02, memMb: 60, netMbps: 0.2 } },
  { id: 'web.admin', name: 'Web admin', kind: 'web', paths: ['/api/admin/*', '/admin', '/admin/*'], routeClasses: ['/api/admin', '/admin'],
    about: 'This console and its reports.', profile: { cpu: 0.01, memMb: 60, netMbps: 0.1 } },
  { id: 'web.payments', name: 'Website shop and payments', kind: 'web', cloudOnly: true,
    paths: ['/api/membership*', '/api/payments*', '/api/orders*', '/api/razorpay*', '/api/plans*', '/signin', '/plans', '/account', '/checkout', '/receipt'],
    routeClasses: ['/api/membership', '/api/payments', '/api/orders', '/api/razorpay', '/api/plans', '/signin', '/plans', '/account', '/checkout', '/receipt'],
    about: 'Plans and payments (cloud only: payment callbacks must always be answered).', profile: { cpu: 0.01, memMb: 40, netMbps: 0.1 } },
  { id: 'web.site', name: 'Website and other API', kind: 'web', catchAll: true, paths: [],
    routeClasses: ['/', '/api'], about: 'Everything else on the web side (public pages, other API calls).', profile: { cpu: 0.02, memMb: 60, netMbps: 0.5 } },
  { id: 'jobs.reports', name: 'Reports and analytics jobs', kind: 'job', jobs: ['business-nightly', 'business-weekly-summary', 'rider-score-daily', 'public-stats', 'subscriptions'],
    about: 'Nightly business numbers, rider scores, public stats.', profile: { cpu: 0.04, memMb: 80, netMbps: 0.1 } },
  { id: 'jobs.intel', name: 'Road intelligence jobs', kind: 'job', jobs: ['intel-aggregate', 'intel-daily', 'intel-insights', 'intel-export-pull', 'intel-db-migrate'],
    about: 'Hazards, rough roads, rider ETAs from ride data (CPU heavy).', profile: { cpu: 0.08, memMb: 150, netMbps: 0.1 } },
  { id: 'jobs.notify', name: 'Pushes, e-mails, campaigns', kind: 'job',
    jobs: ['push-campaigns', 'push-reminders', 'push-news-caps', 'lifecycle-mail', 'mail-retry', 'offer-emails', 'email-studio', 'trip-plans'],
    about: 'Scheduled pushes and e-mails, trip reminders.', profile: { cpu: 0.015, memMb: 50, netMbps: 0.2 } },
  { id: 'jobs.maintenance', name: 'Clean-up and housekeeping', kind: 'job',
    jobs: ['retention', 'db-keepalive', 'diag-log-retention', 'idempotency-sweep', 'jobs-cleanup', 'push-dedup-purge', 'push-log-purge', 'auth-sessions-sweep', 'unverified-accounts-purge', 'username-backfill', 'coupon-seed', 'cas-rev-seed'],
    about: 'Retention, purges, keep-alive.', profile: { cpu: 0.015, memMb: 40, netMbps: 0.05 } },
  { id: 'routing', name: 'Routing engine (Valhalla)', kind: 'tool', minMemMb: 3000,
    about: 'Self-hosted motorcycle routing (needs ~3 GB RAM: an 8 GB Pi or an A1 VM).', profile: { cpu: 0.3, memMb: 2500, netMbps: 0.2 } },
]);

/** Jobs that stay where they are whatever the placement (they touch ride rooms or are safety paths). */
const PINNED_JOBS = new Set(['sos-sms', 'guardian-push', 'convoy-auto-end', 'route-weather-live']);

const BY_ID = new Map(SERVICES.map((s) => [s.id, s]));
const serviceOf = (id) => BY_ID.get(id) || null;

/** The service of a leased job name, or null (unknown / pinned jobs keep their role preference). */
function serviceOfJob(name) {
  if (PINNED_JOBS.has(name)) return null;
  for (const s of SERVICES) if (s.kind === 'job' && s.jobs.includes(name)) return s.id;
  return null;
}

/** The service of a metrics route class (src/metrics.js routeClass), for measured load. */
function serviceOfRouteClass(cls) {
  for (const s of SERVICES) if (s.routeClasses && s.routeClasses.includes(cls)) return s.id;
  return cls === '/voice' ? 'voice' : 'web.site';
}

module.exports = { SERVICES, PINNED_JOBS, serviceOf, serviceOfJob, serviceOfRouteClass };
