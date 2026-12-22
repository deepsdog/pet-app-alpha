-- 023: push notifications (Android and iOS).
--
-- Flow: an event (chat message, friend request, Flash, comment, lost-pet
-- sighting) adds a row to private.push_outbox. After commit, pg_net calls the
-- Edge Function "send-push", which claims the rows, sends them through
-- Firebase Cloud Messaging (delivery only; no other Firebase product is used)
-- and reports back. Rows are deleted once sent, and after 6 hours at the
-- latest. A pg_cron job retries every 5 minutes.
--
-- Privacy: a notification holds the sender's display name and the kind of
-- event only. Message text, comments, sighting notes and photos are never put
-- in the outbox or sent to Google/Apple.
--
-- The shared token between database and function is created here in Vault
-- ("push_hook_token") and checked in the database, so nobody has to copy it.
-- The function itself needs one secret: FCM_SERVICE_ACCOUNT.
begin;

insert into private.settings(key, value, note) values
  ('push_max_devices',        10, 'Devices per account that receive notifications (oldest removed first).'),
  ('push_keep_hours',          6, 'Unsent notifications are dropped after this many hours.'),
  ('push_max_attempts',        5, 'Attempts per notification before it is dropped.'),
  ('push_device_stale_days', 270, 'Devices not seen for this many days are removed.'),
  ('max_push_register_per_hour', 60, 'Device registrations per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables (no client access; RPCs only)
------------------------------------------------------------------------------
-- One row per app installation. device_id = Firebase installation ID.
create table if not exists public.push_devices(
  device_id text primary key check (device_id ~ '^[A-Za-z0-9_:-]+$' and char_length(device_id) between 10 and 300),
  user_id uuid not null references public.profiles(id) on delete cascade,
  platform text not null check (platform in ('android', 'ios')),
  locale text not null default 'id' check (locale in ('id', 'en')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists push_devices_user on public.push_devices(user_id, updated_at desc);

-- No row = everything on.
create table if not exists public.push_preferences(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  chat boolean not null default true,
  friends boolean not null default true,
  flash boolean not null default true,
  activity boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.push_devices enable row level security;
alter table public.push_preferences enable row level security;
revoke all on public.push_devices, public.push_preferences from anon, authenticated;

create table if not exists private.push_outbox(
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('message', 'friend_request', 'friend_accepted', 'flash', 'comment', 'sighting')),
  actor_id uuid not null references public.profiles(id) on delete cascade,
  ref uuid,
  attempts int not null default 0,
  locked_until timestamptz not null default now(),
  created_at timestamptz not null default now()
);
-- Several messages from one friend while one is still waiting = one alert.
create unique index if not exists push_outbox_once on private.push_outbox
  (user_id, kind, actor_id, coalesce(ref, '00000000-0000-0000-0000-000000000000'::uuid));
create index if not exists push_outbox_due on private.push_outbox(locked_until);

create table if not exists private.push_config(
  only_row boolean primary key default true check (only_row),
  function_url text not null
);
insert into private.push_config(function_url)
values ('https://betqztaxtkyzuxjurljy.supabase.co/functions/v1/send-push')
on conflict (only_row) do nothing;

------------------------------------------------------------------------------
-- 2. Token and call to the Edge Function
------------------------------------------------------------------------------
do $$ begin
  if to_regprocedure('vault.create_secret(text,text,text,uuid)') is not null then
    execute $q$
      select vault.create_secret(
        replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
        'push_hook_token', 'Database to Edge Function send-push')
       where not exists (select 1 from vault.secrets where name = 'push_hook_token')$q$;
  end if;
end $$;

create or replace function private.push_token() returns text
language plpgsql stable security definer set search_path = '' as $$
declare t text;
begin
  if to_regclass('vault.decrypted_secrets') is null then return null; end if;
  execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'push_hook_token' limit 1$q$ into t;
  return nullif(t, '');
end $$;

create or replace function private.push_poke() returns void
language plpgsql security definer set search_path = '' as $$
declare t text := private.push_token(); u text;
begin
  if t is null or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then return; end if;
  select c.function_url into u from private.push_config c;
  if u is null then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 20000)'
    using u, '{}'::jsonb, jsonb_build_object('Content-Type', 'application/json', 'x-push-token', t);
end $$;

-- Every 5 minutes: drop what is too old, retry what is still waiting.
create or replace function private.push_maintain() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from private.push_outbox o
   where o.created_at < now() - make_interval(hours => private.setting('push_keep_hours')::int)
      or o.attempts >= private.setting('push_max_attempts');
  delete from public.push_devices d
   where d.updated_at < now() - make_interval(days => private.setting('push_device_stale_days')::int);
  if exists (select 1 from private.push_outbox o where o.locked_until <= now()) then
    perform private.push_poke();
  end if;
end $$;

------------------------------------------------------------------------------
-- 3. Events
------------------------------------------------------------------------------
create or replace function private.push_wanted(p_user uuid, p_kind text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case when p_kind = 'message' then p.chat
                when p_kind in ('friend_request', 'friend_accepted') then p.friends
                when p_kind = 'flash' then p.flash
                else p.activity end
      from public.push_preferences p where p.user_id = p_user), true)
$$;

-- True when a row was added or refreshed.
create or replace function private.push_enqueue(p_user uuid, p_kind text, p_actor uuid, p_ref uuid default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_user is null or p_actor is null or p_user = p_actor
     or not exists (select 1 from public.push_devices d where d.user_id = p_user)
     or private.are_blocked(p_user, p_actor)
     or not private.push_wanted(p_user, p_kind) then
    return false;
  end if;
  insert into private.push_outbox(user_id, kind, actor_id, ref) values (p_user, p_kind, p_actor, p_ref)
  on conflict (user_id, kind, actor_id, coalesce(ref, '00000000-0000-0000-0000-000000000000'::uuid))
    do update set created_at = now(), attempts = 0, locked_until = now();
  return true;
end $$;

-- A failed notification never blocks the message, request, Flash or comment.
create or replace function private.push_on_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare queued boolean := false; owner uuid;
begin
  if tg_table_name = 'messages' then
    queued := private.push_enqueue(new.receiver, 'message', new.sender);
  elsif tg_table_name = 'connections' then
    if tg_op = 'INSERT' and new.status = 'pending' then
      queued := private.push_enqueue(new.receiver, 'friend_request', new.sender);
    elsif tg_op = 'UPDATE' and old.status = 'pending' and new.status = 'accepted' then
      queued := private.push_enqueue(new.sender, 'friend_accepted', new.receiver);
    end if;
  elsif tg_table_name = 'flashes' then
    select coalesce(bool_or(private.push_enqueue(f.friend, 'flash', new.owner_id)), false) into queued
      from (select case when c.sender = new.owner_id then c.receiver else c.sender end as friend
              from public.connections c
             where c.status = 'accepted' and new.owner_id in (c.sender, c.receiver)) f
     where not exists (select 1 from public.flash_mutes m
                        where m.user_id = f.friend and m.muted = new.owner_id);
  elsif tg_table_name = 'pet_post_comments' then
    select p.owner_id into owner from public.pet_posts p where p.id = new.post_id;
    queued := private.push_enqueue(owner, 'comment', new.author_id, new.post_id);
  elsif tg_table_name = 'lost_pet_sightings' then
    select a.owner_id into owner from public.lost_pet_alerts a where a.id = new.alert_id;
    queued := private.push_enqueue(owner, 'sighting', new.reporter, new.alert_id);
  end if;
  if queued then perform private.push_poke(); end if;
  return null;
exception when others then
  raise warning 'push_on_event failed: %', sqlerrm;
  return null;
end $$;

drop trigger if exists push_message on public.messages;
create trigger push_message after insert on public.messages
  for each row execute function private.push_on_event();
drop trigger if exists push_connection on public.connections;
create trigger push_connection after insert or update of status on public.connections
  for each row execute function private.push_on_event();
drop trigger if exists push_flash on public.flashes;
create trigger push_flash after insert on public.flashes
  for each row execute function private.push_on_event();
drop trigger if exists push_comment on public.pet_post_comments;
create trigger push_comment after insert on public.pet_post_comments
  for each row execute function private.push_on_event();
drop trigger if exists push_sighting on public.lost_pet_sightings;
create trigger push_sighting after insert on public.lost_pet_sightings
  for each row execute function private.push_on_event();

------------------------------------------------------------------------------
-- 4. For the Edge Function (service role + token)
------------------------------------------------------------------------------
-- Still worth sending? (read, answered, unsent or blocked in the meantime)
create or replace function private.push_still_valid(o private.push_outbox) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(o.user_id, o.actor_id)
     and private.push_wanted(o.user_id, o.kind)
     and case o.kind
       when 'message' then exists (select 1 from public.messages m
              where m.sender = o.actor_id and m.receiver = o.user_id and m.read_at is null)
       when 'friend_request' then exists (select 1 from public.connections c
              where c.sender = o.actor_id and c.receiver = o.user_id and c.status = 'pending')
       when 'flash' then exists (select 1 from public.flashes f
              where f.owner_id = o.actor_id and private.flash_open_for(o.user_id, f.owner_id, f.expires_at)
                and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = o.user_id))
       else true end
$$;

create or replace function public.push_claim(token text, lim int default 200)
returns table(id bigint, device_id text, platform text, locale text, kind text,
              actor_id uuid, actor_name text, ref uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare t text := private.push_token();
begin
  if t is null or push_claim.token is distinct from t then raise exception 'forbidden'; end if;
  delete from private.push_outbox o where o.locked_until <= now() and not private.push_still_valid(o);
  return query
  with due as (
    select o.id from private.push_outbox o
     where o.locked_until <= now() and o.attempts < private.setting('push_max_attempts')
     order by o.id
     limit least(greatest(coalesce(push_claim.lim, 200), 1), 500)
     for update skip locked),
  got as (
    update private.push_outbox o
       set attempts = o.attempts + 1, locked_until = now() + interval '2 minutes'
      from due where o.id = due.id
    returning o.id, o.user_id, o.kind, o.actor_id, o.ref)
  select g.id, d.device_id, d.platform, d.locale, g.kind, g.actor_id, a.display_name, g.ref
    from got g
    join public.push_devices d on d.user_id = g.user_id
    join public.profiles a on a.id = g.actor_id
   order by g.id;
end $$;

-- done: rows to delete; dead: devices that no longer exist at Firebase.
create or replace function public.push_done(token text, done bigint[], dead text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare t text := private.push_token();
begin
  if t is null or push_done.token is distinct from t then raise exception 'forbidden'; end if;
  -- A newer event refreshed the row while it was being sent: keep it.
  delete from private.push_outbox o where o.id = any(push_done.done) and o.locked_until > now();
  delete from public.push_devices d where d.device_id = any(push_done.dead);
end $$;

------------------------------------------------------------------------------
-- 5. For the app
------------------------------------------------------------------------------
create or replace function public.register_push_device(device_id text, platform text, locale text default 'id') returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user();
begin
  if device_id is null or device_id !~ '^[A-Za-z0-9_:-]+$'
     or char_length(device_id) not between 10 and 300 or platform is null or platform not in ('android', 'ios') then
    raise exception 'Invalid device / Perangkat tidak valid';
  end if;
  perform private.consume('push_register', private.setting('max_push_register_per_hour'), interval '1 hour');
  -- A phone belongs to the account that signed in last.
  insert into public.push_devices as d (device_id, user_id, platform, locale)
  values (device_id, u, platform, case when locale = 'en' then 'en' else 'id' end)
  on conflict on constraint push_devices_pkey do update
    set user_id = excluded.user_id, platform = excluded.platform,
        locale = excluded.locale, updated_at = now();
  delete from public.push_devices d
   where d.user_id = u and d.device_id in (
     select x.device_id from public.push_devices x where x.user_id = u
      order by x.updated_at desc, x.device_id
      offset private.setting('push_max_devices')::int);
end $$;

create or replace function public.unregister_push_device(device_id text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.push_devices d
   where d.device_id = unregister_push_device.device_id and d.user_id = u;
end $$;

create or replace function public.my_push_preferences()
returns table(chat boolean, friends boolean, flash boolean, activity boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select coalesce(p.chat, true), coalesce(p.friends, true), coalesce(p.flash, true), coalesce(p.activity, true)
    from (select 1) one left join public.push_preferences p on p.user_id = u;
end $$;

create or replace function public.set_push_preferences(chat boolean, friends boolean, flash boolean, activity boolean) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user();
begin
  insert into public.push_preferences as p (user_id, chat, friends, flash, activity)
  values (u, coalesce(chat, true), coalesce(friends, true), coalesce(flash, true), coalesce(activity, true))
  on conflict on constraint push_preferences_pkey do update
    set chat = excluded.chat, friends = excluded.friends, flash = excluded.flash,
        activity = excluded.activity, updated_at = now();
end $$;

------------------------------------------------------------------------------
-- 6. Privileges and schedule
------------------------------------------------------------------------------
revoke all on function
  public.push_claim(text, int), public.push_done(text, bigint[], text[]),
  public.register_push_device(text, text, text), public.unregister_push_device(text),
  public.my_push_preferences(), public.set_push_preferences(boolean, boolean, boolean, boolean)
from public, anon, authenticated;
grant execute on function
  public.register_push_device(text, text, text), public.unregister_push_device(text),
  public.my_push_preferences(), public.set_push_preferences(boolean, boolean, boolean, boolean)
to authenticated;
grant execute on function public.push_claim(text, int), public.push_done(text, bigint[], text[]) to service_role;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;

do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    execute $q$select cron.schedule('kumpaw-push-retry', '*/5 * * * *', 'select private.push_maintain()')$q$;
  end if;
end $$;

commit;
