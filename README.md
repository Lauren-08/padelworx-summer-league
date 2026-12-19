# Padelworx Summer League

Mobile-first progressive web app prototype for the Padelworx Summer League.

## Preview
GitHub Pages can publish this repository as a public test URL.

## Current prototype
- Branded mobile-friendly navigation: Overview, Fixtures, Results and Rules.
- Two groups: Neon and Electric.
- Sample group standings, confirmed results and pending validation.
- Demo match-result form with played date, opponent selection and three set scores.
- Local approve/dispute interaction to test the basic flow.
- Demo data is saved in browser localStorage only.

## Important limitations
This is a front-end prototype, **not production-ready**. It has no secure email authentication, no server-side admin/player permission checks, no shared database, no cross-device score approval and no automated backups. Never enter real player details or match results into this demo.

## Planned production architecture
- GitHub Pages for static hosting.
- Supabase Auth and Postgres for secure login and league data.
- Server-side authorization / row-level security. New accounts default to Player.
- Allowlisted admin role assignment; first admin: Lauren's approved admin email (configured securely during backend setup, not in client code).
- Audit events and scheduled/exportable backups.


## GitHub Pages publishing
The site is published from the `main` branch root (`/`). After enabling Pages, GitHub may take several minutes to make the first deployment available. Check the repository's Actions tab for the `pages build and deployment` run.
