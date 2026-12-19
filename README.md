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
- Group allocation is deferred. Teams will be assigned to Neon or Electric by an administrator closer to league start.
- Admin-only exports: full JSON backup and team-roster CSV.
- Overview contains the registration/management panels; Leaderboard, Results and Rules show only their own page content.

## Supabase setup
1. Complete the original setup in [supabase/setup.sql](supabase/setup.sql).
2. Run the follow-on migration [002_team_names_and_backup.sql](supabase/migrations/002_team_names_and_backup.sql) in Supabase SQL Editor.
3. Add the first administrator email to `public.admin_allowlist` privately in Supabase, before that user registers.
4. Configure the Padelworx website URL in Supabase Auth redirect settings.

## Backups
An administrator can sign in, open Overview → Team management → Data backups, and download:
- JSON backup: team records, player memberships and all profile records/roles.
- CSV team roster: one row per registered player, plus rows for teams with no player yet.

These exports contain personal information such as player names and email addresses. Store them somewhere private.

**Match scores are not yet stored in the Supabase database**, so the current backup cannot include scores. Extend the export function when the match/results database tables are implemented.

## Security
- The browser contains only the Supabase publishable/anon key. Never put a `service_role` or secret key in GitHub or browser code.
- Database Row Level Security enforces permissions.
- Admin-only functions check the profile role server-side.
- Team rename checks that the caller is a team member or administrator.
- Team registration reserves one of two places atomically using a database function.
- Do not use real player accounts until both SQL scripts have completed successfully.

## Free-tier note
Supabase's Free plan has usage limits and may pause inactive projects. Check the [Supabase pricing page](https://supabase.com/pricing) for current terms.
