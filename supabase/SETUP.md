# Connect Supabase to Padelworx

This is a one-time setup. The Padelworx GitHub repository stays public; only the browser-safe Supabase project URL and publishable/anon key go into the front-end configuration.

## 1. Create the Supabase project
Create a project on Supabase and choose the Free plan. Save the database password somewhere private. It is not used in the website.

## 2. Create the database tables and secure functions
1. Open the Supabase project.
2. Open **SQL Editor**.
3. Open `supabase/setup.sql` in this repository and copy the complete file.
4. Paste it into a new Supabase SQL query and run it.
5. Confirm it completes successfully.

The SQL creates profiles, an administrator allowlist, teams and two-slot team membership, plus the secure functions used by the website. It deliberately does not assign any team to Neon or Electric.

After the original setup has completed, run the follow-on migrations in order in SQL Editor:
- `supabase/migrations/002_team_names_and_backup.sql` enables teammate-visible player names, team renaming and the first admin backup export.
- `supabase/migrations/003_groups_results_leaderboard.sql` adds Neon/Electric allocation, self-arranged match result submission, opposing-team confirmation/disputes, live group leaderboards and backups that include match results.
- `supabase/migrations/004_player_team_directory.sql` adds the signed-in player directory showing registered team names, player names and group allocations without exposing email addresses.
- `supabase/migrations/005_admin_match_centre.sql` adds secure admin-only match result entry between two allocated teams in the same group. Admin-entered results wait for opposing-team confirmation; admins can also confirm and publish results from Match Centre.
Do not skip a migration.

## 3. Approve the first administrator privately
In Supabase **SQL Editor**, run this separate statement, replacing the placeholder with the approved administrator's email address:

```sql
insert into public.admin_allowlist(email)
values (lower('YOUR-ADMIN-EMAIL'))
on conflict (email) do nothing;
```

Do this in Supabase, not in GitHub. The address must be allowlisted before the first admin account is registered. When that person signs up with the same email address and confirms it, their profile is created with the Admin role. Everyone else defaults to Player.

## 4. Configure email login and redirects
In Supabase, open **Authentication → URL Configuration**:
- Site URL: `https://lauren-08.github.io/padelworx-summer-league/`
- Add that same URL to the Redirect URLs list.

Open **Authentication → Sign In / Providers** (the exact menu label may vary) and make sure Email is enabled. Keep email confirmation enabled so new accounts verify their email before signing in.

## 5. Connect the website
In Supabase, open **Project Settings → API** (or **API Keys**):
- Copy the Project URL.
- Copy the browser-safe **Publishable key** (or legacy **anon** key).

Edit `supabase-config.js` in this GitHub repository and replace:
- `https://YOUR-PROJECT-REF.supabase.co`
- `YOUR_SUPABASE_PUBLISHABLE_OR_ANON_KEY`

The publishable/anon key is designed for browser use when RLS is correctly configured. **Never copy a service_role key or a secret key into this file.**

Commit the file. GitHub Pages will automatically publish the change.

## 6. Test the admin flow
1. Open the published Padelworx URL.
2. Choose Create profile and register using the approved administrator email.
3. Confirm the email from the inbox.
4. Return to Padelworx and sign in.
5. The header should show ADMIN, and Team management should appear.
6. Add a few sample team names, one per line.

## 7. Test player registration
1. Open a private/incognito browser window.
2. Create a test player profile using a different email address.
3. Confirm the email and sign in.
4. Select an open team.
5. In a second private browser/session, create a second player profile and select that same team. The first place is reserved, so it remains available with one place left.
6. Once the second player joins, the team disappears from available teams. A third test player should not be able to join it, even by submitting a stale selection.

## Registration rules
- One profile can belong to only one team.
- Each team has exactly two player places.
- Both players select the same team name independently.
- The database enforces the two-person limit atomically, including simultaneous selections.
- A team with one player stays in the available list for the teammate.
- A team with two players is removed from the available list.
- Only an administrator can add or remove empty teams.
- A registered member can rename their own team; administrators can rename any team.
- Either teammate can see the two player names on their own team.
- Administrators can download a private JSON backup and CSV roster from Overview → Team management → Data backups.
- The current export includes profiles, teams and memberships. Match scores will be added after the results database is implemented.
- Neon/Electric group allocation will be added later.
