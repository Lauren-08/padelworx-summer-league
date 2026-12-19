# Padelworx Summer League

Mobile-first Padelworx Summer League portal.

## Current build
- Single sign-in / create-profile screen for everyone.
- Supabase Auth email + password sign-in and registration.
- Server-side role assignment: allowlisted email addresses become Admin; all new users default to Player.
- Admin team manager supports bulk creation and shows two player places for each team.
- Either registered teammate can rename their team's unique name. Both teammates can see the two registered player names.
- Admins can also rename teams and see the full player roster.
- Available teams are hidden from the player selection list once both places are reserved.
- Admins can assign registered teams to Neon or Electric at any time before their first submitted match.
- Teams arrange their own matches. The app does not generate fixtures or schedule games.
- One player submits the actual match date and three full-set game scores; a player from the opposing team confirms or disputes the result.
- Only confirmed results count towards the live group leaderboards. Each group-stage team pairing can have one recorded match.
- Admins can review disputes and correct match dates/scores.
- Admin-only exports: full JSON backup (including results), team-roster CSV and match-results CSV.
- Overview contains the registration/management panels; Leaderboard, Results and Rules show only their own page content.

## Supabase setup
1. Complete the original setup in [supabase/setup.sql](supabase/setup.sql).
2. Run [002_team_names_and_backup.sql](supabase/migrations/002_team_names_and_backup.sql) in Supabase SQL Editor.\n3. Run [003_groups_results_leaderboard.sql](supabase/migrations/003_groups_results_leaderboard.sql) in Supabase SQL Editor.
4. Add the first administrator email to `public.admin_allowlist` privately in Supabase, before that user registers.
5. Configure the Padelworx website URL in Supabase Auth redirect settings.

## Backups
An administrator can sign in, open Overview → Team management → Data backups, and download:
- JSON backup: team records, groups, player memberships, all profile records/roles and match results (including pending/disputed status).\n- CSV team roster: one row per registered player, plus rows for teams with no player yet.\n- CSV match results: played date, teams, three set scores, status and dispute reason.

These exports contain personal information such as player names and email addresses. Store them somewhere private.

Exports contain personal information such as player names and email addresses. Keep them private. Downloaded backups are manual; there is no automatic scheduled backup or one-click restore.

## Security
- The browser contains only the Supabase publishable/anon key. Never put a `service_role` or secret key in GitHub or browser code.
- Database Row Level Security enforces permissions.
- Admin-only functions check the profile role server-side.
- Team rename checks that the caller is a team member or administrator.\n- Group assignment and result actions enforce administrator/team permissions inside database functions.\n- Team registration reserves one of two places atomically using a database function.\n- Run setup.sql and migrations 002 and 003 before using group allocation and results with the live league.

## League phases\nGroup-stage results are supported. The quarter-final, semi-final and final playoff workflow will be added as a separate phase before playoffs begin.\n\n## Free-tier note
Supabase's Free plan has usage limits and may pause inactive projects. Check the [Supabase pricing page](https://supabase.com/pricing) for current terms.
