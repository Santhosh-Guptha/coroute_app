# Agent prompt: Share Kit: branded emails, WhatsApp and share messages, dynamic share images, customizable trip cards

**Owner request:** 30 Nov 2026. **Roles:** Claude (architect) wrote this and reviews; Antigravity builds.
**Order:** after Phase 1 build 1 device QA fixes (if any). This is a separate build from the voice builds.
**Read first:** `CLAUDE.md`, `AGENT_BOARD.md`, `docs/brand/BRAND_GUIDE_v3.58.md` (colours, wordmark, type).

---

## 1. Goal

Everything CoRoute sends or lets a rider share looks branded, clear and good: emails, WhatsApp and other share messages, link previews and share images. Each has proper templates and images made for the content.

Riders can make their own trip card: their photo, their words, a layout of their choice. The CoRoute watermark and a few facts stay mandatory.

## 2. What already exists (build on it, never duplicate)

| Area | Code | What it does today |
| --- | --- | --- |
| Email header brand | `gateway/src/email_brand.js` | Hosted PNG wordmark, teal fallback text |
| Admin-editable templates | `gateway/src/templates.js` | Fixed `{{variables}}` per template, unknown ones refused; purchase / refund emails, SOS / safe-now SMS, pushes |
| Emails | `mailer.js`, `lifecycle_emails.js`, `security_emails.js`, `email_codes.js`, `purchase_email.js`, `offer_emails.js`, `email_marketing.js`, `marketing_templates.js`, `crew_ride_invites.js` | Each builds its own HTML today |
| Link previews | `gateway/src/invite_cards.js` | OG / Twitter tags on `/join/<CODE>` and `/join/friend/<CODE>`; **static** images `public/assets/og/ride.png`, `friend.png`; strict privacy rules on what a crawler sees |
| Ride share image | `lib/presentation/report/ride_share_card.dart` | Card drawn in Flutter (`RepaintBoundary` → PNG), shared with `share_plus` |
| Friend invite | `/join/friend/<CODE>` | Acts as "referral" today. There is no referral reward system; don't invent one. |

## 3. Everything shareable (one template set each)

| Item | Message (WhatsApp / SMS / any app) | Share image (made on the phone) | Link preview (server OG image) | Email |
| --- | --- | --- | --- | --- |
| Ride invite (code / link / QR) | yes | yes: ride name, date, destination, host first name, code, QR | **dynamic** (same facts as today's rules) | yes (invite email) |
| Planned trip page (TRP-) | yes | yes | dynamic | yes (invite, reminder, change, cancel) |
| Friend invite ("referral") | yes | yes: "Ride with me on CoRoute", inviter first name + photo if they allow, QR | generic (never says whose code) | yes |
| Club / crew invite | yes | yes | dynamic: club name, logo | yes |
| Live ride link for family (Ride Guardian) | yes | **no image** | **generic only, never location or route** | yes (guardian email) |
| Ride report / journey card | yes | **customizable trip card** (section 5) | dynamic for a public report link: route sketch without start and end | optional |
| Badges / milestones | yes | yes | n/a | optional |
| Welcome, verification codes, security, receipts, lifecycle, offers | n/a | n/a | n/a | yes, all on the new email system |

**Never templated or decorated:** SOS texts, emergency pages `/e/:token`, safe-now texts. They stay exactly as they are (plain, fast, DLT-registered).

## 4. Template system (one place)

1. Extend `templates.js` into a **Share Kit registry**: one entry per (item × channel × language), with a fixed variable list as today, and unknown variables refused.
   - Channels: `email_html`, `email_text`, `message` (WhatsApp / SMS), `image` (layout id plus text slots), `og` (title, description, image layout).
   - Languages: en, hi, te. Fall back to English.
2. **The web admin edits them:** list, edit, live preview for each channel (email in light and dark, message as a WhatsApp-style bubble, image and OG rendered) and **test send** to the admin's own email.
3. **Message style (WhatsApp / SMS):** short, at most 4 lines plus the link.
   - The first line bold, WhatsApp style (`*Join Anu's ride*`).
   - The link on its own last line.
   - No prices or buying words in anything the app shares (Play policy: `dart tool/play_policy_scan.dart` = 0).
   - Plain words, no emoji unless the admin adds them.
4. **Message plus image together:** use `share_plus` with the PNG and the text, so WhatsApp gets both in one share. Show a preview sheet before sharing (image, text, "Edit text").

## 5. Customizable trip card (ride report / journey)

| Part | Rider can change | Mandatory (cannot be removed) |
| --- | --- | --- |
| Photo | Add their own photo (camera or gallery, crop to card), or no photo (route-sketch card) | — |
| Layout | 3 layouts: Photo full, Photo + stats, Route sketch. Light / dark | — |
| Title | Yes, up to 40 characters (default: ride name) | — |
| Caption | Yes, up to 80 characters, optional | — |
| Facts | Choose which to show: distance, duration, riders, places, elevation | **At least one fact stays.** Speed never appears (owner rule: no speed in public). |
| Watermark | Position: bottom-left or bottom-right only | **CoRoute wordmark plus "coroute" link text**, always visible, at least 6% of card width, contrast-checked against the photo (a dark or light plate behind it if needed) |
| Privacy | — | **Start and end hidden by default** (first and last 500 m cut from the sketch). Privacy zones (home / office) are never shown. No exact times of day unless the rider turns them on. |

- **Sizes:** WhatsApp / Instagram story 1080×1920, square 1080×1080, link 1200×630.
- **Rendered on the phone** (no upload needed to share). Only uploaded when the rider posts it to the ride feed (later phase), with the same privacy rules.
- **Faces:** the rider's own choice. Show a one-line note "Only share photos people agreed to" the first time.

## 6. Dynamic link-preview images (server)

- Replace the static `og/ride.png` with images rendered per item. Use the same strict facts as today (`invite_cards.js` rules: host first name, ride name, destination name, day / time, rider count; never the start place, positions, other names or phones).
- **Rendering:** SVG template → PNG with `@resvg/resvg-js` (prebuilt binaries for x64 and arm64), using the brand fonts bundled.
  - Cache by content hash (memory plus disk, 7 days). Max 1200×630, max 300 KB.
  - On any render error, fall back to today's static PNG.
  - Rate-limit renders per IP.
- **Where it runs:** on the WEB nodes (the cluster `web.site` / `web.trips` placement). Never on the live node's hot path. Do a render timing check on a 1 GB VM and log it.
- **Ride Guardian / live links:** generic image only.

## 7. Email system (all emails)

- **One responsive layout:**
  - table-based, inline CSS, 600 px max width, works in Gmail, Outlook and Apple Mail;
  - dark-mode friendly colours from the brand guide;
  - a preheader line;
  - the hosted PNG wordmark (`email_brand.js`);
  - a hero image slot (the dynamic card for invites, trips and reports), with alt text on every image;
  - one clear button;
  - a footer with the support line.
- **Unsubscribe and preferences:** only on marketing and lifecycle emails, never on security or receipts.
- **A plain-text part for every email.** No images that carry the only copy of important information.
- **Migrate every existing email builder** (section 2 list) onto the layout plus the Share Kit templates, keeping their current wording as the default template text.
- **Privacy:** emails to people outside the ride never contain positions or other riders' contact details.

## 8. Admin switches (`gateway/src/feature_flags.js`, `defaultOn: false`, server-enforced, app reads them)

- `shareKit` (messages plus share images in the app).
- `dynamicOgImages` (server previews; off = static images).
- `tripCardCustom` (the customizable trip card; off = today's card).
- `brandedEmails` (new email layout; off = current emails).

Switching any of them off falls back to today's behaviour.

## 9. Tests

- **Gateway:**
  - registry variable checks (unknown refused, all languages fall back);
  - OG renderer: facts whitelist, no start place or names leaked, cache, fallback on error, size cap;
  - every email renders HTML plus text with no unreplaced `{{…}}`;
  - unsubscribe only on allowed kinds;
  - switches.
- **Dart:**
  - trip card rules: the watermark is always present and of minimum size; at least one fact; never speed; start and end cut; text limits;
  - share text at most 4 lines plus the link; play policy scan 0;
  - widget tests for the three layouts, light and dark.
- **Email client check:** export 3 sample emails as HTML files to `docs/design/share_kit/samples/` for Claude's review.

## 10. Design and review

- **Design published (30 Nov 2026):** canvas "CoRoute Share Kit" https://claude.ai/artifact/9gNtWStSi5WYYEJpBbtMkV, copied to `docs/design/share_kit/` (11 boards plus README: trip card editor, 3 card layouts, ride / friend invite images, 2 link previews, share sheet, chat result, invite email). **Build every image and screen to match it**: fonts Barlow Condensed (titles) and Manrope, brand colours only, wordmark on a solid plate, red never used.
- Claude will fix screens that don't match the approved design during review (board rule).
- Hand back on `AGENT_BOARD.md` with `STATUS: READY_FOR_REVIEW`, the files, test results, the render timing on a 1 GB VM, and the sample emails.

## 11. Don'ts

- Don't touch SOS, emergency or safe-now texts.
- No prices in app share texts.
- No location in previews of live or guardian links.
- No speed on cards.
- Don't hard-code colours; use the brand guide and theme tokens.
- No commits or deploys unless the owner asks.
