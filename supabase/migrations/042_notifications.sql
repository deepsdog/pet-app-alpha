-- 042_notifications.sql — notifications in the app, on the phone and by email
-- (Pak D 2026-12-22 and 2026-12-28: "kalau ada postingan baru dari teman kamu,
-- komunitas atau announcement peliharaan hilang, kamu akan dapat notifikasi,
-- kamu bisa pilih notif di app saja, hp atau email"). Run once AFTER 001-038.
-- Written to be safely re-runnable. Works with and without 040.
--
-- What: a friend's new post, news in my communities (messages count as one
-- until read; announcements and meet-ups of 040 come one by one), lost pets of
-- friends or within lost_radius_km of my shared map area, sightings of my lost
-- pet, friend requests. Chat, Flash and comments have their own place in the
-- app, so for those only the phone can be switched.
--
-- Where (per user and category, table notification_preferences):
--   app    list public.notifications, kept 60 days
--   phone  private.push_outbox -> Edge Function send-push -> Firebase Cloud
--          Messaging (delivery only). Deleted once sent, after 6 hours at most.
--   email  Edge Function send-email -> Resend. Off until the user turns it on.
--          Lost pets at once, the rest in one daily summary (18.00 WIB), and
--          only what was not read in the app before.
-- After an event pg_net calls the function; a pg_cron job looks every 5 minutes.
--
-- Privacy: phone and email carry names (sender, community; by email also the
-- name and area of a lost pet) and the kind of event. Never message text,
-- captions, comments, sighting notes or photos.
--
-- The token between database and functions is created here in Vault
-- ("push_hook_token"). send-push needs the secret FCM_SERVICE_ACCOUNT. Email
-- starts when the Vault has resend_api_key and a sender is set:
--   update private.notify_config set email_from = 'Kumpaw <notifikasi@kumpaw.id>';
-- Stop all email: set email_from to null.
begin;

insert into private.settings(key, value, note) values
  ('push_max_devices',        10, 'Devices per account that receive notifications (oldest removed first).'),
  ('push_keep_hours',          6, 'Unsent notifications are dropped after this many hours.'),
  ('push_max_attempts',        5, 'Attempts per notification before it is dropped.'),
  ('push_device_stale_days', 270, 'Devices not seen for this many days are removed.'),
  ('max_push_register_per_hour', 60, 'Device registrations per account per hour.'),
  ('max_notify_changes_per_hour', 120, 'Changes of notification choices per account per hour.'),
  ('notify_keep_days',        60, 'Notifications in the app are removed after this many days.'),
  ('notify_community_gap_minutes', 30, 'At most one phone alert per community in this time while its messages are unread.'),
  ('notify_lost_max_people', 500, 'Most people told about one lost-pet announcement.'),
  ('notify_email_hour_utc',   11, 'Hour (UTC) of the daily email summary; 11 = 18.00 WIB.'),
  ('notify_email_per_hour',   50, 'Notification emails per hour, all users together.'),
  ('notify_email_per_day',    90, 'Notification emails per 24 h, all users together (Resend Free: 100 a day).'),
  ('notify_email_max_attempts', 4, 'Attempts per notification email.')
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

-- No row = app and phone on, email off.
create table if not exists public.notification_preferences(
  user_id uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('posts', 'community', 'lost', 'friends', 'chat', 'flash', 'activity')),
  app boolean not null default true,
  push boolean not null default true,
  email boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, category),
  check (app or not (push or email)),
  check (not email or category in ('posts', 'community', 'lost'))
);

-- Language and unsubscribe code for emails; made when email is first turned on.
create table if not exists public.notification_email(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  locale text not null default 'id' check (locale in ('id', 'en')),
  code uuid not null unique default gen_random_uuid()
);

-- The list in the app. ref: post, announcement, community or (friends) person.
create table if not exists public.notifications(
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('friend_post', 'community_post', 'community_announcement', 'community_event',
                                     'lost_pet', 'sighting', 'friend_request', 'friend_accepted')),
  actor_id uuid not null references public.profiles(id) on delete cascade,
  ref uuid not null,
  community_id uuid references public.communities(id) on delete cascade,
  events int not null default 1,
  created_at timestamptz not null default now(),
  alerted_at timestamptz not null default now(),
  read_at timestamptz,
  email_due timestamptz,
  emailed_at timestamptz,
  email_attempts int not null default 0,
  unique (user_id, kind, ref)
);
create index if not exists notifications_list on public.notifications(user_id, created_at desc);
create index if not exists notifications_email on public.notifications(email_due)
  where email_due is not null and emailed_at is null and read_at is null;

-- When emails went out (no addresses), for the hourly and daily limits.
create table if not exists private.email_sends(sent_at timestamptz not null default now());
create index if not exists email_sends_time on private.email_sends(sent_at);

alter table public.push_devices enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.notification_email enable row level security;
alter table public.notifications enable row level security;
revoke all on public.push_devices, public.notification_preferences, public.notification_email, public.notifications
  from anon, authenticated;

create table if not exists private.push_outbox(
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('message', 'friend_request', 'friend_accepted', 'flash', 'comment', 'sighting',
                                     'friend_post', 'community_post', 'community_announcement', 'community_event', 'lost_pet')),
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

create table if not exists private.notify_config(
  only_row boolean primary key default true check (only_row),
  functions_url text not null,
  email_from text,
  email_reply_to text,
  web_url text not null
);
insert into private.notify_config(functions_url, email_reply_to, web_url)
values ('https://betqztaxtkyzuxjurljy.supabase.co/functions/v1', 'goodsamaritanscompany@gmail.com', 'https://kumpaw.id')
on conflict (only_row) do nothing;

------------------------------------------------------------------------------
-- 2. Token and calls to the Edge Functions
------------------------------------------------------------------------------
do $$ begin
  if to_regprocedure('vault.create_secret(text,text,text,uuid)') is not null then
    execute $q$
      select vault.create_secret(
        replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
        'push_hook_token', 'Database to Edge Functions send-push and send-email')
       where not exists (select 1 from vault.secrets where name = 'push_hook_token')$q$;
  end if;
end $$;

create or replace function private.vault_value(p_name text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare t text;
begin
  if to_regclass('vault.decrypted_secrets') is null then return null; end if;
  execute 'select max(decrypted_secret) from vault.decrypted_secrets where name = $1' into t using p_name;
  return nullif(t, '');
end $$;

create or replace function private.check_hook(p_token text) returns void
language plpgsql stable security definer set search_path = '' as $$
declare t text := private.vault_value('push_hook_token');
begin
  if t is null or p_token is distinct from t then raise exception 'forbidden'; end if;
end $$;

-- fn: send-push or send-email
create or replace function private.notify_poke(fn text) returns void
language plpgsql security definer set search_path = '' as $$
declare t text := private.vault_value('push_hook_token'); u text;
begin
  if t is null or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then return; end if;
  select c.functions_url into u from private.notify_config c;
  if u is null then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 20000)'
    using u || '/' || fn, '{}'::jsonb, jsonb_build_object('Content-Type', 'application/json', 'x-push-token', t);
end $$;

create or replace function private.email_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.notify_config c where c.email_from is not null)
     and private.vault_value('resend_api_key') is not null
$$;

create or replace function private.email_waiting() returns boolean
language sql stable security definer set search_path = '' as $$
  select private.email_on() and exists (
    select 1 from public.notifications n
     where n.email_due <= now() and n.emailed_at is null and n.read_at is null)
$$;

-- Every 5 minutes: drop what is too old, retry what is still waiting.
create or replace function private.notify_maintain() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from private.push_outbox o
   where o.created_at < now() - make_interval(hours => private.setting('push_keep_hours')::int)
      or o.attempts >= private.setting('push_max_attempts');
  delete from public.push_devices d
   where d.updated_at < now() - make_interval(days => private.setting('push_device_stale_days')::int);
  if exists (select 1 from private.push_outbox o where o.locked_until <= now()) then
    perform private.notify_poke('send-push');
  end if;
  delete from public.notifications n
   where n.created_at < now() - make_interval(days => private.setting('notify_keep_days')::int);
  delete from private.email_sends e where e.sent_at < now() - interval '2 days';
  if private.email_waiting() then perform private.notify_poke('send-email'); end if;
end $$;

------------------------------------------------------------------------------
-- 3. Events
------------------------------------------------------------------------------
create or replace function private.notify_category(kind text) returns text
language sql immutable set search_path = '' as $$
  select case when kind = 'message' then 'chat'
              when kind in ('friend_request', 'friend_accepted') then 'friends'
              when kind = 'flash' then 'flash'
              when kind = 'friend_post' then 'posts'
              when kind in ('community_post', 'community_announcement', 'community_event') then 'community'
              when kind in ('lost_pet', 'sighting') then 'lost'
              else 'activity' end
$$;

-- target: app, push or email
create or replace function private.notify_wanted(p_user uuid, p_kind text, p_target text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case p_target when 'app' then p.app when 'push' then p.push else p.email end
      from public.notification_preferences p
     where p.user_id = p_user and p.category = private.notify_category(p_kind)), p_target <> 'email')
$$;

-- True when a row was added or refreshed.
create or replace function private.push_enqueue(p_user uuid, p_kind text, p_actor uuid, p_ref uuid default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_user is null or p_actor is null or p_user = p_actor
     or not exists (select 1 from public.push_devices d where d.user_id = p_user)
     or private.are_blocked(p_user, p_actor)
     or not private.notify_wanted(p_user, p_kind, 'push') then
    return false;
  end if;
  insert into private.push_outbox(user_id, kind, actor_id, ref) values (p_user, p_kind, p_actor, p_ref)
  on conflict (user_id, kind, actor_id, coalesce(ref, '00000000-0000-0000-0000-000000000000'::uuid))
    do update set created_at = now(), attempts = 0, locked_until = now();
  return true;
end $$;

-- In the list, and from there to the phone and email. True when the phone
-- gets an alert.
create or replace function private.notify(p_user uuid, p_kind text, p_actor uuid, p_ref uuid, p_community uuid default null)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare due timestamptz; alert boolean;
begin
  if p_user is null or p_actor is null or p_user = p_actor
     or private.are_blocked(p_user, p_actor)
     or not private.notify_wanted(p_user, p_kind, 'app') then
    return false;
  end if;
  if private.notify_wanted(p_user, p_kind, 'email') then
    due := now();
    if private.notify_category(p_kind) <> 'lost' then
      due := date_trunc('day', now(), 'UTC') + make_interval(hours => private.setting('notify_email_hour_utc')::int);
      if due <= now() then due := due + interval '1 day'; end if;
    end if;
  end if;
  insert into public.notifications as n (user_id, kind, actor_id, ref, community_id, email_due)
  values (p_user, p_kind, p_actor, p_ref, p_community, due)
  on conflict (user_id, kind, ref) do update
    set actor_id = excluded.actor_id,
        created_at = now(),
        read_at = null,
        events = case when n.read_at is null then n.events + 1 else 1 end,
        -- A community still unread since the last summary is not repeated.
        email_due = case when n.read_at is null and p_kind = 'community_post'
                         then coalesce(n.email_due, excluded.email_due) else excluded.email_due end,
        emailed_at = case when n.read_at is null and p_kind = 'community_post' then n.emailed_at end,
        email_attempts = 0,
        alerted_at = case when p_kind = 'community_post' and n.read_at is null
                           and n.alerted_at > now() - make_interval(mins => private.setting('notify_community_gap_minutes')::int)
                          then n.alerted_at else now() end
  returning n.alerted_at = now() into alert;
  return alert and private.push_enqueue(p_user, p_kind, p_actor, p_ref);
end $$;

create or replace function private.friends_of(u uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select case when c.sender = u then c.receiver else c.sender end
    from public.connections c
   where c.status = 'accepted' and u in (c.sender, c.receiver)
$$;

-- A failed notification never blocks the message, post or announcement.
create or replace function private.notify_on_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare queued boolean := false; owner uuid; k text; animal text;
begin
  if tg_table_name = 'messages' then
    queued := private.push_enqueue(new.receiver, 'message', new.sender);
  elsif tg_table_name = 'connections' then
    if tg_op = 'INSERT' and new.status = 'pending' then
      queued := private.notify(new.receiver, 'friend_request', new.sender, new.sender);
    elsif tg_op = 'UPDATE' and old.status = 'pending' and new.status = 'accepted' then
      queued := private.notify(new.sender, 'friend_accepted', new.receiver, new.receiver);
    end if;
  elsif tg_table_name = 'flashes' then
    select coalesce(bool_or(private.push_enqueue(f, 'flash', new.owner_id)), false) into queued
      from private.friends_of(new.owner_id) f
     where not exists (select 1 from public.flash_mutes m
                        where m.user_id = f and m.muted = new.owner_id);
  elsif tg_table_name = 'pet_post_comments' then
    select p.owner_id into owner from public.pet_posts p where p.id = new.post_id;
    queued := private.push_enqueue(owner, 'comment', new.author_id, new.post_id);
  elsif tg_table_name = 'lost_pet_sightings' then
    select a.owner_id into owner from public.lost_pet_alerts a where a.id = new.alert_id;
    queued := private.notify(owner, 'sighting', new.reporter, new.alert_id);
  elsif tg_table_name = 'pet_posts' then
    -- A photo that waited for the animal check (028) counts when it passes;
    -- a post that an admin shows again does not.
    if new.hidden_at is not null
       or (tg_op = 'UPDATE' and old.hidden_reason is distinct from 'photo_check') then
      return null;
    end if;
    select x.species into animal from public.pets x where x.id = new.pet_id;
    select coalesce(bool_or(private.notify(f, 'friend_post', new.owner_id, new.id)), false) into queued
      from private.friends_of(new.owner_id) f
     where not exists (select 1 from public.feed_preferences w
                        where w.user_id = f and w.species = animal and w.preference = -1);
  elsif tg_table_name = 'community_posts' then
    -- 040 adds these columns.
    k := case when (to_jsonb(new) ->> 'announcement')::boolean then 'community_announcement'
              when to_jsonb(new) ->> 'event_id' is not null then 'community_event'
              else 'community_post' end;
    -- Always in the same order, so two messages at once cannot block each other.
    select coalesce(bool_or(private.notify(m.user_id, k, new.author,
             case when k = 'community_post' then new.community_id else new.id end, new.community_id)), false)
      into queued
      from (select x.user_id from public.community_members x
             where x.community_id = new.community_id and x.user_id <> new.author
             order by x.user_id) m;
  elsif tg_table_name = 'lost_pet_alerts' then
    select coalesce(bool_or(private.notify(w.person, 'lost_pet', new.owner_id, new.id)), false) into queued
      from (select v.person from (
              select f as person, 0 as rank from private.friends_of(new.owner_id) f
              union all
              select p.owner_id, 1 from private.discovery_positions p
               where extensions.st_dwithin(p.pos, new.area, private.setting('lost_radius_km') * 1000)
                 and private.my_position(p.owner_id) is not null) v
             group by v.person order by min(v.rank), v.person
             limit private.setting('notify_lost_max_people')::int) w;
  end if;
  if queued then perform private.notify_poke('send-push'); end if;
  if tg_table_name in ('lost_pet_alerts', 'lost_pet_sightings') and private.email_waiting() then
    perform private.notify_poke('send-email');
  end if;
  return null;
exception when others then
  raise warning 'notify_on_event failed: %', sqlerrm;
  return null;
end $$;

drop trigger if exists push_message on public.messages;
create trigger push_message after insert on public.messages
  for each row execute function private.notify_on_event();
drop trigger if exists push_connection on public.connections;
create trigger push_connection after insert or update of status on public.connections
  for each row execute function private.notify_on_event();
drop trigger if exists push_flash on public.flashes;
create trigger push_flash after insert on public.flashes
  for each row execute function private.notify_on_event();
drop trigger if exists push_comment on public.pet_post_comments;
create trigger push_comment after insert on public.pet_post_comments
  for each row execute function private.notify_on_event();
drop trigger if exists push_sighting on public.lost_pet_sightings;
create trigger push_sighting after insert on public.lost_pet_sightings
  for each row execute function private.notify_on_event();
drop trigger if exists notify_post on public.pet_posts;
create trigger notify_post after insert or update of hidden_at on public.pet_posts
  for each row execute function private.notify_on_event();
drop trigger if exists notify_community on public.community_posts;
create trigger notify_community after insert on public.community_posts
  for each row execute function private.notify_on_event();
drop trigger if exists notify_lost on public.lost_pet_alerts;
create trigger notify_lost after insert on public.lost_pet_alerts
  for each row execute function private.notify_on_event();

------------------------------------------------------------------------------
-- 4. For the Edge Functions (service role + token)
------------------------------------------------------------------------------
-- Still there, and still for this person?
create or replace function private.notification_valid(n public.notifications) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(n.user_id, n.actor_id)
     and case
       when n.kind = 'friend_post' then private.are_friends(n.user_id, n.actor_id) and private.can_see_post(n.user_id, n.ref)
       when n.kind = 'community_post' then private.is_member(n.community_id, n.user_id)
       when n.kind in ('community_announcement', 'community_event') then private.is_member(n.community_id, n.user_id)
              and exists (select 1 from public.community_posts p where p.id = n.ref and to_jsonb(p) ->> 'hidden_at' is null)
       when n.kind = 'lost_pet' then private.can_see_lost(n.user_id, n.ref)
       when n.kind = 'sighting' then exists (select 1 from public.lost_pet_alerts a
              where a.id = n.ref and a.owner_id = n.user_id)
       when n.kind = 'friend_request' then coalesce(private.connection_status(n.user_id, n.actor_id) = 'pending', false)
       else private.are_friends(n.user_id, n.actor_id) end
$$;

-- Still worth sending? (read, answered, unsent or blocked in the meantime)
create or replace function private.push_still_valid(o private.push_outbox) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(o.user_id, o.actor_id)
     and private.notify_wanted(o.user_id, o.kind, 'push')
     and case o.kind
       when 'message' then exists (select 1 from public.messages m
              where m.sender = o.actor_id and m.receiver = o.user_id and m.read_at is null)
       when 'flash' then exists (select 1 from public.flashes f
              where f.owner_id = o.actor_id and private.flash_open_for(o.user_id, f.owner_id, f.expires_at)
                and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = o.user_id))
       when 'comment' then true
       else exists (select 1 from public.notifications n
              where n.user_id = o.user_id and n.kind = o.kind and n.ref = o.ref
                and n.read_at is null and private.notification_valid(n)) end
$$;

create or replace function public.push_claim(token text, lim int default 200)
returns table(id bigint, device_id text, platform text, locale text, kind text,
              actor_id uuid, actor_name text, ref uuid, community_id uuid, community_name text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.check_hook(push_claim.token);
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
  select g.id, d.device_id, d.platform, d.locale, g.kind, g.actor_id, a.display_name, g.ref, c.id, c.name
    from got g
    join public.push_devices d on d.user_id = g.user_id
    join public.profiles a on a.id = g.actor_id
    left join public.notifications n on n.user_id = g.user_id and n.kind = g.kind and n.ref = g.ref
    left join public.communities c on c.id = n.community_id
   order by g.id;
end $$;

-- done: rows to delete; dead: devices that no longer exist at Firebase.
create or replace function public.push_done(token text, done bigint[], dead text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_hook(push_done.token);
  -- A newer event refreshed the row while it was being sent: keep it.
  delete from private.push_outbox o where o.id = any(push_done.done) and o.locked_until > now();
  delete from public.push_devices d where d.device_id = any(push_done.dead);
end $$;

-- Sender and key for send-email; no row while email is off.
create or replace function public.email_sender(token text)
returns table(api_key text, sender text, reply_to text, web_url text, functions_url text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.check_hook(email_sender.token);
  return query
  select private.vault_value('resend_api_key'), c.email_from, c.email_reply_to, c.web_url, c.functions_url
    from private.notify_config c where private.email_on();
end $$;

-- One row per person. Marked as sent here, so a crash never sends twice;
-- email_failed puts them back.
create or replace function public.email_claim(token text, lim int default 20)
returns table(email text, locale text, display_name text, code uuid, ids bigint[], items jsonb)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare budget int;
begin
  perform private.check_hook(email_claim.token);
  if not private.email_on() then return; end if;
  perform pg_advisory_xact_lock(hashtext('kumpaw-email-claim'));
  -- Turned off, blocked, deleted or left in the meantime.
  update public.notifications n set email_due = null
   where n.email_due <= now() and n.emailed_at is null and n.read_at is null
     and not (private.notify_wanted(n.user_id, n.kind, 'email') and private.notification_valid(n)
              and exists (select 1 from auth.users a join public.notification_email e on e.user_id = a.id
                           where a.id = n.user_id and a.email_confirmed_at is not null and coalesce(a.email, '') <> ''));
  budget := least(greatest(coalesce(email_claim.lim, 20), 1), 50,
    private.setting('notify_email_per_hour') - (select count(*) from private.email_sends s where s.sent_at > now() - interval '1 hour'),
    private.setting('notify_email_per_day') - (select count(*) from private.email_sends s where s.sent_at > now() - interval '1 day'));
  if budget <= 0 then return; end if;
  return query
  with people as (
    select n.user_id from public.notifications n
     where n.email_due <= now() and n.emailed_at is null and n.read_at is null
     group by n.user_id
     -- Lost pets first when the limit is near.
     order by bool_or(private.notify_category(n.kind) = 'lost') desc, min(n.email_due), n.user_id
     limit budget),
  taken as (
    update public.notifications n set emailed_at = now(), email_attempts = n.email_attempts + 1
      from people p
     where n.user_id = p.user_id and n.email_due <= now() and n.emailed_at is null and n.read_at is null
    returning n.id, n.user_id, n.kind, n.actor_id, n.ref, n.community_id, n.events, n.created_at),
  logged as (
    insert into private.email_sends(sent_at) select now() from people)
  select u.email::text, e.locale, me.display_name, e.code, array_agg(t.id order by t.id),
         jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'kind', t.kind, 'actor', a.display_name, 'community', c.name, 'events', t.events,
           'pet', x.name, 'area', case when t.kind = 'lost_pet' then l.area_text end))
           order by (private.notify_category(t.kind) = 'lost') desc, t.created_at desc)
    from taken t
    join auth.users u on u.id = t.user_id
    join public.notification_email e on e.user_id = t.user_id
    join public.profiles me on me.id = t.user_id
    join public.profiles a on a.id = t.actor_id
    left join public.communities c on c.id = t.community_id
    left join public.lost_pet_alerts l on t.kind in ('lost_pet', 'sighting') and l.id = t.ref
    left join public.pets x on x.id = l.pet_id
   group by t.user_id, u.email, e.locale, me.display_name, e.code;
end $$;

create or replace function public.email_failed(token text, ids bigint[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_hook(email_failed.token);
  update public.notifications n
     set emailed_at = null,
         email_due = case when n.email_attempts < private.setting('notify_email_max_attempts')
                          then now() + interval '10 minutes' * n.email_attempts end
   where n.id = any(email_failed.ids) and n.emailed_at is not null;
end $$;

-- "Berhenti menerima email" in an email: works without signing in.
create or replace function public.email_unsubscribe(code uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  select e.user_id into u from public.notification_email e where e.code = email_unsubscribe.code;
  if u is null then return false; end if;
  update public.notification_preferences p set email = false, updated_at = now() where p.user_id = u and p.email;
  return true;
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

-- email: the account's confirmed address, null without one.
-- email_ready: false while Kumpaw does not send notification emails yet.
create or replace function public.my_notification_settings() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return jsonb_build_object(
    'email', (select nullif(a.email, '') from auth.users a where a.id = u and a.email_confirmed_at is not null),
    'email_ready', private.email_on(),
    'phones', (select count(*) from public.push_devices d where d.user_id = u),
    'categories', (select jsonb_object_agg(k.c, jsonb_build_object(
        'app', coalesce(p.app, true), 'push', coalesce(p.push, true), 'email', coalesce(p.email, false)))
      from unnest(array['posts', 'community', 'lost', 'friends', 'chat', 'flash', 'activity']) k(c)
      left join public.notification_preferences p on p.user_id = u and p.category = k.c));
end $$;

create or replace function public.set_notification_choice(category text, app boolean, push boolean, email boolean,
                                                          locale text default 'id') returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user();
  a boolean := coalesce(app, true); lang text := case when locale = 'en' then 'en' else 'id' end;
begin
  if category is null or category not in ('posts', 'community', 'lost', 'friends', 'chat', 'flash', 'activity')
     or (coalesce(email, false) and category not in ('posts', 'community', 'lost')) then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  perform private.consume('notify_choice', private.setting('max_notify_changes_per_hour'), interval '1 hour');
  if coalesce(email, false) and a then
    if not exists (select 1 from auth.users x where x.id = u and x.email_confirmed_at is not null and coalesce(x.email, '') <> '') then
      raise exception 'Your account has no confirmed email address / Akun Anda belum punya alamat email terkonfirmasi';
    end if;
    insert into public.notification_email as e (user_id, locale) values (u, lang)
    on conflict on constraint notification_email_pkey do update set locale = excluded.locale;
  end if;
  insert into public.notification_preferences as p (user_id, category, app, push, email)
  values (u, category, a, a and coalesce(push, true), a and coalesce(email, false))
  on conflict on constraint notification_preferences_pkey do update
    set app = excluded.app, push = excluded.push, email = excluded.email, updated_at = now();
end $$;

-- detail: caption, announcement or area; only shown in the app.
create or replace function public.my_notifications(before timestamptz default null, lim int default 40)
returns table(id bigint, kind text, actor_id uuid, actor_name text, actor_avatar text, ref uuid,
              community_id uuid, community_name text, pet_name text, detail text, events int,
              created_at timestamptz, is_new boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select n.id, n.kind, n.actor_id, a.display_name, a.avatar_path, n.ref, n.community_id, c.name, x.name,
         left(case when n.kind = 'friend_post' then p.caption
                   when n.kind in ('community_announcement', 'community_event') then m.body
                   when n.kind = 'lost_pet' then l.area_text end, 140),
         n.events, n.created_at, n.read_at is null
    from public.notifications n
    join public.profiles a on a.id = n.actor_id
    left join public.communities c on c.id = n.community_id
    left join public.pet_posts p on n.kind = 'friend_post' and p.id = n.ref
    left join public.community_posts m on n.kind in ('community_announcement', 'community_event') and m.id = n.ref
    left join public.lost_pet_alerts l on n.kind in ('lost_pet', 'sighting') and l.id = n.ref
    left join public.pets x on x.id = coalesce(l.pet_id, p.pet_id)
   where n.user_id = u and (my_notifications.before is null or n.created_at < my_notifications.before)
     and private.notification_valid(n)
   order by n.created_at desc, n.id desc
   limit least(greatest(coalesce(my_notifications.lim, 40), 1), 100);
end $$;

create or replace function public.notifications_unread() returns int
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return (select count(*)::int from (
    select 1 from public.notifications n
     where n.user_id = u and n.read_at is null and private.notification_valid(n) limit 100) x);
end $$;

-- Everything up to "until" (what the list showed), or one community.
create or replace function public.mark_notifications_read(until timestamptz default null, community uuid default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.notifications n set read_at = now()
   where n.user_id = u and n.read_at is null
     and (mark_notifications_read.until is null or n.created_at <= mark_notifications_read.until)
     and (mark_notifications_read.community is null or n.community_id = mark_notifications_read.community);
end $$;

------------------------------------------------------------------------------
-- 6. Privileges and schedule
------------------------------------------------------------------------------
revoke all on function
  public.push_claim(text, int), public.push_done(text, bigint[], text[]),
  public.register_push_device(text, text, text), public.unregister_push_device(text),
  public.email_sender(text), public.email_claim(text, int), public.email_failed(text, bigint[]),
  public.email_unsubscribe(uuid),
  public.my_notification_settings(), public.set_notification_choice(text, boolean, boolean, boolean, text),
  public.my_notifications(timestamptz, int), public.notifications_unread(),
  public.mark_notifications_read(timestamptz, uuid)
from public, anon, authenticated;
grant execute on function
  public.register_push_device(text, text, text), public.unregister_push_device(text),
  public.my_notification_settings(), public.set_notification_choice(text, boolean, boolean, boolean, text),
  public.my_notifications(timestamptz, int), public.notifications_unread(),
  public.mark_notifications_read(timestamptz, uuid)
to authenticated;
grant execute on function public.push_claim(text, int), public.push_done(text, bigint[], text[]),
  public.email_sender(text), public.email_claim(text, int), public.email_failed(text, bigint[]),
  public.email_unsubscribe(uuid)
to service_role;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;

do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    execute $q$select cron.schedule('kumpaw-notify', '*/5 * * * *', 'select private.notify_maintain()')$q$;
  end if;
end $$;

commit;
