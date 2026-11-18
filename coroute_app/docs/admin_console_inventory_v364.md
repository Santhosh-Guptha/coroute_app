# Web admin console: inventory and v3.64 layout

Goal (owner request): easier to follow, minimal, every control kept, no duplicates.

How it works now:
- The menu has **17 entries in 6 groups** instead of 41. Pages that belong together are **tabs** inside one entry (`CR.HUBS` in `gateway/public/admin/admin.js`).
- Every page keeps its own address (`#/hazards`, `#/retention`, `#/settings/sms` …), so bookmarks, links from e-mails and the Command center keep working. No redirect is needed. The 3.57/3.63 redirects (`MOVED`) still apply.
- Each page has one line of help: its own sub-title, or the tab's help line when the page has none.
- The command palette (Ctrl/Cmd K) lists every tab by name, so nothing is harder to find.
- No server, auth, CSP or API change.

## Menu: before → after

| Control / page (address) | Before (menu) | After (menu → tab) |
|---|---|---|
| Command center `#/command` | top | Overview → Command center |
| Business summary `#/business` | Business → Business summary | Overview → Business reports → Summary |
| Trends `#/overview` | Business → Trends | Business reports → Trends |
| Retention `#/retention` | Business | Business reports → Retention |
| Conversion `#/conversion` | Business | Business reports → Conversion |
| At risk `#/atrisk` | Business | Business reports → At risk |
| Best send time `#/sendtimes` | Business | Business reports → Best send time |
| Review list `#/review` | Business | Business reports → Review list |
| Riders `#/riders` (+ rider detail) | top | Riders & safety → Riders |
| Insights `#/insights` | Road & safety intelligence | Riders & safety → Road intelligence → Summary |
| Hazard map `#/hazards` | Road & safety intelligence | Road intelligence → Hazards |
| Crash brain `#/crashbrain` | Road & safety intelligence | Road intelligence → Crash detection |
| Rider stops `#/riderstops` | Road & safety intelligence | Road intelligence → Rider stops |
| Road quality `#/roadquality` | Road & safety intelligence | Road intelligence → Road quality |
| Twisty roads `#/twisty` | Road & safety intelligence | Road intelligence → Twisty roads |
| Dangerous times `#/dangertimes` | Road & safety intelligence | Road intelligence → Dangerous times |
| Data & privacy `#/dataprivacy` | Road & safety intelligence | Road intelligence → Data & privacy |
| Ratings & feedback `#/engagement` (own sub-tabs kept) | Website & community | Riders & safety → Feedback → Ratings & feedback |
| Tester reports `#/testers` | Website & community | Feedback → Tester reports |
| Place reviews to check `#/placereviews` (new, v3.64 round r31) | (not in the web console; API only) | Feedback → Place reviews: reviews held by the word check or reported by riders, with Publish / Hide (audited as MODERATION) |
| Plans & pricing + access mode `#/plans` | Plans & coupons | Plans & money → Plans → Plans & access |
| Pricing model `#/pricingmodel` | Configuration | Plans → Pricing model |
| Features by plan `#/planfeatures` | Plans & coupons | Plans → Features by plan |
| Coupons `#/coupons` | Plans & coupons | Plans & money → Coupons |
| Payments `#/payments` | Plans & coupons | Plans & money → Payments → Payments |
| Revenue `#/revenue` | Plans & coupons | Payments → Revenue |
| E-mail `#/email` (+ its own tabs) | Messages | Messages → E-mail |
| Push notifications `#/push` | Messages | Messages → Push notifications |
| Marketing studio `#/marketing` | Website & community | Messages → Marketing studio |
| Board `#/board` | Website & community | Website & community → Board |
| Explore `#/explore` | Website & community | Website & community → Explore |
| Operators `#/operators` | Website & community | Website & community → Operators |
| Settings overview `#/config` | Configuration → Settings | System → Settings → All settings |
| Feature switches `#/features` | Configuration | Settings → Feature switches |
| Phone sign-in `#/phonesignin` | Configuration | Settings → Phone sign-in |
| App update `#/appupdate` | Configuration | Settings → App update |
| Message words `#/settings/templates` | only via Settings cards | Settings → Message words |
| SOS SMS `#/settings/sms` | only via Settings cards | Settings → SOS SMS |
| Weekly summary `#/settings/summary` | only via Settings cards | Settings → Weekly summary |
| Servers `#/servers` | Admin | System → Servers & audit → Servers |
| Audit log `#/audit` | Admin | Servers & audit → Audit log |
| My account (2-step on/off) `#/myaccount` | Configuration | System → My account |

## Duplicates removed
- **Access mode** had two cards on the Settings overview ("Access mode" and "Plans and pricing", both opening `#/plans`). Now one card: "Plans and access mode", showing the current mode.
- **Settings sub-pages** (Message words, SOS SMS, Weekly summary) had a second row of tabs inside the page as well as the cards; now only the Settings tabs.
- **Configuration** items (Feature switches, Phone sign-in, App update, Pricing model) were both menu entries and Settings cards; now they are tabs of Settings / Plans, and the "All settings" cards are an index that links to them (with the current value).
- The duplicate "Configuration / Settings" eyebrow + title inside Settings: the tab group name is shown once.

Shortcuts that stay on purpose (links, not copies of a control): Command center quick actions and status pills, the Settings overview cards, the command palette.

## Not changed
- Every control on every page, the server API, admin sign-in and 2-step, the 30-minute idle sign-out, CSP, the `/tiles/` map proxy.
- Safety switches stay locked on in Feature switches.

Screenshots for approval: `admin_console_v364/before_*.png` and `after_*.png` (test data only).
