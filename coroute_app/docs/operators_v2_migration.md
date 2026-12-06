# Operators v2 (v3.62): what happens to existing operator data

Switch: `operatorsV2` (Platform, default ON). It needs `operators` ON too. Decisions: `DECISIONS_community_operator_6dec.md`.

**No production write is made by this change.** There is no migration script. Every rule below is applied when the data is read.

## Operator types

| Type | Before | v3.62 with `operatorsV2` ON |
|---|---|---|
| `TOUR_OPERATOR` | Tour operator | The same. Can post public trips once approved and verified. |
| `RENTAL_FLEET` | Rental fleet | Shown as **Rental tours**. Can post public trips once approved and verified. |
| `RIDING_SCHOOL` | (new) | Riding school. Can post public trips once approved and verified. |
| `RIDING_CLUB` | Riding club | No new applications (the form offers the three types above). Rows that already exist are kept: the 3.56 console, roster, one-off rides and broadcasts still work. They can never post public trips (`PUBLIC_TYPES`); the console says so. Riding clubs host rides as a community in the app (agent A). |
| `CORPORATE_FLEET` | Corporate fleet | The same as riding clubs: kept, private only, no new applications. |

If `operatorsV2` is turned OFF, the apply form takes all five types again, as in 3.56.

## Other fields

- **Co-organisers** (`coOrganisers`): read as staff with the **Manager** role (`staffOf`). The list is not rewritten; a manager added in the new Team page goes into `staff`.
- **Verified** (`verified`): missing means not verified. Every operator approved before v3.62 starts as not verified, so none of its trips go public until an admin presses **Verify business** (admin > Operators > operator > Verification and reports).
- **One-off rides** made in the 3.56 console (`operator_rides` without `v2:true`) keep working as before and are shown under "One-off rides". Trips and departures are new documents (`operator_trips`, departures are `operator_rides` with `v2:true`).
- **Live map speed**: the console no longer shows a speed. Nothing stored changed.

## If the owner wants a real data change later

For example, moving riding-club rows into communities. That needs the owner's written OK (production data is read-only), a dry run on staging (vm4), and a script that only adds documents and never deletes the old rows.
