create table if not exists public.profiles (
  id uuid primary key default gen_random_uuid(),
  username text not null check (length(trim(username)) between 1 and 100),
  normalized_username text generated always as (lower(trim(username))) stored,
  created_at timestamptz not null default now(),
  unique (normalized_username)
);

do $$
begin
  if to_regclass('public.team_members') is not null then
    execute $migration$
      insert into public.profiles (username)
      select distinct on (lower(trim(team_members.name))) trim(team_members.name)
      from public.team_members
      where true
      order by lower(trim(team_members.name)), team_members.created_at, team_members.id
      on conflict (normalized_username) do nothing
    $migration$;
  end if;
end;
$$;

alter table public.boards
  add column if not exists owner_id uuid;
alter table public.tasks
  add column if not exists created_by uuid;

do $$
declare
  v_created_by_constraint text;
begin
  if to_regclass('public.team_members') is not null then
    select constraints.conname into v_created_by_constraint
    from pg_constraint as constraints
    where constraints.conrelid = 'public.tasks'::regclass
      and constraints.contype = 'f'
      and constraints.confrelid = 'public.team_members'::regclass
      and pg_get_constraintdef(constraints.oid) like '%created_by%';

    if v_created_by_constraint is not null then
      execute format(
        'alter table public.tasks drop constraint %I',
        v_created_by_constraint
      );
      execute $migration$
        update public.tasks
        set created_by = profiles.id
        from public.team_members
        join public.profiles
          on profiles.normalized_username = lower(trim(team_members.name))
        where public.tasks.created_by = team_members.id
      $migration$;
    end if;

    execute $migration$
      insert into public.profiles (username)
      select distinct 'guest-' || replace(boards.user_id::text, '-', '')
      from public.boards
      where not exists (
        select 1 from public.team_members
        where team_members.user_id = boards.user_id
      )
      on conflict (normalized_username) do nothing
    $migration$;

    execute $migration$
      update public.boards
      set owner_id = (
        select profiles.id
        from public.team_members
        join public.profiles
          on profiles.normalized_username = lower(trim(team_members.name))
        where team_members.user_id = boards.user_id
        order by team_members.created_at, team_members.id
        limit 1
      )
      where owner_id is null
        and exists (
          select 1 from public.team_members
          where team_members.user_id = boards.user_id
        )
    $migration$;
  else
    insert into public.profiles (username)
    select distinct 'guest-' || replace(boards.user_id::text, '-', '')
    from public.boards
    where true
    on conflict (normalized_username) do nothing;
  end if;
end;
$$;

update public.boards
set owner_id = profiles.id
from public.profiles
where public.boards.owner_id is null
  and profiles.normalized_username =
    'guest-' || replace(public.boards.user_id::text, '-', '');

update public.tasks
set created_by = public.boards.owner_id
from public.boards
where public.tasks.board_id = public.boards.id
  and public.tasks.created_by is null;

create table if not exists public.board_columns (
  id uuid primary key default gen_random_uuid(),
  board_id uuid not null references public.boards(id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 100),
  position integer not null check (position > 0),
  status_key text check (status_key in ('todo', 'in_progress', 'in_review', 'done')),
  created_at timestamptz not null default now(),
  unique (board_id, id),
  unique (board_id, position),
  unique (board_id, status_key)
);

create unique index if not exists board_columns_title_unique
  on public.board_columns (board_id, lower(trim(title)));

insert into public.board_columns (board_id, title, position, status_key)
select boards.id, defaults.title, defaults.position, defaults.status_key
from public.boards
cross join (
  values
    ('Todo', 1, 'todo'),
    ('In progress', 2, 'in_progress'),
    ('In review', 3, 'in_review'),
    ('Done', 4, 'done')
) as defaults(title, position, status_key)
where true
on conflict (board_id, status_key) do nothing;

alter table public.tasks
  add column if not exists column_id uuid;

do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tasks'
      and column_name = 'status'
  ) then
    execute $migration$
      update public.tasks
      set column_id = board_columns.id
      from public.board_columns
      where public.tasks.column_id is null
        and public.board_columns.board_id = public.tasks.board_id
        and public.board_columns.status_key = public.tasks.status
    $migration$;
  end if;
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.tasks'::regclass
      and conname = 'tasks_board_column_id_fkey'
  ) then
    alter table public.tasks
      add constraint tasks_board_column_id_fkey
      foreign key (board_id, column_id)
      references public.board_columns(board_id, id) on delete cascade;
  end if;
end;
$$;

alter table public.tasks alter column column_id set not null;
alter table public.tasks drop column if exists status;

do $$
declare
  v_constraint record;
begin
  for v_constraint in
    select constraints.conname, constraints.conrelid::regclass as table_name
    from pg_constraint as constraints
    where constraints.contype = 'f'
      and constraints.confrelid = 'auth.users'::regclass
      and constraints.conrelid in ('public.boards'::regclass, 'public.tasks'::regclass)
  loop
    execute format(
      'alter table %s drop constraint %I',
      v_constraint.table_name,
      v_constraint.conname
    );
  end loop;
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.boards'::regclass
      and conname = 'boards_owner_id_profiles_fkey'
  ) then
    alter table public.boards
      add constraint boards_owner_id_profiles_fkey
      foreign key (owner_id) references public.profiles(id) on delete cascade;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.tasks'::regclass
      and conname = 'tasks_created_by_profiles_fkey'
  ) then
    alter table public.tasks
      add constraint tasks_created_by_profiles_fkey
      foreign key (created_by) references public.profiles(id) on delete cascade;
  end if;
end;
$$;

alter table public.boards alter column owner_id set not null;
alter table public.tasks alter column created_by set not null;
alter table public.board_columns enable row level security;
alter table public.profiles enable row level security;
alter table public.boards enable row level security;
alter table public.tasks enable row level security;

create index if not exists boards_owner_created_idx
  on public.boards (owner_id, created_at);
create index if not exists tasks_board_column_created_idx
  on public.tasks (board_id, column_id, created_at);

drop policy if exists "Users can read their own boards" on public.boards;
drop policy if exists "Users can create their own boards" on public.boards;
drop policy if exists "Users can update their own boards" on public.boards;
drop policy if exists "Users can delete their own boards" on public.boards;
drop policy if exists "Users can read their own tasks" on public.tasks;
drop policy if exists "Users can create tasks on their own boards" on public.tasks;
drop policy if exists "Users can update their own tasks" on public.tasks;
drop policy if exists "Users can delete their own tasks" on public.tasks;

revoke all on public.profiles, public.boards, public.board_columns, public.tasks
  from anon, authenticated;
grant usage on schema public to authenticated;

do $$
begin
  if to_regclass('public.team_members') is not null then
    execute 'revoke all on public.team_members from anon, authenticated';
  end if;
  if to_regprocedure('public.get_or_create_team_member(text)') is not null then
    execute 'revoke all on function public.get_or_create_team_member(text) from public, anon, authenticated';
  end if;
end;
$$;

drop function if exists public.list_user_tasks(text, uuid);
drop function if exists public.move_user_task(text, uuid, text);

create or replace function public.get_or_create_profile(p_username text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_username text := trim(p_username);
  v_profile_id uuid;
begin
  if v_username is null or char_length(v_username) < 1 or char_length(v_username) > 100 then
    raise exception 'Username must be between 1 and 100 characters';
  end if;

  insert into public.profiles (username)
  values (v_username)
  on conflict (normalized_username) do nothing
  returning id into v_profile_id;

  if v_profile_id is null then
    select profiles.id into v_profile_id
    from public.profiles
    where profiles.normalized_username = lower(v_username);
  end if;

  return v_profile_id;
end;
$$;

create or replace function public.list_user_boards(p_username text)
returns table (id uuid, title text, created_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    return;
  end if;

  return query
  select boards.id, boards.title, boards.created_at
  from public.boards
  where boards.owner_id = v_owner_id
  order by boards.created_at;
end;
$$;

create or replace function public.create_user_board(p_username text, p_title text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
  v_board_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    raise exception 'Username not found';
  end if;
  if trim(p_title) is null or trim(p_title) = '' then
    raise exception 'Board name is required';
  end if;

  insert into public.boards (title, owner_id, user_id)
  values (trim(p_title), v_owner_id, auth.uid())
  returning id into v_board_id;

  insert into public.board_columns (board_id, title, position, status_key)
  values
    (v_board_id, 'Todo', 1, 'todo'),
    (v_board_id, 'In progress', 2, 'in_progress'),
    (v_board_id, 'In review', 3, 'in_review'),
    (v_board_id, 'Done', 4, 'done');

  return v_board_id;
end;
$$;

create or replace function public.list_user_columns(p_username text, p_board_id uuid)
returns table (id uuid, title text, "position" integer, status_key text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    return;
  end if;

  return query
  select board_columns.id, board_columns.title, board_columns.position,
         board_columns.status_key
  from public.board_columns
  join public.boards on boards.id = board_columns.board_id
  where board_columns.board_id = p_board_id
    and boards.owner_id = v_owner_id
  order by board_columns.position;
end;
$$;

create or replace function public.create_user_column(
  p_username text,
  p_board_id uuid,
  p_title text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
  v_position integer;
  v_column_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    raise exception 'Username not found';
  end if;
  if trim(p_title) is null or char_length(trim(p_title)) < 1
     or char_length(trim(p_title)) > 100 then
    raise exception 'Column name must be between 1 and 100 characters';
  end if;
  if not exists (
    select 1 from public.boards
    where boards.id = p_board_id and boards.owner_id = v_owner_id
  ) then
    raise exception 'Board not found for username';
  end if;

  select coalesce(max(board_columns.position), 0) + 1 into v_position
  from public.board_columns
  where board_columns.board_id = p_board_id;

  insert into public.board_columns (board_id, title, position)
  values (p_board_id, trim(p_title), v_position)
  returning id into v_column_id;

  return v_column_id;
end;
$$;

create or replace function public.list_user_tasks(p_username text, p_board_id uuid)
returns table (
  id uuid,
  title text,
  description text,
  column_id uuid,
  priority text,
  due_date date,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    return;
  end if;

  return query
  select tasks.id, tasks.title, tasks.description, tasks.column_id,
         tasks.priority, tasks.due_date, tasks.created_at
  from public.tasks
  join public.boards on boards.id = tasks.board_id
  where boards.id = p_board_id
    and boards.owner_id = v_owner_id
    and tasks.created_by = v_owner_id
  order by tasks.created_at;
end;
$$;

create or replace function public.create_user_task(
  p_username text,
  p_board_id uuid,
  p_title text,
  p_description text,
  p_priority text,
  p_due_date date
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
  v_column_id uuid;
  v_task_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    raise exception 'Username not found';
  end if;
  if not exists (
    select 1 from public.boards
    where boards.id = p_board_id and boards.owner_id = v_owner_id
  ) then
    raise exception 'Board not found for username';
  end if;

  select board_columns.id into v_column_id
  from public.board_columns
  where board_columns.board_id = p_board_id
    and board_columns.status_key = 'todo';
  if v_column_id is null then
    raise exception 'Board is missing its Todo column';
  end if;

  insert into public.tasks (
    title, description, priority, due_date, board_id,
    column_id, user_id, created_by
  )
  values (
    trim(p_title), p_description, p_priority, p_due_date, p_board_id,
    v_column_id, auth.uid(), v_owner_id
  )
  returning id into v_task_id;

  return v_task_id;
end;
$$;

create or replace function public.move_user_task(
  p_username text,
  p_task_id uuid,
  p_column_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
  v_updated_rows integer;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    raise exception 'Username not found';
  end if;

  update public.tasks
  set column_id = p_column_id
  where tasks.id = p_task_id
    and tasks.created_by = v_owner_id
    and exists (
      select 1 from public.boards
      where boards.id = tasks.board_id and boards.owner_id = v_owner_id
    )
    and exists (
      select 1 from public.board_columns
      where board_columns.id = p_column_id
        and board_columns.board_id = tasks.board_id
    );

  get diagnostics v_updated_rows = row_count;
  if v_updated_rows = 0 then
    raise exception 'Task or destination column not found for username';
  end if;
end;
$$;

revoke all on function public.get_or_create_profile(text) from public;
revoke all on function public.list_user_boards(text) from public;
revoke all on function public.create_user_board(text, text) from public;
revoke all on function public.list_user_columns(text, uuid) from public;
revoke all on function public.create_user_column(text, uuid, text) from public;
revoke all on function public.list_user_tasks(text, uuid) from public;
revoke all on function public.create_user_task(text, uuid, text, text, text, date) from public;
revoke all on function public.move_user_task(text, uuid, uuid) from public;

grant execute on function public.get_or_create_profile(text) to authenticated;
grant execute on function public.list_user_boards(text) to authenticated;
grant execute on function public.create_user_board(text, text) to authenticated;
grant execute on function public.list_user_columns(text, uuid) to authenticated;
grant execute on function public.create_user_column(text, uuid, text) to authenticated;
grant execute on function public.list_user_tasks(text, uuid) to authenticated;
grant execute on function public.create_user_task(text, uuid, text, text, text, date) to authenticated;
grant execute on function public.move_user_task(text, uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
