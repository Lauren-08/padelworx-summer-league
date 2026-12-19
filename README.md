# Padelworx Summer League

Mobile-first Padelworx Summer League portal.

## Current build
- Single sign-in / create-profile screen for everyone.
- Supabase Auth email + password sign-in and registration.
- Server-side role assignment: allowlisted email addresses become Admin; all new users default to Player.
- Admin team manager supports bulk creation and shows the two player slots for each team.
- Players can select an available team. Each team has two places; the database transaction prevents overbooking, and a full team disappears from the available list.
- Group allocation is intentionally deferred. Teams will be allocated to Neon or Electric by an administrator closer to the league start.
- Leaderboard and Results tabs remain in place but show a setup message until groups/matches are ready.

## Required one-time setup
See [Supabase setup instructions](supabase/SETUP.md).

1. Create a free Supabase project.
2. Run `supabase/setup.sql` in Supabase SQL Editor.
3. Add the first administrator's email to `public.admin_allowlist` privately in the Supabase SQL Editor, before that person registers. Do not place the email in this public repository.
4. Configure Supabase Auth Site URL and redirect URL as `https://lauren-08.github.io/padelworx-summer-league/`.
5. Copy the project URL and public publishable/anon key into `supabase-config.js`.

## Security
- The browser contains only the Supabase publishable/anon key. This key is not a secret; Postgres Row Level Security protects the data.
- Never place a Supabase `service_role` or secret key in GitHub or browser code.
- Admin access is checked against the database role, not user-editable signup fields or client-side flags.
- Direct team registration is blocked. Players must use the `join_team` database function, which locks the team row and atomically assigns a free slot.
- Only admins can read full player rosters or add/remove teams.
- Do not use real player accounts until the Supabase project is connected and the setup SQL has completed successfully.

## Free-tier note
Supabase currently offers a $0 Free plan, subject to usage limits and inactivity pausing. Confirm current terms on the [Supabase pricing page](https://supabase.com/pricing).
