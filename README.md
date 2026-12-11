# Task Board

A plain HTML, CSS, and JavaScript Kanban board backed by Supabase. It supports
username-scoped boards, guest sessions, task creation, per-board custom
columns, and drag-and-drop between columns.

## Supabase setup

1. Create a Supabase project and enable anonymous sign-ins in **Authentication
   > Providers > Anonymous**.
2. Run [`supabase-schema.sql`](./supabase-schema.sql) in the Supabase SQL Editor
   for a new database. For the existing task board, run the updated
   [`supabase-assignees-migration.sql`](./supabase-assignees-migration.sql)
   to migrate board ownership, task creators, and existing task statuses to
   usernames and board-specific columns. Existing
   boards are mapped to a username already associated with their old guest
   session, or to a generated `guest-...` username if there was none.
   Then run [`supabase-labels-migration.sql`](./supabase-labels-migration.sql)
   to add board labels to an existing installation. Fresh installations get
   labels from `supabase-schema.sql`. Run
   [`supabase-task-move-history-migration.sql`](./supabase-task-move-history-migration.sql)
   to record task movements on an existing installation.
3. Ensure `.env.local` has `NEXT_PUBLIC_SUPABASE_URL` and
   `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, then run
   `.\configure-supabase.ps1`. This generates the ignored
   `supabase-config.js` used by the browser. The URL and publishable key are
   intended for browser use; never put a service-role or secret key in the
   frontend.
4. Serve this folder from a local web server and open `index.html`. Type a
   username and submit it to open that user's boards; a new username gets a
   "My Board" automatically.

## Deploy to Vercel

1. Push the project to a GitHub repository and import it from **Vercel >
   Add New > Project**.
2. Keep the project root as the Root Directory, choose **Other** as the
   Framework Preset, set the Build Command to `npm run build`, and set the
   Output Directory to `dist`. Leave the Install Command at its default.
3. In the Vercel project settings, add `NEXT_PUBLIC_SUPABASE_URL` and
   `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` as environment variables for the
   deployments you will use, then deploy. The build creates
   `dist/supabase-config.js`; it does not put `.env.local` or a service-role
   key in the deployment.
4. In Supabase, verify anonymous sign-ins are enabled and set the Auth
   **Site URL** to your Vercel URL. Add that URL to allowed redirect URLs if
   you later use an auth flow that redirects.

The Supabase URL and publishable key are included in browser code by design;
never use a service-role or secret key here. This app's username-only board
access is not authentication: anyone who knows or guesses a username can
access that user's boards.

Tasks support a title, description, priority, and due date. The last typed
username is remembered in the browser. Usernames are globally matched
case-insensitively and trimmed, and are not listed in the page. New boards
start with Todo, In progress, In review, and Done; additional columns belong to
the selected board. Board, task, and column forms open in modal dialogs.
Click a task to open its details menu, including created date, priority, due
date, board-level labels, and its move history. Moves are listed newest first
with relative timestamps. Existing installations record moves from the time
the move-history migration is applied. Labels can be selected on multiple
tasks; the board filter shows tasks carrying all selected labels.

Username-only access is intentionally not secure authentication: anyone who
knows or guesses a username can open its boards, and can claim a new username.
Direct table access is revoked; RPC functions scope reads and writes to the
supplied username. For secure accounts and team collaboration, add real
authentication and a board-membership table based on `boards.owner_id`.
