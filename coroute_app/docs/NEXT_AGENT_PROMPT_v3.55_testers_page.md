# CoRoute: tester checklist page (gateway only, after 3.55.0+10035)

Paste everything inside the block into the release agent.

```
You are the release agent for CoRoute. Repo C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\coroute_app,
branch release/v3.55.0. HEAD is 0d251a8 (chore(release): 3.55.0+10035, deployed to both VMs). In the working tree,
uncommitted: a public tester checklist for the Play closed test (website /testers, web admin > Tester reports).
No app change and no version bump. Never commit or print secrets, real IPs, OCIDs, e-mails or key paths; never
commit _incoming/. Fix code, not tests (list any test you change and why).

The owner added a public tester checklist (docs/features_355/communities_chat_v360.md section 25). Files:
gateway/src/tester_reports.js gateway/src/routes.js gateway/src/route_policy.js gateway/src/pages.js
gateway/deploy/route_split.md gateway/public/testers.html gateway/public/assets/testers.css
gateway/public/assets/testers.js gateway/public/admin/tester_reports.js gateway/public/admin/index.html
gateway/test/tester_reports_364.test.js docs/features_355/communities_chat_v360.md
docs/NEXT_AGENT_PROMPT_v3.55_testers_page.md
1. git status: only these files. cd gateway && npm test -> all pass (report the count); node deploy/gen_caddy_routes.js
   --check -> clean (the new routes are WEB; the Caddyfile does not change).
2. Commit 34: feat(web): tester checklist page /testers and web admin Tester reports (no app change, no version bump).
3. deploy/release.sh vm2 then vm1 (gateway only). After deploy: https://<site>/testers loads on a phone (Chrome and
   Safari), the checklist shows 30 checks, a test report sent from your phone appears in web admin > Tester reports,
   then delete that test report there.
4. Report: the /testers link for the owner, test count, deploy result. The owner shares /testers with the closed
   testers; their reports fill section 5 items on real phones (map each report's checks to 5B-5L in your next report).
Also append the result to the section 5 report of 3.55.0+10035: which 5B-5L items the testers' reports now cover.
```
