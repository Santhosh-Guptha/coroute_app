# Share Kit design (Claude, 30 Nov 2026)

Reference for `docs/NEXT_AGENT_PROMPT_share_kit.md`. Live canvas: https://claude.ai/artifact/9gNtWStSi5WYYEJpBbtMkV
Screens are .dc.html source (need the canvas runtime to render; read them for layout, sizes, text and colours). In the files, `/_blob/f3c8...` = `assets/wordmark-dark.svg` (on ink/teal), `/_blob/2344...` = `assets/wordmark-light.svg` (on paper), `/_blob/32d5...` = `assets/icon.svg`. Use the real brand files from `docs/brand/` when building.

| Board | Size | What |
| --- | --- | --- |
| Main | 390x844 | trip card editor |
| CardPhoto | 540x960 = story 1080x1920 at 50% | photo full layout |
| CardStats | 540x960 | photo + stats layout |
| CardSketch | 540x540 = 1080x1080 | route sketch, no photo |
| InviteRide | 540x540 | ride invite image with code + QR |
| InviteFriend | 540x540 | friend invite (referral) |
| OgRide | 600x315 = 1200x630 | dynamic link preview for a ride |
| OgLive | 600x315 | generic live-link preview (no place, no name) |
| ShareSheet | 390x844 | share sheet before sending |
| ChatPreview | 390x844 | how it lands in a chat |
| EmailInvite | 600 wide | trip invite email |

Fonts: Barlow Condensed 700 (titles), Manrope (everything else). Colours: brand guide only (teal, visor, amber, ink, paper); red never used. Photos in the boards are illustrated placeholders for the rider's own photo. `[your-site]` and `[support email]` are placeholders: use the real configured site origin and support address.
