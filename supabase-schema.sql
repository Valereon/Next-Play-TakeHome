create table public.profiles (
  id uuid primary key default gen_random_uuid(),
  username text not null check (length(trim(username)) between 1 and 100),
  normalized_username text generated always as (lower(trim(username))) stored,
  created_at timestamptz not null default now(),
  unique (normalized_username)
);

create table public.boards (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) > 0),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  user_id uuid not null,
  created_at timestamptz not null default now()
);

create table public.board_columns (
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

create unique index board_columns_title_unique
  on public.board_columns (board_id, lower(trim(title)));

create table public.board_labels (
  id uuid primary key default gen_random_uuid(),
  board_id uuid not null references public.boards(id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 100),
  created_at timestamptz not null default now(),
  unique (board_id, id)
);

create unique index board_labels_title_unique
  on public.board_labels (board_id, lower(trim(title)));

create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) > 0),
  user_id uuid not null,
  board_id uuid not null,
  column_id uuid not null,
  created_at timestamptz not null default now(),
  description text,
  priority text not null default 'normal'
    check (priority in ('low', 'normal', 'high')),
  due_date date,
  created_by uuid not null references public.profiles(id) on delete cascade,
  unique (board_id, id),
  foreign key (board_id, column_id)
    references public.board_columns(board_id, id) on delete cascade
);

create table public.task_labels (
  board_id uuid not null,
  task_id uuid not null,
  label_id uuid not null,
  primary key (task_id, label_id),
  foreign key (board_id, task_id)
    references public.tasks(board_id, id) on delete cascade,
  foreign key (board_id, label_id)
    references public.board_labels(board_id, id) on delete cascade
);

create table public.task_move_history (
  id bigint generated always as identity primary key,
  board_id uuid not null,
  task_id uuid not null,
  from_column text not null,
  to_column text not null,
  moved_at timestamptz not null default clock_timestamp(),
  foreign key (board_id, task_id)
    references public.tasks(board_id, id) on delete cascade
);

create index boards_owner_created_idx
  on public.boards (owner_id, created_at);
create index tasks_board_column_created_idx
  on public.tasks (board_id, column_id, created_at);
create index task_labels_board_label_idx
  on public.task_labels (board_id, label_id, task_id);
create index task_move_history_task_moved_idx
  on public.task_move_history (task_id, moved_at desc, id desc);

alter table public.profiles enable row level security;
alter table public.boards enable row level security;
alter table public.board_columns enable row level security;
alter table public.board_labels enable row level security;
alter table public.tasks enable row level security;
alter table public.task_labels enable row level security;
alter table public.task_move_history enable row level security;

revoke all on public.profiles, public.boards, public.board_columns, public.board_labels,
  public.tasks, public.task_labels, public.task_move_history
  from anon, authenticated;
grant usage on schema public to authenticated;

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

create or replace function public.list_user_labels(p_username text, p_board_id uuid)
returns table (id uuid, title text, task_ids uuid[])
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
  select board_labels.id, board_labels.title,
         coalesce(
           array_agg(task_labels.task_id order by task_labels.task_id)
             filter (where task_labels.task_id is not null),
           array[]::uuid[]
         )
  from public.board_labels
  join public.boards on boards.id = board_labels.board_id
  left join public.task_labels
    on task_labels.board_id = board_labels.board_id
    and task_labels.label_id = board_labels.id
  where board_labels.board_id = p_board_id
    and boards.owner_id = v_owner_id
  group by board_labels.id, board_labels.title
  order by lower(board_labels.title);
end;
$$;

create or replace function public.create_user_label(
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
  v_label_id uuid;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    raise exception 'Username not found';
  end if;
  if trim(p_title) is null or char_length(trim(p_title)) < 1
     or char_length(trim(p_title)) > 100 then
    raise exception 'Label name must be between 1 and 100 characters';
  end if;
  if not exists (
    select 1 from public.boards
    where boards.id = p_board_id and boards.owner_id = v_owner_id
  ) then
    raise exception 'Board not found for username';
  end if;

  insert into public.board_labels (board_id, title)
  values (p_board_id, trim(p_title))
  returning id into v_label_id;

  return v_label_id;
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
  v_board_id uuid;
  v_from_column_id uuid;
  v_from_column text;
  v_to_column text;
begin
  select profiles.id into v_owner_id
  from public.profiles
  where profiles.normalized_username = lower(trim(p_username));

  if v_owner_id is null then
    raise exception 'Username not found';
  end if;

  select tasks.board_id, tasks.column_id, board_columns.title
    into v_board_id, v_from_column_id, v_from_column
  from public.tasks
  join public.boards on boards.id = tasks.board_id
  join public.board_columns
    on board_columns.board_id = tasks.board_id
    and board_columns.id = tasks.column_id
  where tasks.id = p_task_id
    and tasks.created_by = v_owner_id
    and boards.owner_id = v_owner_id
  for update of tasks;

  if v_board_id is null then
    raise exception 'Task not found for username';
  end if;

  select board_columns.title into v_to_column
  from public.board_columns
  where board_columns.board_id = v_board_id
    and board_columns.id = p_column_id;

  if v_to_column is null then
    raise exception 'Destination column not found for username';
  end if;
  if v_from_column_id = p_column_id then
    return;
  end if;

  update public.tasks
  set column_id = p_column_id
  where tasks.id = p_task_id and tasks.board_id = v_board_id;

  insert into public.task_move_history (
    board_id, task_id, from_column, to_column
  )
  values (v_board_id, p_task_id, v_from_column, v_to_column);
end;
$$;

create or replace function public.list_user_task_moves(
  p_username text,
  p_task_id uuid
)
returns table (from_column text, to_column text, moved_at timestamptz)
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
  select move_history.from_column, move_history.to_column, move_history.moved_at
  from public.task_move_history as move_history
  join public.tasks on tasks.id = move_history.task_id
    and tasks.board_id = move_history.board_id
  join public.boards on boards.id = tasks.board_id
  where tasks.id = p_task_id
    and tasks.created_by = v_owner_id
    and boards.owner_id = v_owner_id
  order by move_history.moved_at desc, move_history.id desc;
end;
$$;

create or replace function public.set_user_task_labels(
  p_username text,
  p_task_id uuid,
  p_label_ids uuid[]
)
returns void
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

  select tasks.board_id into v_board_id
  from public.tasks
  join public.boards on boards.id = tasks.board_id
  where tasks.id = p_task_id
    and tasks.created_by = v_owner_id
    and boards.owner_id = v_owner_id;

  if v_board_id is null then
    raise exception 'Task not found for username';
  end if;
  if exists (
    select 1
    from unnest(coalesce(p_label_ids, array[]::uuid[])) as selected(label_id)
    where not exists (
      select 1 from public.board_labels
      where board_labels.id = selected.label_id
        and board_labels.board_id = v_board_id
    )
  ) then
    raise exception 'One or more labels do not belong to this board';
  end if;

  delete from public.task_labels
  where task_labels.task_id = p_task_id;

  insert into public.task_labels (board_id, task_id, label_id)
  select v_board_id, p_task_id, selected.label_id
  from unnest(coalesce(p_label_ids, array[]::uuid[])) as selected(label_id)
  group by selected.label_id;
end;
$$;

revoke all on function public.get_or_create_profile(text) from public;
revoke all on function public.list_user_boards(text) from public;
revoke all on function public.create_user_board(text, text) from public;
revoke all on function public.list_user_columns(text, uuid) from public;
revoke all on function public.create_user_column(text, uuid, text) from public;
revoke all on function public.list_user_labels(text, uuid) from public;
revoke all on function public.create_user_label(text, uuid, text) from public;
revoke all on function public.list_user_tasks(text, uuid) from public;
revoke all on function public.create_user_task(text, uuid, text, text, text, date) from public;
revoke all on function public.move_user_task(text, uuid, uuid) from public;
revoke all on function public.list_user_task_moves(text, uuid) from public;
revoke all on function public.set_user_task_labels(text, uuid, uuid[]) from public;

grant execute on function public.get_or_create_profile(text) to authenticated;
grant execute on function public.list_user_boards(text) to authenticated;
grant execute on function public.create_user_board(text, text) to authenticated;
grant execute on function public.list_user_columns(text, uuid) to authenticated;
grant execute on function public.create_user_column(text, uuid, text) to authenticated;
grant execute on function public.list_user_labels(text, uuid) to authenticated;
grant execute on function public.create_user_label(text, uuid, text) to authenticated;
grant execute on function public.list_user_tasks(text, uuid) to authenticated;
grant execute on function public.create_user_task(text, uuid, text, text, text, date) to authenticated;
grant execute on function public.move_user_task(text, uuid, uuid) to authenticated;
grant execute on function public.list_user_task_moves(text, uuid) to authenticated;
grant execute on function public.set_user_task_labels(text, uuid, uuid[]) to authenticated;

notify pgrst, 'reload schema';
