create table public.boards (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) > 0),
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) > 0),
  status text not null default 'todo'
    check (status in ('todo', 'in_progress', 'in_review', 'done')),
  user_id uuid not null references auth.users(id) on delete cascade,
  board_id uuid not null references public.boards(id) on delete cascade,
  created_at timestamptz not null default now(),
  description text,
  priority text not null default 'normal'
    check (priority in ('low', 'normal', 'high')),
  due_date date,
  assignee_id uuid
);

create index tasks_user_board_created_idx
  on public.tasks (user_id, board_id, created_at);

alter table public.boards enable row level security;
alter table public.tasks enable row level security;

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.boards to authenticated;
grant select, insert, update, delete on public.tasks to authenticated;

create policy "Users can read their own boards"
  on public.boards for select to authenticated
  using (user_id = (select auth.uid()));

create policy "Users can create their own boards"
  on public.boards for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "Users can update their own boards"
  on public.boards for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "Users can delete their own boards"
  on public.boards for delete to authenticated
  using (user_id = (select auth.uid()));

create policy "Users can read their own tasks"
  on public.tasks for select to authenticated
  using (user_id = (select auth.uid()));

create policy "Users can create tasks on their own boards"
  on public.tasks for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.boards
      where boards.id = tasks.board_id
        and boards.user_id = (select auth.uid())
    )
  );

create policy "Users can update their own tasks"
  on public.tasks for update to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.boards
      where boards.id = tasks.board_id
        and boards.user_id = (select auth.uid())
    )
  );

create policy "Users can delete their own tasks"
  on public.tasks for delete to authenticated
  using (user_id = (select auth.uid()));
