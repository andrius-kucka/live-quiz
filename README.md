# Live Quiz

A static, host-led multiplayer quiz for GitHub Pages and Supabase. Players join
with a six-digit room code and nickname. The host starts questions and advances
through a prewritten quiz. Results appear when everyone has answered or time
runs out. Correct answers receive up to
1,000 points based on the time the server receives the answer. Incorrect and
missed answers score zero.

Players can join until the quiz ends. A late arrival can answer the current
question if it is still open; earlier questions score zero. Once everyone
currently in the room has answered, the question closes, even if another
player has not joined yet. If a browser cannot
retain a player session, enable its site storage and retry before joining.

## Set up Supabase

1. Create a Supabase project and wait for it to be ready.
2. In Authentication > Sign In / Providers, enable **Anonymous Sign-Ins**.
   Consider configuring CAPTCHA and rate limits before sharing publicly.
3. Open the SQL Editor and run `supabase/setup.sql` once in this new project.
   The script creates the quiz tables, sample questions and server functions.
   For a project initialized with the original version of `setup.sql`, run
   `supabase/allow-late-joins.sql` and `supabase/automatic-results.sql` instead
   to update it. Projects that already allow late joins need only
   `supabase/automatic-results.sql`.
4. In the project's API settings, find the project URL and **publishable key**
   (or legacy **anon** key). Put them in `config.js`. These values are public.
   Never use or commit a secret key, `service_role` key, database password or
   access token. Anyone can see values shipped to GitHub Pages.
5. Serve this folder over HTTP locally, for example `python3 -m http.server 8000`,
   then visit `http://localhost:8000`. Open the host and players in separate
   browsers or private windows: tabs in the same browser share an identity.

## Publish

Push this repository to GitHub. Under Settings > Pages, choose **Deploy from a
branch**, select the `main` branch and `/ (root)`, and save. Use the site URL
to choose a host or participant link. The host can copy a game-specific
participant link from the room. Keep using the host browser and session to
control the game; the participant link does not grant host access.
The app polls the database every two seconds; it does not require Supabase
Realtime. Timeouts are processed on the next poll if nobody is connected.

The quiz questions are in `supabase/setup.sql`; the host cannot edit them in
the app yet. A host should keep their tab open. Refreshing that tab resumes
the room, but leaving it removes the local room reference. Rooms and anonymous
users are not automatically deleted, so monitor usage and add a cleanup
policy before sustained use. Anonymous access is subject to Supabase limits
and abuse risks; review its settings before making this public.
