# Padelworx Summer League

Mobile-first progressive web app prototype for the Padelworx Summer League.

## Current prototype
- Branded mobile navigation: Overview, Leaderboard, Results and Rules.
- Two separate group leaderboards: Neon and Electric.
- 33 placeholder teams for layout testing (17 Neon and 16 Electric). Replace these with the actual team names and admin-approved group allocations before the league goes live.
- Points are calculated from confirmed three-set results:
  - 3–0 win = 4 points; 0–3 loss = 1 point.
  - 2–1 win = 3 points; 1–2 loss = 2 points.
- Leaderboard columns include played, wins, losses, sets for, sets against, set difference and points.
- Rankings sort by points, then set difference, then wins, then team name.
- Result submission includes opponent selection, actual played date and three set scores.
- Sample approve/dispute interaction for local interface testing.
- Demo data is saved only in the current browser's localStorage.

## Publishing
GitHub Pages is configured to publish from the `main` branch root. The expected public test address is:
https://lauren-08.github.io/padelworx-summer-league/

## Important limitations
This is a front-end prototype, **not production-ready**. It has no secure email authentication, no server-side admin/player permission checks, no shared database, no cross-device score approval and no automated backups. The 33 team names and 17/16 split are placeholders. Do not enter real player details or match results yet.

## Planned production architecture
- GitHub Pages for static hosting.
- Supabase Auth and Postgres for secure login and league data.
- Server-side authorization / row-level security; new accounts default to Player.
- Admin role allowlist, with admin users assigned explicitly.
- Audit events and scheduled/exportable backups.
