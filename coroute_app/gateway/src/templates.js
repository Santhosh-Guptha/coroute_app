'use strict';
/**
 * Message templates the web admin can edit (docs/features_355/notifications_admin.md, "Templates"):
 * the purchase receipt and refund e-mails, the SOS and "safe now" SMS (DLT registered), the neutral
 * plan push notices and the guardian arrival message.
 *
 *  - Text with {{variable}} placeholders. Each template has a FIXED list of variables: an unknown
 *    one is refused, so a typo can never send "{{nmae}}" to a rider.
 *  - DLT SMS templates (India): the text is registered with the operator, so the variables and their
 *    order must stay exactly as registered; the admin is warned that any change of the fixed text
 *    needs a re-registration (sos_sms.md). Values are capped at 30 characters (the DLT {#var#} limit).
 *  - Push templates reach the Play app: the policy guard (policy_terms.js) refuses money / buying /
 *    offer words, like admin pushes.
 *  - E-mail templates edit the words (subject, heading, intro, footer). The HTML layout and the
 *    payment lines are built by code (purchase_email.js) with every value escaped. 3.57: the welcome and
 *    ride summary e-mails (lifecycle_emails.js) have more word fields; their preview also returns the
 *    whole e-mail (mailPreview).
 *  - Stored in collection `message_templates` (one document per template, current fields + the last
 *    20 versions). Reset writes the defaults as a new version. Reads are cached for 30 s per node.
 */
const { forbiddenTermIn, policyRefusal } = require('./policy_terms');
const { LANGUAGES, SHARE_KIT_DEFINITIONS } = require('./share_kit_definitions');
const { renderBrandedEmail } = require('./email_layout');

const COLLECTION = 'message_templates';
const VAR_RE = /\{\{\s*([A-Za-z][A-Za-z0-9_]*)\s*\}\}/g;
const MAX_HISTORY = 20;
const DLT_VAR_MAX = 30;

const v = (name, sample, description) => ({ name, sample, description });
const EMAIL_FIELDS = {
  subject: { label: 'Subject', max: 150 },
  heading: { label: 'Heading', max: 120 },
  intro: { label: 'Intro paragraph', max: 1500, multiline: true },
  footer: { label: 'Footer', max: 1500, multiline: true },
};

/** Every editable template: its fields, variables (fixed) and default text. */
const DEFINITIONS = Object.freeze({
  purchase_receipt: {
    label: 'Purchase receipt e-mail', channel: 'email',
    description: 'Sent once after a successful website payment (both the payment check and the Razorpay webhook paths). The payment lines (plan, list price, offer, coupon, credit, tax, amount charged) are added below the intro by the server.',
    fields: EMAIL_FIELDS,
    variables: [v('name', 'Asha', 'Rider name (or "there")'), v('plan', 'Small Group', 'Plan name'), v('period', '10 Nov 2026 to 10 Dec 2026', 'Plan period'),
      v('amount', '₹499.00', 'Amount charged'), v('orderId', 'order_Nx12AbCdEf', 'Razorpay order id'), v('paymentId', 'pay_Nx12AbCdEf', 'Razorpay payment id'),
      v('date', '10 Nov 2026, 14:05 IST', 'Payment date (India time)'), v('receiptUrl', 'https://coroute.example/receipt?order=order_Nx12AbCdEf', 'Receipt page link'),
      v('supportEmail', 'support@coroute.example', 'Support e-mail')],
    defaults: {
      subject: 'Your CoRoute receipt: {{plan}}',
      heading: 'Thank you, {{name}}',
      intro: 'Your {{plan}} plan is active ({{period}}). Here are your payment details.',
      footer: 'You can see this receipt any time at {{receiptUrl}}. Questions about this payment? Write to {{supportEmail}} and mention order {{orderId}}.',
    },
  },
  refund: {
    label: 'Refund e-mail', channel: 'email',
    description: 'Sent once per refund amount when a refund is processed (admin refund or Razorpay webhook).',
    fields: EMAIL_FIELDS,
    variables: [v('name', 'Asha', 'Rider name (or "there")'), v('plan', 'Small Group', 'Plan name'), v('amount', '₹499.00', 'Amount refunded'),
      v('orderId', 'order_Nx12AbCdEf', 'Razorpay order id'), v('paymentId', 'pay_Nx12AbCdEf', 'Razorpay payment id'), v('refundId', 'rfnd_Nx12AbCdEf', 'Refund id'),
      v('date', '12 Nov 2026, 10:30 IST', 'Refund date (India time)'), v('receiptUrl', 'https://coroute.example/receipt?order=order_Nx12AbCdEf', 'Receipt page link'),
      v('supportEmail', 'support@coroute.example', 'Support e-mail')],
    defaults: {
      subject: 'Your CoRoute refund: {{amount}}',
      heading: 'Your refund is on its way',
      intro: 'Hi {{name}}, we refunded {{amount}} for your {{plan}} plan. Banks usually show it within 5 to 7 working days.',
      footer: 'Order {{orderId}}. Questions? Write to {{supportEmail}}.',
    },
  },
  // 3.57 lifecycle e-mails (lifecycle_emails.js, docs/features_355/lifecycle_emails.md).
  welcome: {
    label: 'Welcome e-mail', channel: 'email', lifecycle: true,
    description: 'Sent once to every new account (password or Google sign-up). The steps, the safety line and the footer always go out. The group rides block is added only while the rider keeps "Tips and news" on: the free line in Free for everyone mode, else the plans line with a "See group plans" button (with the welcome coupon when one is set below).',
    fields: {
      subject: { label: 'Subject', max: 150 },
      heading: { label: 'Heading', max: 120 },
      intro: { label: 'Intro paragraph', max: 800, multiline: true },
      step1: { label: 'Step 1', max: 240 },
      step2: { label: 'Step 2', max: 240 },
      step3: { label: 'Step 3', max: 240 },
      safetyLine: { label: 'Safety line', max: 300, multiline: true },
      guideLine: { label: 'Guide line (above the guide button)', max: 300, multiline: true },
      plansLine: { label: 'Group rides: Paid / Free up to limits', max: 400, multiline: true },
      freeLine: { label: 'Group rides: Free for everyone', max: 400, multiline: true },
      footer: { label: 'Footer', max: 800, multiline: true },
    },
    variables: [v('name', 'Asha', 'First name (or "there")'), v('username', 'SwiftFalcon482', 'Username, without the @'),
      v('guideUrl', 'https://coroute.example/guide', 'Quick start guide link'), v('accountUrl', 'https://coroute.example/account', 'Website account link'),
      v('supportEmail', 'support@coroute.example', 'Support e-mail (or the website contact form)')],
    defaults: {
      subject: 'Welcome to CoRoute, {{name}}',
      heading: 'Welcome, {{name}}',
      intro: 'You are @{{username}} on CoRoute. Three quick steps get you ready for your first ride.',
      step1: 'Add your emergency contact and Medical ID: Profile > Emergency contact & Medical ID.',
      step2: 'Add your bike: Profile > My bikes > Add bike.',
      step3: 'Start a ride: tap Start Ride on Home. Crash detection starts once you are moving.',
      safetyLine: 'Every safety feature is free for every rider: crash detection, SOS alerts to your group and your emergency contact, and a check-in when you have not arrived on time.',
      guideLine: 'The quick start guide walks through the permissions and your first solo or group ride.',
      plansLine: 'Joining a group ride is always free. To host one for your friends, pick a group plan on the website.',
      freeLine: 'Group rides are free right now: host one and share the ride code with your friends.',
      footer: 'Questions? Write to {{supportEmail}}. Your e-mail choices are on your account page: {{accountUrl}}',
    },
  },
  trip_memory: {
    label: 'Ride summary e-mail', channel: 'email', lifecycle: true,
    description: 'Sent once per rider per ride, after the trip report is ready, for rides of at least 2 km and 10 minutes. The facts (date, distance, riding time, stops, riders), the route picture (start and end left off) and the "View trip report" button are added by the server. Riders turn these off with "Ride summaries".',
    fields: {
      subject: { label: 'Subject', max: 150 },
      heading: { label: 'Heading', max: 120 },
      intro: { label: 'Intro paragraph', max: 800, multiline: true },
      rateLine: { label: 'Rate your stops line', max: 300, multiline: true },
      footer: { label: 'Footer', max: 800, multiline: true },
    },
    variables: [v('name', 'Asha', 'First name (or "there")'), v('rideName', 'Nandi Hills sunrise ride', 'Ride name'), v('distance', '128 km', 'Distance'),
      v('ridingTime', '3 h 25 min', 'Riding time'), v('date', '10 Nov 2026', 'Ride date (India)'), v('stops', '3', 'Stops'), v('riders', '5', 'Riders in the group'),
      v('groupName', 'Weekend Riders', 'Group or crew name (may be empty)'), v('reportUrl', 'https://coroute.example/trip/TRIP-AB12CD-usr_asha', 'Trip report link')],
    defaults: {
      subject: 'Your ride: {{rideName}} · {{distance}}',
      heading: '{{rideName}}',
      intro: 'Good riding, {{name}}. Here is your ride of {{date}}.',
      rateLine: 'Stopped somewhere good? Rate the places you stopped in the app, so other riders know what to expect.',
      footer: 'Only you get this summary of your own ride. The start and the end of your route are left off the picture.',
    },
  },
  // 3.57 round 3: e-mails an admin sends to one rider from the web admin rider page (src/admin_riders.js,
  // docs/features_355/web_riders_admin.md). Laid out by the e-mail studio renderer (footer, dark mode, escaping).
  plan_assigned: {
    label: 'Plan assigned e-mail', channel: 'email', riderAction: true,
    description: 'Sent when an admin assigns a plan to a rider (Riders > Assign plan, "Send e-mail to rider" ticked). An account e-mail: no offer consent needed; a bounced or reported address is skipped. A "See your account" button opens /account.',
    fields: {
      subject: { label: 'Subject', max: 150 },
      heading: { label: 'Heading', max: 120 },
      intro: { label: 'Message', max: 1500, multiline: true },
      buttonLabel: { label: 'Button text (opens /account)', max: 40 },
      footer: { label: 'Footer note', max: 500, multiline: true },
    },
    variables: [v('name', 'Asha', 'First name (or "there")'), v('username', 'SwiftFalcon482', 'Username, without the @'),
      v('plan', 'Small Group', 'Plan name'), v('validUntil', '14 Dec 2026', 'Plan end date (India)')],
    defaults: {
      subject: 'Your {{plan}} plan is active',
      heading: 'You now have {{plan}}',
      intro: 'Hi {{name}}, the CoRoute team gave your account the **{{plan}}** plan. It is active now and runs until **{{validUntil}}**.\n\nYour app shows it on its own. Nothing to pay and nothing renews.',
      buttonLabel: 'See your account',
      footer: 'Questions? Reply to the CoRoute team through the website.',
    },
  },
  coupon_gift: {
    label: 'Coupon for you e-mail', channel: 'email', riderAction: true,
    description: 'Sent with a personal single-use coupon an admin gives to one rider (Riders > Give a coupon). An offer e-mail: only to riders who agreed to offer e-mails, unless the admin marks it a service message the rider asked for (with a note). The coupon block (code, discount, valid until, "Use on plans" button) is added by the server.',
    fields: {
      subject: { label: 'Subject', max: 150 },
      heading: { label: 'Heading', max: 120 },
      intro: { label: 'Message', max: 1500, multiline: true },
      buttonLabel: { label: 'Coupon button text', max: 40 },
      footer: { label: 'Footer note', max: 500, multiline: true },
    },
    variables: [v('name', 'Asha', 'First name (or "there")'), v('username', 'SwiftFalcon482', 'Username, without the @'),
      v('code', 'GIFT-QHR95Q2X', 'The personal code'), v('discount', '40% off', 'The discount'), v('validUntil', '30 Nov 2026', 'Coupon valid until (India)')],
    defaults: {
      subject: '{{name}}, a coupon just for you',
      heading: 'A coupon for your next group plan',
      intro: 'Hi {{name}}, here is a personal code for **{{discount}}** on a CoRoute group plan. It works once, only on your account, until {{validUntil}}.',
      buttonLabel: 'Use on plans',
      footer: 'Every safety feature stays free for every rider.',
    },
  },
  sos_sms: {
    label: 'SOS SMS (DLT)', channel: 'sms', dlt: true,
    description: 'Sent by the server to the rider\'s emergency contacts when an SOS reaches it and the phone could not text them. {{origin}} is this site\'s address (fixed text in the DLT registration).',
    fields: { text: { label: 'SMS text', max: 300, multiline: true } },
    constants: ['origin'],
    variables: [v('name', 'Asha', 'Rider name (30 characters at most)'), v('token', 'Ab3dEf6hIj9lMn0pQr2tUv', 'Live link code (22 characters)'),
      v('lat', '12.97160', 'Latitude'), v('lng', '77.59456', 'Longitude'), v('time', '14:05', 'Time of the SOS (India time)')],
    defaults: {
      text: 'CoRoute SOS: {{name}} needs help. Live: {{origin}}/e/{{token}} Lat {{lat}} Lng {{lng}} at {{time}} IST. Call 112. -CoRoute',
    },
  },
  sos_safe_sms: {
    label: 'SOS safe-now SMS (DLT)', channel: 'sms', dlt: true,
    description: 'Sent to the same contacts when the SOS is resolved or cancelled.',
    fields: { text: { label: 'SMS text', max: 300, multiline: true } },
    variables: [v('name', 'Asha', 'Rider name (30 characters at most)'), v('time', '14:20', 'Time the SOS was closed (India time)')],
    defaults: {
      text: 'CoRoute: {{name}} is safe now. The SOS alert was closed at {{time}} IST. No action is needed. -CoRoute',
    },
  },
  // v3.58.2 Calm Alerts all-clear SMS (rule 9, section 5).
  sos_all_clear_sms: {
    label: 'SOS all-clear SMS (DLT)', channel: 'sms', dlt: true,
    description: 'Sent to the same contacts when an SOS closes as a false alarm or verified safe.',
    fields: { text: { label: 'SMS text', max: 300, multiline: true } },
    variables: [v('name', 'Asha', 'Rider name (30 characters at most)'), v('confirmation', 'checked by Arjun', 'Who confirmed it (30 characters at most)'),
      v('time', '14:20 IST', 'Time closed (30 characters at most)')],
    defaults: {
      text: 'CoRoute ALL CLEAR: {{name}} is safe. It was a false alarm, {{confirmation}} at {{time}}. No action needed. The location link is now off.',
    },
  },
  push_plan_active: {
    label: 'Push: plan active', channel: 'push', playNeutral: true,
    description: 'Neutral account status when a plan becomes active (Play policy: no prices, buying or offer words).',
    fields: { title: { label: 'Title', max: 65 }, body: { label: 'Body', max: 240, multiline: true } },
    variables: [v('plan', 'Small Group', 'Plan name')],
    defaults: { title: 'Your plan', body: 'Your {{plan}} plan is active.' },
  },
  push_plan_ending: {
    label: 'Push: plan ending', channel: 'push', playNeutral: true,
    description: 'Neutral reminder a few days before a plan ends (no "renew", no link).',
    fields: { title: { label: 'Title', max: 65 }, body: { label: 'Body', max: 240, multiline: true } },
    variables: [v('date', '12 Dec', 'End date')],
    defaults: { title: 'Your plan', body: 'Your plan ends on {{date}}.' },
  },
  // Round 6 business brain (src/business/summary.js): the Monday e-mail to the MASTER_ADMIN addresses. The numbers
  // (riders, rides, SOS / crash, revenue, at-risk list, servers) are added below the intro by the server.
  owner_weekly_summary: {
    label: 'Weekly owner summary e-mail', channel: 'email',
    description: 'Sent every Monday at 09:00 India time to the administrators (Settings > Weekly summary). The week\'s numbers are added below the intro by the server: riders active and new, rides, SOS and crash alerts with how they ended, revenue, riders at risk, server health.',
    fields: EMAIL_FIELDS,
    variables: [v('week', '2 Nov to 8 Nov 2026', 'The week the numbers are for'), v('activeRiders', '412', 'Riders who opened the app'), v('newRiders', '38', 'New sign-ups'),
      v('revenue', '\u20b912,480', 'Net revenue of the week'), v('atRisk', '17', 'Riders on the at-risk list'), v('adminUrl', 'https://coroute.example/admin#/business', 'Business pages link')],
    defaults: {
      subject: 'CoRoute last week: {{activeRiders}} riders active, {{revenue}}',
      heading: 'Your week on CoRoute',
      intro: 'Here is how CoRoute did in the week of {{week}}.',
      footer: 'Details, charts and the list of riders at risk are in the web admin: {{adminUrl}}. You get this e-mail because you are a CoRoute administrator. Turn it off under Settings > Weekly summary.',
    },
  },
  guardian_arrival: {
    label: 'Guardian: arrived safely', channel: 'webpush',
    description: 'Browser notification to Ride Guardian watchers when the rider arrives. No names or places are sent.',
    fields: { title: { label: 'Title', max: 65 }, body: { label: 'Body', max: 200, multiline: true } },
    variables: [],
    defaults: { title: 'CoRoute: arrived safely', body: 'The rider arrived safely. Location sharing has stopped.' },
  },
  ...SHARE_KIT_DEFINITIONS,
});

const normalizeLang = (lang, def = null) => {
  if (def && def.dlt) return 'en';
  const l = String(lang || 'en').trim().toLowerCase();
  return LANGUAGES.includes(l) ? l : 'en';
};

function defaultFieldsFor(def, lang = 'en') {
  const l = normalizeLang(lang, def);
  if (l !== 'en' && def.translations && def.translations[l]) {
    return { ...def.defaults, ...def.translations[l] };
  }
  return { ...def.defaults };
}

class TemplateError extends Error {
  constructor(message, code = 'BAD_TEMPLATE', status = 400) { super(message); this.code = code; this.status = status; }
}

const varsIn = (text) => [...String(text || '').matchAll(VAR_RE)].map((m) => m[1]);
const clean = (s) => String(s == null ? '' : s).replace(/\r\n/g, '\n').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, '');

/** Fills {{var}} placeholders; unknown ones stay as they are (validation refuses them first). */
function fill(text, vars) {
  return String(text || '').replace(VAR_RE, (m, k) => (Object.prototype.hasOwnProperty.call(vars, k) && vars[k] != null ? String(vars[k]) : m));
}

/**
 * Problems with `fields` for template `id`: { errors: [..], warnings: [..] }. Errors block saving.
 */
function validateFields(id, fields) {
  const def = DEFINITIONS[id];
  const errors = []; const warnings = [];
  if (!def) return { errors: ['Unknown template.'], warnings };
  if (!fields || typeof fields !== 'object' || Array.isArray(fields)) return { errors: ['Template fields are missing.'], warnings };
  const allowed = new Set([...def.variables.map((x) => x.name), ...(def.constants || [])]);
  for (const k of Object.keys(fields)) if (!def.fields[k]) errors.push(`Unknown field "${k}".`);
  for (const [k, spec] of Object.entries(def.fields)) {
    const text = clean(fields[k]);
    if (!text.trim()) { errors.push(`${spec.label} is empty.`); continue; }
    if (text.length > spec.max) errors.push(`${spec.label} is longer than ${spec.max} characters.`);
    if (!spec.multiline && /\n/.test(text)) errors.push(`${spec.label} must be one line.`);
    const bad = varsIn(text).filter((n) => !allowed.has(n));
    if (bad.length) errors.push(`${spec.label} uses unknown variable${bad.length > 1 ? 's' : ''} ${[...new Set(bad)].map((n) => `{{${n}}}`).join(', ')}. Allowed: ${[...allowed].map((n) => `{{${n}}}`).join(', ') || 'none'}.`);
    // Single braces that look like a mistyped placeholder.
    if (/\{[^{}]*\}/.test(text.replace(VAR_RE, ''))) errors.push(`${spec.label} has a { } that is not a {{variable}}.`);
    if (def.playNeutral || ['push', 'message', 'image', 'og'].includes(def.channel)) {
      const term = forbiddenTermIn(fill(text, Object.fromEntries(def.variables.map((x) => [x.name, '']))));
      if (term) errors.push(policyRefusal(term, `${spec.label}`));
    }
  }
  if (def.channel === 'message') {
    const rawLines = clean(fields.text).split('\n').map((l) => l.trim()).filter((l) => l.length > 0);
    if (rawLines.length > 5) {
      errors.push('Share message must be at most 4 lines plus the link (5 lines max).');
    }
    if (rawLines.length > 0 && !/^\*[^*\n]{2,120}\*$/.test(rawLines[0])) {
      errors.push('First line of a share message must be bold WhatsApp text (*Heading*).');
    }
    const hasLinkVar = def.variables.some((x) => x.name === 'link');
    if (hasLinkVar && rawLines.length > 0 && rawLines[rawLines.length - 1] !== '{{link}}') {
      errors.push('Place {{link}} on its own last line.');
    }
  }
  if (def.dlt) {
    const text = clean(fields.text);
    const want = varsIn(def.defaults.text);
    const got = varsIn(text);
    if (want.join(',') !== got.join(',')) {
      errors.push(`A DLT template must keep exactly these variables in this order: ${want.map((n) => `{{${n}}}`).join(' ')}.`);
    }
    if (/[^\x20-\x7e\n£¥èéùìòÇØøÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ¤¡ÄÖÑÜ§¿äöñüà]/.test(text)) warnings.push('This text has characters outside the GSM set: each SMS part then holds 70 characters instead of 160.');
    if (text !== clean(def.defaults.text)) warnings.push('DLT: the operator only delivers SMS that match the registered template exactly. Register this new text (and its template id) before saving it, or texts will be blocked.');
  }
  return { errors, warnings };
}

function shareEmailPreview(def, rendered, { origin = '', lang = 'en', forceDark = false, vars = null } = {}) {
  const o = String(origin || '').replace(/\/+$/, '');
  const sampleVars = Object.fromEntries((def.variables || []).map((v) => [v.name, v.sample]));
  const varSource = { ...sampleVars, ...(vars && typeof vars === 'object' ? vars : {}) };
  const varLinkKey = Object.keys(varSource).find((k) => /url$/i.test(k) && String(varSource[k] || '').trim());
  const renderedLinkKey = Object.keys(rendered || {}).find((k) => /url$/i.test(k) && String(rendered[k] || '').trim());
  const rawCtaUrl = varLinkKey
    ? String(varSource[varLinkKey]).trim()
    : (renderedLinkKey ? String(rendered[renderedLinkKey]).trim() : '');
  const ctaUrl = rawCtaUrl ? (rawCtaUrl.startsWith('/') ? `${o}${rawCtaUrl}` : rawCtaUrl) : `${o}/`;
  const category = def.lifecycle ? 'lifecycle' : 'account';
  return renderBrandedEmail({
    subject: rendered.subject || def.label,
    preheader: rendered.preheader || '',
    heading: rendered.heading || rendered.subject || def.label,
    intro: rendered.intro || '',
    cta: rendered.buttonLabel ? { label: rendered.buttonLabel, url: ctaUrl } : null,
    footerNote: rendered.footer || '',
    origin,
    category,
    lang,
    forceDark,
  });
}

class TemplateStore {
  constructor({ soda = null, logger = console, clock = Date.now, cacheMs = 30000 } = {}) {
    this.soda = soda; this.logger = logger; this.clock = clock; this.cacheMs = cacheMs;
    this.cache = new Map(); // id -> { at, doc }
    this.ready = null;
  }

  async _ensure() {
    if (!this.soda) return;
    if (!this.ready) {
      this.ready = (async () => {
        await this.soda.ensureCollection(COLLECTION);
        await this.soda.ensureIndex(COLLECTION, { name: `${COLLECTION}_id_ux`, unique: true, fields: [{ path: 'id' }] });
      })().catch((e) => { this.ready = null; throw e; });
    }
    await this.ready;
  }

  async _doc(id) {
    const c = this.cache.get(id);
    if (c && this.clock() - c.at < this.cacheMs) return c.doc;
    let doc = null;
    try {
      await this._ensure();
      const row = this.soda ? await this.soda.findOne(COLLECTION, { id }) : null;
      doc = row ? row.value : null;
    } catch (e) { this.logger.warn?.(`[templates] read failed (defaults used): ${e.message}`); }
    this.cache.set(id, { at: this.clock(), doc });
    return doc;
  }

  /** Current fields of a template for `lang` (saved version -> translated default -> English). */
  async fields(id, { lang = 'en' } = {}) {
    const def = DEFINITIONS[id];
    if (!def) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
    const l = normalizeLang(lang, def);
    const doc = await this._doc(id);
    const f = l === 'en'
      ? (doc && doc.fields && typeof doc.fields === 'object' ? doc.fields : null)
      : (doc && doc.langs && doc.langs[l] && typeof doc.langs[l] === 'object' ? doc.langs[l] : null);
    const fallback = defaultFieldsFor(def, l);
    // A saved version that no longer validates (definitions changed) falls back to defaults.
    if (f && validateFields(id, f).errors.length === 0) return { ...fallback, ...f };
    if (l !== 'en') return defaultFieldsFor(def, l);
    return fallback;
  }

  /**
   * Rendered text of every field. `vars` values are strings; DLT templates cap each at 30 characters.
   * `override`: fields to render instead of the stored ones (preview).
   */
  async render(id, vars = {}, { lang = 'en', override = null, constants = {} } = {}) {
    const def = DEFINITIONS[id];
    if (!def) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
    const fields = override || (await this.fields(id, { lang }));
    const values = {};
    for (const x of def.variables) {
      let s = clean(vars[x.name] == null ? '' : vars[x.name]).replace(/\s+/g, ' ').trim();
      if (def.dlt && s.length > DLT_VAR_MAX) s = s.slice(0, DLT_VAR_MAX).trim();
      values[x.name] = s;
    }
    for (const k of def.constants || []) values[k] = String(constants[k] == null ? '' : constants[k]);
    const out = {};
    for (const k of Object.keys(def.fields)) out[k] = fill(clean(fields[k]), values);
    return out;
  }

  /** Everything the admin page needs. */
  async list() {
    const out = [];
    for (const [id, def] of Object.entries(DEFINITIONS)) {
      const doc = await this._doc(id);
      const current = await this.fields(id, { lang: 'en' });
      const langs = {};
      const langDefaults = {};
      for (const l of (def.dlt ? ['en'] : LANGUAGES)) {
        langs[l] = await this.fields(id, { lang: l });
        langDefaults[l] = defaultFieldsFor(def, l);
      }
      out.push({
        id, label: def.label, item: def.item || null, channel: def.channel, description: def.description, dlt: !!def.dlt, playNeutral: !!def.playNeutral, lifecycle: !!def.lifecycle,
        languages: def.dlt ? ['en'] : [...LANGUAGES], langs, langDefaults,
        fields: def.fields, variables: def.variables, constants: def.constants || [], defaults: def.defaults, current,
        version: (doc && doc.version) || 0, updatedAt: (doc && doc.updatedAt) || null, updatedBy: (doc && doc.updatedBy) || null,
        isDefault: JSON.stringify(current) === JSON.stringify(def.defaults),
        warning: def.dlt ? 'DLT registered text: keep the variables; any change of the words needs a new DLT registration first.' : null,
      });
    }
    return out;
  }

  async history(id) {
    if (!DEFINITIONS[id]) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
    const doc = await this._doc(id);
    return (doc && Array.isArray(doc.history) ? doc.history : []).slice().reverse();
  }

  /** Validates and stores a new version for `lang`. Returns { version, lang, warnings }. Throws TemplateError. */
  async save(id, fields, { by = 'admin', reset = false, lang = 'en' } = {}) {
    const def = DEFINITIONS[id];
    if (!def) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
    const l = normalizeLang(lang, def);
    const picked = {};
    for (const k of Object.keys(def.fields)) picked[k] = clean(fields && fields[k]);
    const extra = fields && typeof fields === 'object' ? Object.keys(fields).filter((k) => !def.fields[k]) : [];
    const { errors, warnings } = validateFields(id, extra.length ? { ...picked, ...Object.fromEntries(extra.map((k) => [k, fields[k]])) } : picked);
    if (errors.length) throw Object.assign(new TemplateError(errors.join(' '), 'BAD_TEMPLATE', 400), { errors, warnings });
    if (!this.soda) throw new TemplateError('Templates cannot be saved without a database.', 'NO_STORE', 503);
    await this._ensure();
    const row = await this.soda.findOne(COLLECTION, { id });
    const prev = row ? row.value : null;
    const now = this.clock();
    const version = ((prev && prev.version) || 0) + 1;
    const entry = { version, lang: l, fields: picked, updatedAt: now, updatedBy: String(by).slice(0, 120), reset: !!reset };
    const history = [...((prev && prev.history) || []), entry].slice(-MAX_HISTORY);
    const nextLangs = { ...(prev && prev.langs ? prev.langs : {}) };
    nextLangs[l] = picked;
    const enFields = l === 'en' ? picked : (prev && prev.fields ? prev.fields : { ...def.defaults });
    const doc = { id, version, fields: enFields, langs: nextLangs, updatedAt: now, updatedBy: entry.updatedBy, history };
    await this.soda.upsertBy(COLLECTION, { id }, doc);
    this.cache.set(id, { at: now, doc });
    return { version, lang: l, warnings };
  }

  async reset(id, { by = 'admin', lang = 'en' } = {}) {
    const def = DEFINITIONS[id];
    if (!def) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
    const l = normalizeLang(lang, def);
    return this.save(id, defaultFieldsFor(def, l), { by, reset: true, lang: l });
  }

  /** Rendered sample (the variables' samples) of `fields` (or the stored ones), with problems. */
  async preview(id, fields = null, { lang = 'en', constants = {} } = {}) {
    const def = DEFINITIONS[id];
    if (!def) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
    const l = normalizeLang(lang, def);
    const f = fields ? Object.fromEntries(Object.keys(def.fields).map((k) => [k, clean(fields[k])])) : await this.fields(id, { lang: l });
    const check = validateFields(id, fields || f);
    const sample = Object.fromEntries(def.variables.map((x) => [x.name, x.sample]));
    const rendered = await this.render(id, sample, { lang: l, override: f, constants });
    const out = { rendered, lang: l, errors: check.errors, warnings: check.warnings };
    if (def.channel === 'message') {
      const lines = clean(rendered.text).split('\n').filter((x) => x.length > 0);
      out.messageBubble = {
        text: rendered.text,
        headline: (lines[0] || '').replace(/^\*|\*$/g, ''),
        bodyLines: lines.slice(1, -1),
        linkLine: lines.length > 1 ? lines[lines.length - 1] : '',
        lineCount: lines.length,
      };
    } else if (def.channel === 'image') {
      out.imageSpec = { ...rendered };
    } else if (def.channel === 'og') {
      out.ogPreview = { ...rendered };
    }
    return out;
  }
}

/** /api/admin/templates (mounted behind requireAuth + requireAdmin). */
function templatesAdminRouter({ templates, constants = () => ({}), audit = null, mailPreview = null, testSend = null }) {
  const express = require('express');
  const r = express.Router();
  r.use((req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });
  const fail = (res, e, next) => {
    if (e instanceof TemplateError) return res.status(e.status).json({ error: e.message, code: e.code, errors: e.errors || undefined, warnings: e.warnings || undefined });
    return next(e);
  };
  const by = (req) => (req.user && (req.user.email || req.user.userId)) || 'admin';
  const langOf = (req) => (req.body && req.body.lang) || req.query.lang || 'en';
  r.get('/', async (req, res, next) => { try { res.json({ languages: LANGUAGES, templates: await templates.list() }); } catch (e) { fail(res, e, next); } });
  r.get('/:id/history', async (req, res, next) => { try { res.json({ history: await templates.history(req.params.id) }); } catch (e) { fail(res, e, next); } });
  r.post('/:id/preview', async (req, res, next) => {
    try {
      const lang = langOf(req);
      const out = await templates.preview(req.params.id, req.body && req.body.fields ? req.body.fields : null, { lang, constants: constants() });
      const def = DEFINITIONS[req.params.id];
      if (!out.errors.length && def && def.channel === 'email') {
        const customMail = mailPreview ? await mailPreview(req.params.id, out.rendered, { lang }).catch(() => null) : null;
        if (customMail) {
          out.mail = customMail;
        } else {
          const light = shareEmailPreview(def, out.rendered, { origin: constants().origin || '', lang, forceDark: false });
          const dark = shareEmailPreview(def, out.rendered, { origin: constants().origin || '', lang, forceDark: true });
          out.mail = { ...light, htmlDark: dark.html };
        }
      }
      res.json(out);
    } catch (e) { fail(res, e, next); }
  });
  r.post('/:id/test-send', async (req, res, next) => {
    try {
      const def = DEFINITIONS[req.params.id];
      if (!def) throw new TemplateError('Unknown template.', 'UNKNOWN_TEMPLATE', 404);
      if (def.channel !== 'email') throw new TemplateError('Only e-mail templates support test send.', 'BAD_CHANNEL', 400);
      const lang = langOf(req);
      const out = await templates.preview(req.params.id, req.body && req.body.fields ? req.body.fields : null, { lang, constants: constants() });
      if (out.errors.length) throw Object.assign(new TemplateError(out.errors.join(' '), 'BAD_TEMPLATE', 400), { errors: out.errors, warnings: out.warnings });
      const customMail = mailPreview ? await mailPreview(req.params.id, out.rendered, { lang }).catch(() => null) : null;
      const mail = customMail || shareEmailPreview(def, out.rendered, { origin: constants().origin || '', lang });
      if (!testSend) return res.status(503).json({ error: 'Test send is not configured.', code: 'MAIL_OFF' });
      const result = await testSend(req, mail, req.params.id);
      if (audit) audit({ by: by(req), action: 'template.test_send', target: req.params.id, details: { lang, sent: !!result.sent }, at: Date.now() });
      res.status(result.status || (result.sent ? 200 : 503)).json(result);
    } catch (e) { fail(res, e, next); }
  });
  r.put('/:id', async (req, res, next) => {
    try {
      const out = await templates.save(req.params.id, (req.body && req.body.fields) || {}, { by: by(req), lang: langOf(req) });
      if (audit) audit({ by: by(req), action: 'template.save', target: req.params.id, details: { version: out.version, lang: out.lang }, at: Date.now() });
      res.json({ ok: true, ...out });
    } catch (e) { fail(res, e, next); }
  });
  r.post('/:id/reset', async (req, res, next) => {
    try {
      const out = await templates.reset(req.params.id, { by: by(req), lang: langOf(req) });
      if (audit) audit({ by: by(req), action: 'template.reset', target: req.params.id, details: { version: out.version, lang: out.lang }, at: Date.now() });
      res.json({ ok: true, ...out });
    } catch (e) { fail(res, e, next); }
  });
  return r;
}

module.exports = {
  DEFINITIONS, LANGUAGES, TemplateStore, TemplateError, validateFields, templatesAdminRouter,
  shareEmailPreview, fill, varsIn, normalizeLang, defaultFieldsFor, COLLECTION, DLT_VAR_MAX,
};
