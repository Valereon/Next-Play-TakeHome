# Task Board

A plain HTML, CSS, and JavaScript Kanban board backed by Supabase. It supports
multiple private boards, guest sessions, task creation, and drag-and-drop
between Todo, In progress, In review, and Done.

## Supabase setup

1. Create a Supabase project and enable anonymous sign-ins in **Authentication
   > Providers > Anonymous**.
2. Run [`supabase-schema.sql`](./supabase-schema.sql) in the Supabase SQL Editor.
3. Ensure `.env.local` has `NEXT_PUBLIC_SUPABASE_URL` and
   `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, then run
   `.\configure-supabase.ps1`. This generates the ignored
   `supabase-config.js` used by the browser. The URL and publishable key are
   intended for browser use; never put a service-role or secret key in the
   frontend.
4. Serve this folder from a local web server and open `index.html`. The page
   creates a private "My Board" automatically the first time a guest session
   connects.

Tasks support a title, description, priority, due date, and an optional
assignee UUID. The provided schema stores `assignee_id` but does not include a
team-member directory, so the page accepts a member's UUID directly.
