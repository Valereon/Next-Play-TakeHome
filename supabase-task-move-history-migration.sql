do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.tasks'::regclass
      and conname = 'tasks_board_id_id_key'
  ) then
    alter table public.tasks
      add constraint tasks_board_id_id_key unique (board_id, id);
  end if;
end;
$$;

create table if not exists public.task_move_history (
  id bigint generated always as identity primary key,
  board_id uuid not null,
  task_id uuid not null,
  from_column text not null,
  to_column text not null,
  moved_at timestamptz not null default clock_timestamp(),
  foreign key (board_id, task_id)
    references public.tasks(board_id, id) on delete cascade
);

create index if not exists task_move_history_task_moved_idx
  on public.task_move_history (task_id, moved_at desc, id desc);

alter table public.task_move_history enable row level security;
revoke all on public.task_move_history from anon, authenticated;
grant usage on schema public to authenticated;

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

revoke all on function public.move_user_task(text, uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.list_user_task_moves(text, uuid)
  from public, anon, authenticated;

grant execute on function public.move_user_task(text, uuid, uuid) to authenticated;
grant execute on function public.list_user_task_moves(text, uuid) to authenticated;

notify pgrst, 'reload schema';
