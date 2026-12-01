'use strict';
/**
 * Share Kit e-mail composer + transactional invite sender (`gateway/src/share_kit_emails.js`).
 *
 * Renders branded Share Kit transactional e-mails across the unified 600 px layout:
 *   - Ride invite (`share_ride_invite_email`)
 *   - Planned trip invite / reminder / change / cancel (`share_trip_invite_email`, `planned_trip_*_email`)
 *   - Friend invite (`share_friend_invite_email`)
 *   - Club invite (`share_club_invite_email`)
 *   - Guardian live link (`share_guardian_email`) — strictly generic, never exposes live coordinates
 *   - Ride report (`share_report_email`)
 *   - Badge earned (`share_badge_email`)
 */
const express = require('express');
const rateLimit = require('express-rate-limit');
const { renderBrandedEmail } = require('./email_layout');
const { SHARE_KIT_DEFINITIONS } = require('./share_kit_definitions');
const { FEATURE_OFF, FEATURE_OFF_MESSAGE } = require('./feature_flags');
const { validEmail } = require('./mailer');

const TEMPLATE_BY_KIND = Object.freeze({
  ride_invite: 'share_ride_invite_email',
  trip_invite: 'share_trip_invite_email',
  trip_reminder: 'planned_trip_reminder_email',
  trip_change: 'planned_trip_change_email',
  trip_cancel: 'planned_trip_cancel_email',
  friend_invite: 'share_friend_invite_email',
  club_invite: 'share_club_invite_email',
  guardian: 'share_guardian_email',
  ride_report: 'share_report_email',
  badge: 'share_badge_email',
});

const INVITE_KINDS = Object.freeze(['ride_invite', 'trip_invite', 'friend_invite', 'club_invite', 'guardian']);
const MAX_EMAILS_PER_RIDE_PER_DAY = 10;

function requiredVarsForDef(def) {
  if (!def || !Array.isArray(def.variables)) return [];
  return def.variables
    .filter((v) => !/^optional\b/i.test(String(v.description || '').trim()))
    .map((v) => v.name);
}

function validateShareEmailVars(id, vars = {}) {
  const def = SHARE_KIT_DEFINITIONS[id];
  if (!def) return [];
  const src = vars && typeof vars === 'object' ? vars : {};
  const missing = [];
  for (const name of requiredVarsForDef(def)) {
    const val = src[name];
    if (val == null || String(val).trim().length === 0) missing.push(name);
  }
  return missing;
}

function resolveCtaUrl(id, vars = {}, rendered = {}, origin = '') {
  const o = String(origin || '').replace(/\/+$/, '');
  const src = vars && typeof vars === 'object' ? vars : {};
  const def = SHARE_KIT_DEFINITIONS[id];
  const defUrlVar = (def && Array.isArray(def.variables) ? def.variables : [])
    .find((v) => /url$/i.test(v.name) && String(src[v.name] || '').trim());
  const varKey = defUrlVar ? defUrlVar.name : Object.keys(src).find((k) => /url$/i.test(k) && String(src[k] || '').trim());
  const ren = rendered && typeof rendered === 'object' ? rendered : {};
  const renKey = Object.keys(ren).find((k) => /url$/i.test(k) && String(ren[k] || '').trim());
  const raw = varKey ? String(src[varKey]).trim() : (renKey ? String(ren[renKey]).trim() : '');
  if (!raw) return `${o}/`;
  return raw.startsWith('/') ? `${o}${raw}` : raw;
}

async function buildShareKitEmail(templates, kind, vars = {}, {
  lang = 'en',
  origin = '',
  supportEmail = '',
  accountUrl = '',
  heroBanner = null,
  heroImage = null,
  rows = null,
  details = null,
  forceDark = false,
} = {}) {
  const id = TEMPLATE_BY_KIND[kind] || kind;
  const missing = validateShareEmailVars(id, vars);
  if (missing.length) {
    throw Object.assign(
      new Error(`Missing required Share Kit e-mail variable(s) for ${id}: ${missing.join(', ')}`),
      { code: 'MISSING_TEMPLATE_VAR', status: 400, missing },
    );
  }
  const o = String(origin || '').replace(/\/+$/, '');
  const rendered = await templates.render(id, vars, {
    lang,
    constants: { origin: o, supportEmail },
  });
  const ctaUrl = resolveCtaUrl(id, vars, rendered, o);
  const cta = rendered.buttonLabel ? { label: rendered.buttonLabel, url: ctaUrl } : null;

  return renderBrandedEmail({
    subject: rendered.subject || 'CoRoute',
    preheader: rendered.preheader || '',
    heroBanner,
    heroImage,
    heading: rendered.heading || rendered.subject || 'CoRoute',
    intro: rendered.intro || '',
    rows,
    details,
    cta,
    footerNote: rendered.footer || '',
    whyLine: kind === 'guardian'
      ? 'This live-tracking notice was shared with you by a rider on CoRoute.'
      : 'Sent via CoRoute.',
    accountUrl: accountUrl || `${o}/account#emails`,
    supportEmail,
    origin: o,
    category: 'account',
    lang,
    forceDark,
  });
}

function istDayKey(ms = Date.now()) {
  try {
    return new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Kolkata',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }).format(new Date(ms));
  } catch {
    return new Date(ms).toISOString().slice(0, 10);
  }
}

function formatWhenIst(ms) {
  const n = Number(ms);
  if (!Number.isFinite(n) || n <= 0) return '';
  try {
    return `${new Intl.DateTimeFormat('en-IN', {
      timeZone: 'Asia/Kolkata',
      weekday: 'short',
      day: 'numeric',
      month: 'short',
      hour: 'numeric',
      minute: '2-digit',
      hour12: true,
    }).format(new Date(n))} IST`;
  } catch {
    return new Date(n).toISOString();
  }
}

const firstWord = (s) => String(s || '').trim().split(/\s+/)[0] || '';

function shareEmailRouter({
  convoys = null,
  tripPlans = null,
  repo = null,
  gate = null,
  requireAuth = null,
  featureFlags = null,
  mailer = null,
  templates,
  config = {},
  originOf = null,
  logger = console,
  clock = Date.now,
} = {}) {
  const r = express.Router();
  const dailyCounts = new Map(); // `${capKey}|${dayKey}` -> count

  const limiter = rateLimit({
    windowMs: 60 * 1000,
    limit: 20,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: { error: 'Too many invite requests. Please try again in a moment.', code: 'RATE_LIMIT' },
  });
  const authMw = requireAuth && gate ? [requireAuth(gate)] : [];

  r.post('/share/email-invite', ...authMw, limiter, async (req, res, next) => {
    try {
      if (featureFlags && (!featureFlags.isOn('shareKit') || !featureFlags.isOn('brandedEmails'))) {
        return res.status(403).json({ error: FEATURE_OFF_MESSAGE, code: FEATURE_OFF });
      }
      if (!mailer || !mailer.enabled) {
        return res.status(503).json({ error: 'E-mail is not configured on this server.', code: 'MAIL_OFF' });
      }

      const body = req.body && typeof req.body === 'object' ? req.body : {};
      const kind = String(body.kind || '').trim();
      if (!INVITE_KINDS.includes(kind)) {
        return res.status(400).json({ error: 'Unsupported Share Kit invite kind.', code: 'BAD_KIND' });
      }

      const rawList = Array.isArray(body.emails)
        ? body.emails
        : (body.to != null ? String(body.to).split(/[,;\s]+/) : []);
      const cleanEmails = [];
      const seen = new Set();
      for (const item of rawList) {
        const e = String(item || '').trim().toLowerCase();
        if (!e) continue;
        if (!validEmail(e)) {
          return res.status(400).json({ error: `Invalid e-mail address: ${e.slice(0, 60)}`, code: 'BAD_EMAIL' });
        }
        if (!seen.has(e)) {
          seen.add(e);
          cleanEmails.push(e);
        }
      }
      if (!cleanEmails.length) {
        return res.status(400).json({ error: 'Enter at least one valid recipient e-mail address.', code: 'NO_RECIPIENTS' });
      }
      if (cleanEmails.length > MAX_EMAILS_PER_RIDE_PER_DAY) {
        return res.status(400).json({ error: `At most ${MAX_EMAILS_PER_RIDE_PER_DAY} addresses per invite.`, code: 'TOO_MANY_RECIPIENTS' });
      }

      const uid = req.user && req.user.userId;
      if (!uid) return res.status(401).json({ error: 'Sign in required.', code: 'UNAUTHENTICATED' });
      const userFirst = firstWord(req.user?.name) || firstWord(body.host || body.firstName || body.riderFirstName);
      const origin = String(
        (originOf && originOf(req)) || config.publicOrigin || config.linkOrigin || 'https://coroute.in',
      ).replace(/\/+$/, '');
      const lang = String(body.lang || 'en').trim().toLowerCase();
      const supportEmail = String(config.supportEmail || '').trim();

      let vars;
      let capKey;
      let heroBanner = null;
      let rows = null;

      if (kind === 'ride_invite') {
        const gid = String(body.groupId || '').trim();
        const rawCode = String(body.code || '').trim().toUpperCase();
        let meta = null;
        if (convoys && convoys.rooms) {
          if (gid && convoys.rooms.has(gid)) {
            meta = convoys.rooms.get(gid).meta;
          } else if (rawCode) {
            for (const room of convoys.rooms.values()) {
              if (room?.meta && String(room.meta.joinCode || '').toUpperCase() === rawCode) {
                meta = room.meta;
                break;
              }
            }
          }
        }
        if (!meta && repo && typeof repo.getActiveConvoyByJoinCode === 'function' && rawCode) {
          meta = await repo.getActiveConvoyByJoinCode(rawCode).catch(() => null);
        }
        if (!meta && repo && typeof repo.getConvoyMeta === 'function' && gid) {
          meta = await repo.getConvoyMeta(gid).catch(() => null);
        }
        if (!meta) {
          return res.status(404).json({ error: 'Ride not found.', code: 'NOT_FOUND' });
        }
        const ownerId = meta.tripOwnerUserId || meta.createdByUserId;
        if (ownerId !== uid) {
          return res.status(403).json({ error: 'Only the ride host can send ride invite e-mails.', code: 'FORBIDDEN' });
        }
        const joinCode = String(meta.joinCode || rawCode || '').trim().toUpperCase();
        const dest = String(meta.destinationName || body.destination || meta.name || '').trim();
        const rideName = String(meta.name || dest || '').trim();
        const when = formatWhenIst(meta.scheduledAt || meta.createdAtEpochMs) || String(body.date || '').trim();
        const hostName = firstWord(meta.createdByUserName) || userFirst;
        vars = {
          host: hostName,
          rideName,
          destination: dest,
          date: when,
          code: joinCode,
          joinUrl: `${origin}/join/${joinCode}`,
        };
        capKey = `ride:${meta.groupId || joinCode}`;
        heroBanner = {
          eyebrow: `GROUP RIDE · FROM ${hostName.toUpperCase()}`,
          title: rideName,
          meta: `${when} · ${dest}`,
        };
        rows = [
          ['When', when],
          ['To', dest],
          ['Ride code', joinCode],
        ];
      } else if (kind === 'trip_invite') {
        const tripCode = String(body.code || '').trim().toUpperCase();
        let plan = null;
        if (tripPlans && typeof tripPlans.byCode === 'function' && tripCode) {
          plan = await tripPlans.byCode(tripCode).catch(() => null);
        }
        if (!plan) {
          return res.status(404).json({ error: 'Planned trip not found.', code: 'NOT_FOUND' });
        }
        const hostId = plan.hostId || plan.createdByUserId || plan.userId;
        if (hostId !== uid) {
          return res.status(403).json({ error: 'Only the trip host can send trip invite e-mails.', code: 'FORBIDDEN' });
        }
        const joinCode = String(plan.joinCode || tripCode).trim().toUpperCase();
        const tripName = String(plan.title || plan.name || '').trim();
        const dest = String(plan.destinationName || plan.destination?.name || body.destination || tripName).trim();
        const when = formatWhenIst(plan.startsAt || plan.scheduledAt) || String(body.date || '').trim();
        const hostName = firstWord(plan.hostName) || userFirst;
        vars = {
          host: hostName,
          tripName,
          destination: dest,
          date: when,
          tripUrl: `${origin}/join/${joinCode}`,
        };
        capKey = `trip:${plan.tripId || joinCode}`;
      } else if (kind === 'friend_invite') {
        const code = String(body.code || '').trim().toUpperCase();
        vars = {
          firstName: userFirst,
          code,
          inviteUrl: `${origin}/join/friend/${code}`,
        };
        capKey = `friend:${uid}`;
      } else if (kind === 'club_invite') {
        const code = String(body.code || '').trim().toUpperCase();
        // Review fix (Claude): the club must exist and belong to the sender; never e-mail a club name typed by
        // the client (our domain would send any text to any address).
        let op = null;
        if (repo && repo.soda && code) {
          try {
            const OP = require('./operators');
            op = await OP.operatorByInviteCode(repo.soda, code);
          } catch { op = null; }
        }
        if (!op || !op.name) {
          return res.status(404).json({ error: 'Club not found.', code: 'NOT_FOUND' });
        }
        if (op.ownerUserId !== uid) {
          return res.status(403).json({ error: 'Only the club owner can send club invite e-mails.', code: 'FORBIDDEN' });
        }
        const clubName = String(op.name).trim();
        vars = {
          clubName,
          code,
          clubUrl: `${origin}/clubs/join/${code}`,
        };
        capKey = `club:${code || uid}`;
      } else {
        // guardian live link
        // Review fix (Claude): only our own /watch links, never any URL the client sends (phishing via our domain).
        const rawUrl = String(body.watchUrl || body.link || '').trim();
        let watchPath = '';
        if (rawUrl.startsWith(`${origin}/watch`)) watchPath = rawUrl.slice(origin.length);
        else if (rawUrl.startsWith('/watch')) watchPath = rawUrl;
        if (!/^\/watch[\/?#][A-Za-z0-9_\-\/?=&#.]*$|^\/watch$/.test(watchPath)) {
          return res.status(400).json({ error: 'Only CoRoute live links can be sent.', code: 'BAD_LINK' });
        }
        const safeWatch = `${origin}${watchPath}`;
        vars = {
          riderFirstName: userFirst,
          watchUrl: safeWatch,
        };
        capKey = `guardian:${uid}`;
      }

      const dayKey = istDayKey(clock());
      const fullCapKey = `${capKey}|${dayKey}`;
      // Prune stale day keys if map grows large
      if (dailyCounts.size > 2000) {
        for (const k of dailyCounts.keys()) {
          if (!k.endsWith(`|${dayKey}`)) dailyCounts.delete(k);
        }
      }
      const used = dailyCounts.get(fullCapKey) || 0;
      if (used + cleanEmails.length > MAX_EMAILS_PER_RIDE_PER_DAY) {
        return res.status(429).json({
          error: `Daily limit of ${MAX_EMAILS_PER_RIDE_PER_DAY} invite e-mails reached.`,
          code: 'SHARE_EMAIL_CAP',
          sentToday: used,
          remaining: Math.max(0, MAX_EMAILS_PER_RIDE_PER_DAY - used),
        });
      }

      const mail = await buildShareKitEmail(templates, kind, vars, {
        lang,
        origin,
        supportEmail,
        heroBanner,
        rows,
      });

      let sentCount = 0;
      for (const to of cleanEmails) {
        const result = await mailer.send({
          to,
          subject: mail.subject,
          html: mail.html,
          text: mail.text,
          headers: { 'X-CoRoute-Mail': `share-${kind}`, 'X-CoRoute-Kind': kind },
        });
        if (result && result.sent) sentCount++;
      }
      if (!sentCount) {
        return res.status(503).json({ error: 'Could not send invite e-mail right now.', code: 'MAIL_FAILED' });
      }
      dailyCounts.set(fullCapKey, used + sentCount);
      return res.json({
        ok: true,
        sent: sentCount,
        sentToday: used + sentCount,
        remaining: Math.max(0, MAX_EMAILS_PER_RIDE_PER_DAY - (used + sentCount)),
      });
    } catch (e) {
      if (e && e.status === 400) {
        return res.status(400).json({ error: e.message, code: e.code || 'BAD_REQUEST', missing: e.missing });
      }
      logger?.warn?.(`[share-email] error: ${e && e.message}`);
      return next(e);
    }
  });

  return r;
}

module.exports = {
  TEMPLATE_BY_KIND,
  INVITE_KINDS,
  MAX_EMAILS_PER_RIDE_PER_DAY,
  requiredVarsForDef,
  validateShareEmailVars,
  buildShareKitEmail,
  shareEmailRouter,
};
