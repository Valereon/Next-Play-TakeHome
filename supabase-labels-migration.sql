create table if not exists public.board_labels (
  id uuid primary key default gen_random_uuid(),
  board_id uuid not null references public.boards(id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 100),
  created_at timestamptz not null default now(),
  unique (board_id, id)
);

create unique index if not exists board_labels_title_unique
  on public.board_labels (board_id, lower(trim(title)));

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

create table if not exists public.task_labels (
  board_id uuid not null,
  task_id uuid not null,
  label_id uuid not null,
  primary key (task_id, label_id),
  foreign key (board_id, task_id)
    references public.tasks(board_id, id) on delete cascade,
  foreign key (board_id, label_id)
    references public.board_labels(board_id, id) on delete cascade
);

create index if not exists task_labels_board_label_idx
  on public.task_labels (board_id, label_id, task_id);

alter table public.board_labels enable row level security;
alter table public.task_labels enable row level security;
revoke all on public.board_labels, public.task_labels from anon, authenticated;
grant usage on schema public to authenticated;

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
    where selected.label_id is null
       or not exists (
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

revoke all on function public.list_user_labels(text, uuid)
  from public, anon, authenticated;
revoke all on function public.create_user_label(text, uuid, text)
  from public, anon, authenticated;
revoke all on function public.set_user_task_labels(text, uuid, uuid[])
  from public, anon, authenticated;

grant execute on function public.list_user_labels(text, uuid) to authenticated;
grant execute on function public.create_user_label(text, uuid, text) to authenticated;
grant execute on function public.set_user_task_labels(text, uuid, uuid[]) to authenticated;

notify pgrst, 'reload schema';
