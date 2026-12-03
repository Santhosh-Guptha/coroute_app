# CoRoute website preview, v3.62

A static copy of the redesigned public website for v3.62, kept here for the owner's review.
It is a preview only: nothing in this folder is deployed, and the live site is unchanged until the owner approves.

It is the same set of 240 files that was published as preview version 6 (3 Dec 2026): the hub page, ten site pages,
`preview-stub.js`, and the assets and fonts those pages use. Each file was checked against the published copy by size
and sha256.

## What is in it

| File | What it is |
|---|---|
| `index.html` | The hub: what changed on each page and the open decisions. Start here. |
| `home.html` | The site's home page (the real site serves it at `/`). |
| `features.html`, `clubs.html`, `leaderboard.html`, `rewards.html`, `how-it-works.html`, `safety.html`, `about.html`, `get.html`, `guide.html` | The other pages. |
| `preview-stub.js` | Preview only. Answers `/api/...` calls with sample data so the pages look filled in offline. Not part of the site. |
| `assets/`, `fonts/`, icons | Copies of what the pages reference in `gateway/public`. |

Numbers, rider names, clubs and the leaderboard are made-up sample data.
Links to pages that are not in the preview go to the placeholder address `https://coroute.example`.

## How to open it

Open it through a local static server, not by double-clicking a file (the pages load scripts and data that browsers
block on `file://`). From this folder, run one of:

```
python -m http.server 8080
```

```
npx serve
```

Then open `http://localhost:8080/` (or the address `npx serve` prints).

## How to rebuild it

The pages are built from `coroute_app/gateway/public` by `gateway/scripts/build_site_preview.js`.
Change the site there, never in this folder, then rebuild from `coroute_app/gateway`:

```
node scripts/build_site_preview.js ../docs/website_preview_v362
```

The script overwrites the pages, `preview-stub.js`, assets and fonts in place. It does not touch the hub
(`index.html`) or this README, so update the hub's notes by hand when a page changes. It does not delete files, so
remove any asset the pages no longer use yourself.

Run the website tests after a change, from `coroute_app/gateway`:

```
node --test test/website*.test.js
```

## Open owner decisions

1. **"Plans" link on the rewards pages.** The site header shows "Plans" on every page, including Rewards. Keep it, or
   hide it on the rewards pages?
2. **"Coming soon" point rows.** Help a rider (+60), invite a rider (+70) and kudos (+5) have no caller in the app yet.
   Keep them listed as "Coming soon", or take them off until they work?
3. **Rescue picture on the safety page.** The rescue section now shows the Calm Alerts screen, because no v3.62 board
   draws the finder itself. Fine, or should a finder board be drawn?

## Not checked

The preview was checked in headless Edge at 1280, 390 and 360 wide, in light and dark, and with reduced motion.
It has not been checked on a real phone, or in Safari or Firefox.
