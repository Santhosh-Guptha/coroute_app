# CoRoute redesign: shared brief for every designer

Repo (read-only, never modify): C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\.claude\worktrees\mobile-app-audit-optimize-01d5c8\coroute_app (Flutter app in lib/, gateway in gateway/src/). Research your area first (~10 min) so the design uses real features, real limits and real words.

## Goal
Owner: every screen drawn, every button that has multiple options shows those options (draw the open sheet/menu next to the screen on a wider 860x844 board when needed). Not boring: lively, attractive, bold hero areas, road/lane-mark motifs, amber stickers, big friendly numbers. Riding-language copy: playful rider slang on titles/headlines with a plain sub-line where needed (e.g. "Kick-start a ride", "Round up the pack", "Lone wolf ride", "Pack ride", "Fuel, chai, repeat", "Road cred", "Miles in the bank", "T-minus 2 h to wheels up"). Clubs/crews always appear as a CLUB STAMP: round rubber stamp, club picture (rounded square) inside, club name in caps around the ring (SVG textPath), slightly tilted, inked look; picked = full ink + amber check, not picked = faded dotted ring.

## Hard rules
- SAFETY TEXTS NEVER PLAYFUL, NEVER SHORTENED: SOS, crash detection, emergency texts, Medical ID, ride lock, lock-screen cockpit, consent and Google Play disclosure texts are copied WORD FOR WORD from the code, plain, fully visible. SOS stays "press and hold".
- No prices, money, coupons, buy/premium/upgrade words (Play policy).
- Sentence case for labels. Invented first names only, town-level places (Hyderabad, Gachibowli, Ananthagiri, Srisailam), no real phone numbers/e-mails, no medical details beyond a placeholder.

## File format (MUST follow exactly; files fail silently otherwise)
Write each board as its own file with the Write tool, one at a time, in:
C:\Users\santhosh\AppData\Local\Temp\claude\15c4abb815d1c77e\62f29ee0-dd17-42b9-93a1-bd3effe84e6c\scratchpad\redesign\project\
File names start with your page prefix (given in your task). Skeleton:
```html
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Short screen name</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Manrope:wght@400;500;600;700;800&amp;display=swap">
<style>
body{margin:0}
a{color:#2B7A8C}a:hover{color:#1F5F6E}
</style>
</helmet>
<div style="width: 390px; height: 844px; box-sizing: border-box; background: #F6F4F0; font-family: Manrope, system-ui, sans-serif; color: #1F2328; overflow: hidden">
 ... the screen ...
</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":390,"height":844}}'>
class Component extends DCLogic {
  renderVals() { return {}; }
}
</script>
</body>
</html>
```
Rules: keep the support.js line exactly (the canvas provides support.js; it is NOT missing); close every element, quote every attribute; root div fixed at the board's w×h and $preview equal to it; inline styles except body/a in helmet; flex/grid with gap; static mockups (no {{ }}); icons = inline stroke SVG aria-hidden="true", never emoji; real <button>, <a href="#">, <input>/<textarea> with <label>; aria-label on icon-only buttons; touch targets ≥44px (prefer 48); each file under ~14,000 characters; no images/URLs except the Google Fonts link; photos/maps = CSS gradients + SVG (map = soft grid, road path, pins). Sizes: phone 390×844 (taller like 390×1200 for a full scroll), options boards 860×844.

## Look (CoRoute tokens)
Light: background #F6F4F0, card #FFFFFF border #E4E9E8 radius 16, text #1F2328, secondary #4A5A58, divider #EEF2F1, input border #CBD5D3, primary teal #2B7A8C (white text), teal dark #1F5F6E, tint #E2EFF2, amber #D9822B, amber tint #FBEBD8 text #6B3A0E, success #2E7D4F, danger/SOS #B3261E. Dark: background #15181C, card #1C2026, border #2C323A, text #E7E3DC, secondary #AEB4B9, primary #5FB3C4 (text on it #0E2A30), amber #E9A55B. Font Manrope. Headers 56px with back button; bottom sheets white, radius 24 top, grab handle, backdrop rgba(15,20,24,0.55); chips radius 20, 40px tall. Bottom nav: Home · Explore · [Ride key: teal rounded rect, motorcycle icon] · Community · Chat; selected = teal + two short amber lane marks.

## Return (final message, concise)
A list: file name | title | w×h. Then up to 8 bullets "Notes for the owner": what is new vs today, new server/API fields needed, decisions for the owner, what is kept word for word.

## Owner update (applies to every page)
Make every screen more interesting, customizable, user friendly and smooth:
- CUSTOMIZABLE: where it makes sense, show a "Customise" / "Make it yours" option (reorder or hide sections, pick a card style, an accent colour, a club theme, a default view) and draw its sheet.
- SMOOTH: show the next step on every screen (one obvious primary action), undo snackbars instead of confirm dialogs for small things, skeleton/loading and empty states that lead somewhere, and success moments (a short celebration line, a stamp landing).
- REWARDS EVERYWHERE (no money, never cash, discounts or prizes with value: Play policy): "Road points" (RP) earned for riding safely, finishing rides, helping the pack, check-ins, inviting riders who join, club rides; levels ("Rookie → Road captain → Legend"), patches (badges as embroidered patches), awards (end-of-month titles like "Sweeper of the month"), streaks, club challenges and unlocks (new share-card templates, stamp inks, cockpit themes). On each screen add the small reward touches that fit: "+40 RP" chips, a patch progress line, a streak flame-free icon (use a road/odometer icon, no emoji), "Unlocked: Night ride card".
- Safety never earns or loses points in a way that discourages using SOS: "Using SOS or having a crash never lowers your score" stays true; never reward speed.
