# Padelworx Summer League 2027

Mobile-first Padelworx Summer League 2027 portal.

## Current build
- Single sign-in / create-profile screen for everyone.
- Supabase Auth email + password sign-in and registration.
- Server-side role assignment: allowlisted email addresses become Admin; all new users default to Player.
- Admin team manager supports bulk creation and shows two player places for each team.
- Either registered teammate can rename their team's unique name. Both teammates can see the two registered player names.
- Team registration uses one temporary admin-created placeholder per pair. The first player joins and renames it to the pair's chosen team name; they can then generate a private, single-use partner invitation link that expires after seven days. The partner opens the link, creates a profile or signs in, confirms acceptance, and is assigned to the same team automatically.
- Admins can also rename teams and see the full player roster.
- Admins can manually assign registered players who have not selected a team and move players between teams to correct duplicate registrations. Each team remains limited to two players; moves are blocked once either affected team has a recorded match result.
- The player-facing Overview includes a directory of teams with at least one registered player, showing player names and Neon/Electric allocation when set. It does not expose email addresses.
- Available teams are hidden from the player selection list once both places are reserved.
- Admins can assign registered teams to Neon or Electric at any time before their first submitted match.
- Teams arrange their own matches. The app does not generate fixtures or schedule games.
- One player submits the actual match date and three full-set game scores; a player from the opposing team confirms or disputes the result.
- Admins can also record results on behalf of either team from Match Centre; admin-entered results remain pending for opposing-team confirmation unless the administrator confirms and publishes them.
- Match Centre separates results awaiting confirmation/dispute from confirmed match history. Admins can confirm pending or disputed results and correct match dates/scores.
- Only confirmed results count towards the group leaderboards. Each group-stage team pairing can have one recorded match.
- Admin-only exports: full JSON backup (including results), team-roster CSV and match-results CSV.
- The Playoffs tab explains the two-bracket knockout format: 16-team Main Championship (top 8 per group) and 18-team Backdraw/Plate (two preliminary play-in matches, then a 16-team bracket).
- The Playoffs page is currently a format preview. Official bracket generation, playoff score entry and automatic advancement are a later implementation phase.
- Overview contains the registration/management panels; Leaderboard, Match Centre, Playoffs and Rules show only their own page content.

## Supabase setup
1. Complete the original setup in [supabase/setup.sql](supabase/setup.sql).
2. Run [002_team_names_and_backup.sql](supabase/migrations/002_team_names_and_backup.sql) in Supabase SQL Editor.
3. Run [003_groups_results_leaderboard.sql](supabase/migrations/003_groups_results_leaderboard.sql) in Supabase SQL Editor.
4. Run [004_player_team_directory.sql](supabase/migrations/004_player_team_directory.sql) in Supabase SQL Editor to enable the player-facing team directory.
5. Run [005_admin_match_centre.sql](supabase/migrations/005_admin_match_centre.sql) in Supabase SQL Editor to enable secure administrator match-result entry.
6. Run [006_admin_player_team_allocation.sql](supabase/migrations/006_admin_player_team_allocation.sql) in Supabase SQL Editor to let administrators assign unallocated players or move players between teams. Transfers are blocked when either affected team already has a recorded match result.
7. Run [007_partner_invites.sql](supabase/migrations/007_partner_invites.sql) in Supabase SQL Editor to enable private, single-use partner invitations.
8. Add the first administrator email to `public.admin_allowlist` privately in Supabase, before that user registers.
9. Configure the Cloudflare production URL in Supabase Auth redirect settings.

## Backups
An administrator can sign in, open Overview → Team management → Data backups, and download:
- JSON backup: team records, groups, player memberships, all profile records/roles and match results, including pending/disputed status.
- CSV team roster: one row per registered player, plus rows for teams with no player yet.
- CSV match results: played date, teams, three set scores, status and dispute reason.

Exports contain personal information such as player names and email addresses. Keep them private. Downloads are manual; there is no automatic scheduled backup or one-click restore.

## Security
- The browser contains only the Supabase publishable/anon key. Never put a `service_role` or secret key in GitHub or browser code.
- Database Row Level Security and server-side function checks enforce permissions.
- Team rename checks that the caller is a team member or administrator.
- Group assignment and result actions enforce administrator/team permissions inside database functions.
- Team registration reserves one of two places atomically using a database function.
- Manual player assignment and transfers are performed by a server-side administrator-only function. It enforces the two-player limit and protects teams with recorded match history.
- Partner invitation tokens are single-use, expire after seven days, are stored in a private table, and are redeemed through an authenticated database function. Full teams have outstanding invitations revoked.
- Run setup.sql and migrations 002 and 003 before using group allocation and player result submission with the live league. Run migration 004 to enable the player-facing team directory and migration 005 to enable administrator match entry.

## League phases
Group-stage results are supported. The quarter-final, semi-final and final playoff workflow will be added as a separate phase before playoffs begin.

## Free-tier note
Supabase's Free plan has usage limits and may pause inactive projects. Check the [Supabase pricing page](https://supabase.com/pricing) for current terms.
