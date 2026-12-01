'use strict';
/**
 * Share Kit: unified responsive e-mail layout (light & dark mode, Gmail / Outlook / Apple Mail).
 *
 * Colour tokens follow docs/brand/BRAND_GUIDE_v3.58.md:
 *   Teal #2B7A8C, Visor teal #5FB3C4 / #8FCBD7, Amber #D9822B, Ink #15181C, Paper #F6F4F0.
 *
 * Privacy & consent rules:
 *   - Unsubscribe + e-mail preference links are included ONLY for 'marketing' and 'lifecycle' categories.
 *   - Security alerts, verification codes, receipts, refunds and operational notices NEVER carry unsubscribe links.
 *   - Every render produces both HTML (600 px max table, inline styles, preheader, MSO fallback) and plain text.
 *   - SOS / emergency / safe-now SMS and /e/:token pages never use this module.
 */
const { EMAIL_BRAND, brandHeaderInner } = require('./email_brand');

const PALETTE = Object.freeze({
  teal: EMAIL_BRAND.teal,        // #2B7A8C
  visor: '#5FB3C4',
  darkLink: EMAIL_BRAND.tealOnDark, // #8FCBD7
  amber: EMAIL_BRAND.amber,      // #D9822B
  ink: '#15181C',
  paper: '#F6F4F0',
  cardLight: '#FFFFFF',
  textLight: '#15181C',
  bodyLight: '#2F363E',
  mutedLight: '#5B6470',
  borderLight: '#E3DFD7',
  softLight: '#EEF3F4',
  darkOuter: '#0F1115',
  cardDark: '#15181C',
  textDark: '#F6F4F0',
  bodyDark: '#D8DDE3',
  mutedDark: '#9BA3AE',
  borderDark: '#2A3038',
  softDark: '#1D232A',
});

const UNSUB_ALLOWED = new Set(['marketing', 'lifecycle']);

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function darkCssRules() {
  return '.cr-body{background-color:#0F1115!important;color:#F6F4F0!important;}'
    + '.cr-card{background-color:#15181C!important;border-color:#2A3038!important;}'
    + '.cr-ink{color:#F6F4F0!important;}'
    + '.cr-text{color:#D8DDE3!important;}'
    + '.cr-muted{color:#9BA3AE!important;}'
    + '.cr-rule{border-color:#2A3038!important;}'
    + '.cr-soft{background-color:#1D232A!important;border-color:#2A3038!important;}'
    + '.cr-link{color:#8FCBD7!important;}'
    + '.cr-brand{color:#8FCBD7!important;}'
    + '.cr-code{color:#8FCBD7!important;background-color:#1D232A!important;border-color:#2A3038!important;}'
    + '.cr-strike{color:#9BA3AE!important;}';
}

function defaultCtaHtml(cta) {
  if (!cta || !cta.url || !cta.label) return '';
  const url = esc(cta.url);
  const label = esc(cta.label);
  const secondary = cta.secondary === true;
  const bg = secondary ? 'transparent' : PALETTE.teal;
  const border = secondary ? `border:2px solid ${PALETTE.teal};` : '';
  const fg = secondary ? PALETTE.teal : '#FFFFFF';
  return `<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:8px 0 18px 0;">`
    + `<tr><td align="center" bgcolor="${secondary ? '' : PALETTE.teal}" style="border-radius:8px;background:${bg};${border}">`
    + `<a href="${url}" class="${secondary ? 'cr-link' : ''}" style="display:inline-block;padding:12px 22px;font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;font-size:15px;font-weight:700;line-height:1.2;color:${fg};text-decoration:none;border-radius:8px;">${label}</a>`
    + '</td></tr></table>';
}

function rowsTableHtml(rows, { totalLabel = '', totalValue = '' } = {}) {
  if ((!Array.isArray(rows) || !rows.length) && !totalLabel) return '';
  const rowHtml = (l, v, strong) => '<tr>'
    + `<td class="${strong ? 'cr-ink' : 'cr-text'} cr-rule" style="padding:9px 0;border-bottom:1px solid ${PALETTE.borderLight};font-size:14px;color:${strong ? PALETTE.textLight : PALETTE.bodyLight};${strong ? 'font-weight:700;' : ''}">${esc(l)}</td>`
    + `<td class="${strong ? 'cr-ink' : 'cr-text'} cr-rule" style="padding:9px 0;border-bottom:1px solid ${PALETTE.borderLight};text-align:right;white-space:nowrap;font-size:14px;color:${strong ? PALETTE.textLight : PALETTE.bodyLight};${strong ? 'font-weight:700;' : ''}">${esc(v)}</td>`
    + '</tr>';
  const list = Array.isArray(rows) ? rows.map((r) => rowHtml(r[0], r[1], false)).join('') : '';
  const tot = totalLabel ? rowHtml(totalLabel, totalValue, true) : '';
  return `<tr><td style="padding:4px 0 14px 0;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-top:1px solid ${PALETTE.borderLight};">${list}${tot}</table></td></tr>`;
}

function detailsTableHtml(details) {
  if (!Array.isArray(details) || !details.length) return '';
  const rows = details.map((d) => '<tr>'
    + `<td class="cr-muted" style="padding:3px 0;font-size:13px;color:${PALETTE.mutedLight};">${esc(d[0])}</td>`
    + `<td class="cr-muted" style="padding:3px 0;text-align:right;word-break:break-all;font-size:13px;color:${PALETTE.mutedLight};">${esc(d[1])}</td>`
    + '</tr>').join('');
  return `<tr><td style="padding:2px 0 14px 0;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">${rows}</table></td></tr>`;
}

function heroBannerHtml(banner) {
  if (!banner || !banner.title) return '';
  const eyebrow = banner.eyebrow
    ? `<div style="font-size:11px;font-weight:800;letter-spacing:1.1px;text-transform:uppercase;color:${PALETTE.visor};padding-bottom:6px;">${esc(banner.eyebrow)}</div>`
    : '';
  const meta = banner.meta
    ? `<div style="font-size:14px;font-weight:600;color:${PALETTE.bodyDark};padding-top:8px;">${esc(banner.meta)}</div>`
    : '';
  return '<tr><td style="padding:0 0 18px 0;">'
    + `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:${PALETTE.ink};border-radius:12px;">`
    + `<tr><td style="padding:22px 22px 24px 22px;">${eyebrow}`
    + `<div style="font-size:28px;line-height:1.12;font-weight:800;color:${PALETTE.paper};letter-spacing:-0.3px;">${esc(banner.title)}</div>`
    + `${meta}</td></tr></table></td></tr>`;
}

/**
 * Renders a unified responsive CoRoute e-mail (`600 px`, Gmail/Outlook/Apple Mail, light + dark).
 *
 * @param {object} o
 * @param {'marketing'|'lifecycle'|'account'|'receipt'|'security'|'transactional'} [o.category='account']
 * @returns {{ subject: string, preheader: string, html: string, text: string }}
 */
function renderBrandedEmail({
  subject = 'CoRoute',
  preheader = '',
  heading = '',
  intro = '',
  bodyHtml = '',
  bodyText = '',
  blocks = null, // optional pre-built <tr>...</tr> HTML chunks
  heroBanner = null, // { eyebrow, title, meta } — dark ink header matching EmailInvite design
  heroImage = null, // { url, alt, linkUrl }
  rows = null,
  totalLabel = '',
  totalValue = '',
  details = null,
  cta = null, // { url, label, secondary }
  footerNote = '',
  whyLine = '',
  unsubscribeUrl = '',
  unsubscribeLabel = 'Unsubscribe',
  accountUrl = '',
  supportEmail = '',
  postalAddress = '',
  origin = '',
  category = 'account',
  lang = 'en',
  forceDark = false,
  includeWordmarkImage = true,
} = {}) {
  const safeSubject = String(subject || 'CoRoute').replace(/[\r\n]+/g, ' ').trim().slice(0, 180);
  const safePreheader = String(preheader || '').replace(/[\r\n]+/g, ' ').trim().slice(0, 200);
  const o = String(origin || '').replace(/\/+$/, '');
  const allowUnsub = UNSUB_ALLOWED.has(String(category || '').toLowerCase()) && !!unsubscribeUrl;

  const contentRows = [];
  if (heroBanner && heroBanner.title) {
    contentRows.push(heroBannerHtml(heroBanner));
  }
  if (heroImage && heroImage.url) {
    const alt = esc(heroImage.alt || safeSubject || 'CoRoute ride graphic');
    const imgTag = `<img src="${esc(heroImage.url)}" alt="${alt}" width="544" style="display:block;width:100%;max-width:544px;height:auto;border:0;border-radius:10px;outline:none;text-decoration:none;">`;
    const wrapped = heroImage.linkUrl ? `<a href="${esc(heroImage.linkUrl)}" style="text-decoration:none;">${imgTag}</a>` : imgTag;
    contentRows.push(`<tr><td style="padding:0 0 18px 0;">${wrapped}</td></tr>`);
  }
  if (heading) {
    contentRows.push(`<tr><td class="cr-ink" style="font-size:22px;line-height:1.3;font-weight:700;color:${PALETTE.ink};padding:0 0 10px 0;">${esc(heading)}</td></tr>`);
  }
  if (intro) {
    contentRows.push(`<tr><td class="cr-text" style="font-size:15px;line-height:1.58;color:${PALETTE.bodyLight};padding:0 0 14px 0;">${esc(intro).replace(/\n/g, '<br>')}</td></tr>`);
  }
  if (bodyHtml) {
    contentRows.push(bodyHtml);
  }
  if (Array.isArray(blocks) && blocks.length) {
    for (const b of blocks) if (b) contentRows.push(b);
  }
  contentRows.push(rowsTableHtml(rows, { totalLabel, totalValue }));
  contentRows.push(detailsTableHtml(details));
  if (cta && cta.url && cta.label) {
    contentRows.push(`<tr><td>${defaultCtaHtml(cta)}</td></tr>`);
  }

  const footParts = [];
  if (footerNote) footParts.push(esc(footerNote).replace(/\n/g, '<br>'));
  const linkBits = [];
  if (whyLine) linkBits.push(esc(whyLine));
  if (allowUnsub) {
    linkBits.push(`<a class="cr-muted cr-link" href="${esc(unsubscribeUrl)}" style="color:${PALETTE.mutedLight};text-decoration:underline;">${esc(unsubscribeLabel || 'Unsubscribe')}</a>`);
  }
  if (accountUrl) {
    linkBits.push(`<a class="cr-muted cr-link" href="${esc(accountUrl)}" style="color:${PALETTE.mutedLight};text-decoration:underline;">Manage e-mails</a>`);
  }
  if (linkBits.length) footParts.push(linkBits.join(' &middot; '));
  const brandBits = ['CoRoute'];
  if (supportEmail) brandBits.push(`<a class="cr-muted cr-link" href="mailto:${esc(supportEmail)}" style="color:${PALETTE.mutedLight};text-decoration:underline;">${esc(supportEmail)}</a>`);
  if (postalAddress) brandBits.push(esc(postalAddress));
  footParts.push(brandBits.join(' &middot; '));

  const footerRow = `<tr><td class="cr-muted cr-rule" style="font-size:12px;line-height:1.58;color:${PALETTE.mutedLight};padding-top:16px;border-top:1px solid ${PALETTE.borderLight};">${footParts.join('<br><br>')}</td></tr>`;

  const darkRules = forceDark ? darkCssRules() : `@media (prefers-color-scheme: dark){${darkCssRules()}}`;
  const wordmarkHtml = includeWordmarkImage ? brandHeaderInner(o) : `<span class="cr-brand" style="font-size:16px;font-weight:800;color:${PALETTE.teal};letter-spacing:-0.2px;">CoRoute</span>`;

  const preheaderHtml = safePreheader
    ? `<div style="display:none;max-height:0;overflow:hidden;opacity:0;color:transparent;mso-hide:all;font-size:1px;line-height:1px;">${esc(safePreheader)}${'&#847;&zwnj;&nbsp;'.repeat(28)}</div>`
    : '';

  const langCode = ['en', 'hi', 'te'].includes(lang) ? lang : 'en';
  const html = '<!doctype html>'
    + `<html lang="${langCode}" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office"><head>`
    + '<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
    + '<meta http-equiv="X-UA-Compatible" content="IE=edge">'
    + '<meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark">'
    + `<title>${esc(safeSubject)}</title>`
    + `<style>:root{color-scheme:light dark;supported-color-schemes:light dark;}${darkRules}@media (max-width:620px){.cr-pad{padding:20px 16px!important;}}</style>`
    + '<!--[if mso]><style>table,td{font-family:Segoe UI,Arial,sans-serif!important;}</style><![endif]-->'
    + '</head>'
    + `<body class="cr-body" style="margin:0;padding:0;background-color:${PALETTE.paper};color:${PALETTE.ink};font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;-webkit-text-size-adjust:100%;">`
    + preheaderHtml
    + `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" class="cr-body" style="background-color:${PALETTE.paper};">`
    + '<tr><td align="center" style="padding:24px 12px;">'
    + '<!--[if mso]><table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" align="center"><tr><td><![endif]-->'
    + `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" class="cr-card cr-pad" style="max-width:600px;background-color:${PALETTE.cardLight};border-radius:14px;border:1px solid ${PALETTE.borderLight};padding:28px 28px 20px;">`
    + `<tr><td class="cr-brand" style="padding:0 0 18px 0;">${wordmarkHtml}</td></tr>`
    + contentRows.join('')
    + footerRow
    + '</table>'
    + '<!--[if mso]></td></tr></table><![endif]-->'
    + '</td></tr></table></body></html>';

  // Paired plain-text message (no HTML tags, clean spacing).
  const textParts = [];
  if (heading) textParts.push(heading);
  if (intro) textParts.push(intro);
  if (bodyText) textParts.push(bodyText);
  if (Array.isArray(rows) && rows.length) {
    textParts.push(rows.map(([l, v]) => `${l}: ${v}`).concat(totalLabel ? [`${totalLabel}: ${totalValue}`] : []).join('\n'));
  } else if (totalLabel) {
    textParts.push(`${totalLabel}: ${totalValue}`);
  }
  if (Array.isArray(details) && details.length) {
    textParts.push(details.map(([l, v]) => `${l}: ${v}`).join('\n'));
  }
  if (cta && cta.url && cta.label) {
    textParts.push(`${cta.label}: ${cta.url}`);
  }
  if (footerNote) textParts.push(footerNote);
  if (whyLine) textParts.push(whyLine);
  if (allowUnsub) textParts.push(`${unsubscribeLabel || 'Unsubscribe'}: ${unsubscribeUrl}`);
  if (accountUrl) textParts.push(`Manage e-mails: ${accountUrl}`);
  if (supportEmail) textParts.push(`Support: ${supportEmail}`);
  textParts.push('-- CoRoute');

  return {
    subject: safeSubject,
    preheader: safePreheader,
    html,
    text: textParts.filter((x) => String(x || '').trim()).join('\n\n'),
  };
}

module.exports = { PALETTE, UNSUB_ALLOWED, esc, darkCssRules, renderBrandedEmail };
