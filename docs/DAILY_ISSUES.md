# CoRoute Daily Log Issues & Audit Journal

This document records daily log inspection findings, errors, and system health status across all nodes (`vm1`, `vm2`, `vm3`).
Audited automatically every day at 12:00 PM (Asia/Kolkata).

---

## 2026-11-20 (Daily Audit)
* **Audited At**: `2026-11-20 15:19 IST`
* **Auditor**: Daily Automated Log Inspection
* **Nodes Inspected**: `vm1` (Live), `vm2` (Web), `vm3` (Standby)

### Node Health Status
| Node | Role | Gateway Version | Uptime | DB Status | Disk Available | Memory Available |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `vm1` | Live | `3.57.2` | 18h (~65,131s) | UP | 36 GB (21% used) | 512 MB |
| `vm2` | Web | `3.57.2` | 18h (~65,205s) | UP | 39 GB (19% used) | 492 MB |
| `vm3` | Standby | `3.57.2` | 18h (~65,067s) | UP | 90 GB (7% used) | 629 MB |

### Issues & Warnings Found (Last 24 Hours)
1. **`guest_riders` SODA Collection Missing (404)**:
   * **Severity**: Medium
   * **Component**: `convoys.js` / `guest_riders`
   * **Nodes**: `vm1`, `vm2`
   * **Log Pattern**: `[guest] end group failed: SODA POST /guest_riders?action=query&limit=500&offset=0 -> 404`
   * **Impact**: When ending a convoy group, cleanup query for guest riders fails because collection `guest_riders` is not present in SODA schema. Non-fatal to riders, but leaves log warnings.
   * **Recommended Action**: Ensure `guest_riders` collection is initialized in database migrations or handle missing collection gracefully without logging error.

2. **Upstream Geo / Weather Service Timeouts**:
   * **Severity**: Low / Info
   * **Component**: `geo.js` / External APIs
   * **Node**: `vm2`
   * **Log Pattern**:
     * `[geo] reverse failed The operation was aborted due to timeout` (2 occurrences on Nov 19)
     * `[geo] weather failed fetch failed` (1 occurrence on Nov 19)
   * **Impact**: Transient network delays to external geocoding / weather provider. Existing fallback handles safely.

3. **Invite Code Collision (ORA-00001)**:
   * **Severity**: Low / Handled
   * **Component**: `invite_codes`
   * **Node**: `vm2`
   * **Log Pattern**: `[api] SodaError: SODA POST /invite_codes -> 400 (SQL-00001 / ORA-00001)`
   * **Impact**: Handled by app retry mechanism on collision.

4. **Caddy Reverse Proxy 502s During Rollout**:
   * **Severity**: Info / Expected
   * **Node**: `vm1`, `vm2`
   * **Log Pattern**: `dial tcp 127.0.0.1:3000: connect: connection refused`
   * **Impact**: Isolated to 21:11–21:12 IST during planned gateway restart for rollout of build 10039 / Gateway v3.57.2. Zero 502s post-deployment.

---
