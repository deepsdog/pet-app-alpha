-- 044_lost_pet_chat.sql — a chat on every lost-pet announcement instead of a
-- phone number (Pak D, 2026-12-29: "untuk pilihan kontak jangan masukan nomor
-- telpon, tapi kolom chat di halaman announcement tersebut saja, setiap user
-- bisa upload foto dan sharing google loc").
-- Run once AFTER 001-043. Safe to re-run.
--
-- * Phone numbers: no longer accepted for announcements and sightings (what an
--   older app still sends is dropped), and numbers saved before are no longer
--   returned with an announcement. They stay in lost_pet_alerts.contact_phone
--   until the owner edits the announcement or it is deleted. Erase all now:
--     update public.lost_pet_alerts set contact_phone = null;
--   A number left with a sighting before 044 stays visible to the pet's owner:
--   it may be the only way to reach that person.
-- * Chat: whoever may open the announcement reads it, and writes while the
--   announcement is live. Text, a photo and/or a location, never seen by
--   blocked users. The author and the pet's owner can delete a message.
-- * A location is only stored when the user shares it: rounded to 4 decimals
--   (~11 m) and visible to everybody who can open the announcement.
-- * Photos: bucket lost-pets under <author>/m/..., with their own limits.
-- * After lost_hide_report_count different trusted reporters a message is
--   hidden. Show it again:
--     update public.lost_pet_messages set hidden_at = null where id = '...';
-- * The owner and everybody who wrote in the chat are notified (042, category
--   "lost"): one row per announcement until it is read.
begin;

insert into private.settings(key, value, note) values
  ('max_lost_chat_per_hour',         60, 'Messages in lost-pet chats per account per hour.'),
  ('max_lost_chat_photos_per_day',   20, 'Photos in lost-pet chats per account per 24 h.'),
  ('lost_chat_pending_max',           3, 'Chat photos in lost-pets not (yet) attached to a message, per account.'),
  ('max_lost_chat_storage_mb_user',  30, 'Lost-pet chat photos per account (MB).'),
  ('max_lost_chat_storage_mb_total', 100,'Lost-pet chat photos of all accounts (MB). Free plan = 1 GB for everything.'),
  ('notify_lost_chat_gap_minutes',    5, 'At most one phone alert per lost-pet chat in this time while its messages are unread.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. No phone numbers
------------------------------------------------------------------------------
create or replace function private.drop_lost_phone() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.contact_phone := null;
  return new;
end $$;
drop trigger if exists drop_phone on public.lost_pet_alerts;
create trigger drop_phone before insert or update of contact_phone on public.lost_pet_alerts
  for each row execute function private.drop_lost_phone();
drop trigger if exists drop_phone on public.lost_pet_sightings;
create trigger drop_phone before insert on public.lost_pet_sightings
  for each row execute function private.drop_lost_phone();

-- 016 without the number (the column stays for older apps).
create or replace function private.lost_rows(viewer uuid, ids uuid[], origin extensions.geography)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select a.id, a.owner_id, o.display_name, a.pet_id, x.name, x.species, x.breed, a.photo_path,
         extensions.st_y(a.area::extensions.geometry), extensions.st_x(a.area::extensions.geometry),
         a.area_text, a.last_seen_at, a.description, null::text, a.status, a.expires_at, a.created_at,
         case when origin is null then null
              else greatest(0.5, ceil(extensions.st_distance(origin, a.area) / 500.0) * 0.5) end,
         a.owner_id = viewer,
         coalesce(private.connection_status(viewer, a.owner_id) = 'accepted', false),
         case when a.owner_id = viewer
              then (select count(*) from public.lost_pet_sightings s where s.alert_id = a.id) else 0 end,
         a.hidden_at is not null
    from public.lost_pet_alerts a
    join public.profiles o on o.id = a.owner_id
    join public.pets x on x.id = a.pet_id
   where a.id = any(ids)
   order by (a.owner_id = viewer) desc, (a.status = 'active') desc, a.last_seen_at desc, a.id
$$;

------------------------------------------------------------------------------
-- 2. Messages
------------------------------------------------------------------------------
create table if not exists public.lost_pet_messages(
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.lost_pet_alerts(id) on delete cascade,
  author uuid not null references public.profiles(id) on delete cascade,
  body text not null default '' check (char_length(body) <= 1000 and body !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]'),
  photo_path text unique check (photo_path is null or photo_path like author::text || '/m/%'),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  hidden_at timestamptz,
  created_at timestamptz not null default now(),
  check ((lat is null) = (lng is null)),
  check (body <> '' or photo_path is not null or lat is not null)
);
create index if not exists lost_pet_messages_alert on public.lost_pet_messages(alert_id, created_at desc);
create index if not exists lost_pet_messages_author on public.lost_pet_messages(author);
alter table public.lost_pet_messages enable row level security;
revoke all on public.lost_pet_messages from anon, authenticated;

drop trigger if exists tolak_kata_kasar on public.lost_pet_messages;
create trigger tolak_kata_kasar before insert or update on public.lost_pet_messages
  for each row execute function private.tolak_kata_kasar('body:teks');

------------------------------------------------------------------------------
-- 3. Photos (<uid>/l/ announcement, <uid>/m/ chat)
------------------------------------------------------------------------------
create or replace function private.lost_media_attached(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.lost_pet_alerts a where a.photo_path = p_name)
      or exists (select 1 from public.lost_pet_messages m where m.photo_path = p_name)
$$;

create or replace function private.lost_chat_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[2] = 'm'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

create or replace function public.can_read_lost_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.lost_pet_alerts a
                      where a.photo_path = p_name and private.can_see_lost(auth.uid(), a.id))
          or exists (select 1 from public.lost_pet_messages m
                      where m.photo_path = p_name and m.hidden_at is null
                        and private.can_see_lost(auth.uid(), m.alert_id)
                        and not private.are_blocked(auth.uid(), m.author)))
$$;

create or replace function private.can_upload_lost_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); kind text := (storage.foldername(p_name))[2]; pending int; recent int; today int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text or coalesce(kind, '') not in ('l', 'm') then
    return false;
  end if;
  select count(*) filter (where not private.lost_media_attached(o.name)),
         count(*) filter (where o.created_at > now() - interval '1 hour'),
         count(*) filter (where o.created_at > now() - interval '1 day')
    into pending, recent, today
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[1] = u::text
     and (storage.foldername(o.name))[2] = kind;
  if kind = 'l' then
    return pending < private.setting('lost_pending_max') and recent < private.setting('lost_uploads_per_hour');
  end if;
  return pending < private.setting('lost_chat_pending_max')
     and today < private.setting('max_lost_chat_photos_per_day')
     and private.lost_chat_bytes(u) < private.setting('max_lost_chat_storage_mb_user') * 1048576
     and private.lost_chat_bytes(null) < private.setting('max_lost_chat_storage_mb_total') * 1048576;
end $$;

create or replace function public.my_orphan_lost_media() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '1 hour'
     and not private.lost_media_attached(o.name)
   order by o.created_at
   limit 50
$$;

create or replace view private.lost_pets_orphans as
  select o.name, o.created_at
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and o.created_at < now() - interval '1 day'
     and not private.lost_media_attached(o.name);

-- For the daily Edge Function cleanup-post-media: photos of others in a
-- deleted announcement cannot be removed by its owner.
create or replace function public.admin_orphan_lost_media(lim int default 500) returns setof text
language sql stable security definer set search_path = '' as $$
  select v.name from private.lost_pets_orphans v
   order by v.created_at
   limit least(greatest(coalesce(lim, 500), 1), 1000)
$$;

------------------------------------------------------------------------------
-- 4. Send, read, delete, report
------------------------------------------------------------------------------
create or replace function public.send_lost_pet_message(
  alert uuid, body text default null, photo_path text default null,
  lat double precision default null, lng double precision default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); txt text := btrim(coalesce(body, '')); sz bigint; mime text; new_id uuid;
begin
  if not private.can_see_lost(u, alert) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  if not exists (select 1 from public.lost_pet_alerts a where a.id = alert and private.lost_live(a)) then
    raise exception 'Announcement is closed / Pengumuman sudah ditutup';
  end if;
  if char_length(txt) > 1000 or (txt = '' and photo_path is null and lat is null) then
    raise exception 'Message must be 1-1000 characters / Pesan 1-1000 karakter';
  end if;
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  if photo_path is not null then
    if photo_path not like u::text || '/m/%' or private.lost_media_attached(photo_path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime
      from storage.objects o where o.bucket_id = 'lost-pets' and o.name = photo_path;
    if sz is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
    if mime <> 'image/jpeg' or sz > private.setting('lost_photo_max_bytes') then
      raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
    end if;
    perform private.consume('lost_chat_photo', private.setting('max_lost_chat_photos_per_day'), interval '1 day');
  end if;
  perform private.consume('lost_chat', private.setting('max_lost_chat_per_hour'), interval '1 hour');
  insert into public.lost_pet_messages(alert_id, author, body, photo_path, lat, lng)
  values (alert, u, txt, photo_path, round(lat::numeric, 4), round(lng::numeric, 4))
  returning id into new_id;
  return new_id;
end $$;

-- The newest max_rows (before a time), oldest first. Reading the newest also
-- marks the notification of this chat as read. Hidden ones only for their author.
create or replace function public.lost_pet_messages(
  alert uuid, max_rows int default 50, before timestamptz default null)
returns table(id uuid, author uuid, author_name text, body text, photo_path text,
              lat double precision, lng double precision, created_at timestamptz,
              mine boolean, by_owner boolean, hidden boolean, can_delete boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); owner uuid;
begin
  if not private.can_see_lost(u, lost_pet_messages.alert) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  select a.owner_id into owner from public.lost_pet_alerts a where a.id = lost_pet_messages.alert;
  if lost_pet_messages.before is null then
    update public.notifications n set read_at = now()
     where n.user_id = u and n.kind = 'lost_chat' and n.ref = lost_pet_messages.alert and n.read_at is null;
  end if;
  return query
  select * from (
    select m.id, m.author, p.display_name, m.body, m.photo_path, m.lat, m.lng, m.created_at,
           m.author = u, m.author = owner, m.hidden_at is not null, m.author = u or owner = u
      from public.lost_pet_messages m
      join public.profiles p on p.id = m.author
     where m.alert_id = lost_pet_messages.alert
       and not private.are_blocked(u, m.author)
       and (m.hidden_at is null or m.author = u)
       and (lost_pet_messages.before is null or m.created_at < lost_pet_messages.before)
     order by m.created_at desc
     limit least(greatest(coalesce(lost_pet_messages.max_rows, 50), 1), 200)
  ) x order by x.created_at;
end $$;

-- By the author or the pet's owner. Returns the caller's own photo for the
-- app to remove; a photo of somebody else goes with the daily cleanup.
create or replace function public.delete_lost_pet_message(message uuid) returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); who uuid; path text;
begin
  delete from public.lost_pet_messages m
   where m.id = message
     and (m.author = u or exists (select 1 from public.lost_pet_alerts a where a.id = m.alert_id and a.owner_id = u))
  returning m.author, m.photo_path into who, path;
  if who is null then raise exception 'Message not found / Pesan tidak ditemukan'; end if;
  if who = u and path is not null then return next path; end if;
end $$;

create or replace function public.report_lost_pet_message(message uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); m public.lost_pet_messages; mark text; n int;
begin
  select * into m from public.lost_pet_messages x where x.id = message and x.hidden_at is null;
  if m.id is null or not private.can_see_lost(u, m.alert_id) or private.are_blocked(u, m.author) then
    raise exception 'Message not found / Pesan tidak ditemukan';
  end if;
  if m.author = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[lost pet ' || m.alert_id::text || ' message ' || message::text || '] ';
  insert into public.reports(reporter, target, reason) values (u, m.author, mark || btrim(reason));
  select count(distinct r.reporter) into n from public.reports r
   where r.target = m.author and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('lost_hide_report_count') then
    update public.lost_pet_messages x set hidden_at = now() where x.id = message;
  end if;
end $$;

------------------------------------------------------------------------------
-- 5. Notifications (042 plus the kind lost_chat)
------------------------------------------------------------------------------
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('friend_post', 'community_post', 'community_announcement', 'community_event',
                  'lost_pet', 'sighting', 'lost_chat', 'friend_request', 'friend_accepted'));
alter table private.push_outbox drop constraint if exists push_outbox_kind_check;
alter table private.push_outbox add constraint push_outbox_kind_check
  check (kind in ('message', 'friend_request', 'friend_accepted', 'flash', 'comment', 'sighting', 'lost_chat',
                  'friend_post', 'community_post', 'community_announcement', 'community_event', 'lost_pet'));

create or replace function private.notify_category(kind text) returns text
language sql immutable set search_path = '' as $$
  select case when kind = 'message' then 'chat'
              when kind in ('friend_request', 'friend_accepted') then 'friends'
              when kind = 'flash' then 'flash'
              when kind = 'friend_post' then 'posts'
              when kind in ('community_post', 'community_announcement', 'community_event') then 'community'
              when kind in ('lost_pet', 'sighting', 'lost_chat') then 'lost'
              else 'activity' end
$$;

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
        -- A chat still unread since the last email is not repeated.
        email_due = case when n.read_at is null and p_kind in ('community_post', 'lost_chat')
                         then coalesce(n.email_due, excluded.email_due) else excluded.email_due end,
        emailed_at = case when n.read_at is null and p_kind in ('community_post', 'lost_chat') then n.emailed_at end,
        email_attempts = 0,
        alerted_at = case when p_kind in ('community_post', 'lost_chat') and n.read_at is null
                           and n.alerted_at > now() - make_interval(mins => private.setting(
                                case p_kind when 'lost_chat' then 'notify_lost_chat_gap_minutes'
                                            else 'notify_community_gap_minutes' end)::int)
                          then n.alerted_at else now() end
  returning n.alerted_at = now() into alert;
  return alert and private.push_enqueue(p_user, p_kind, p_actor, p_ref);
end $$;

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
  elsif tg_table_name = 'lost_pet_messages' then
    -- The owner and everybody who wrote in this chat, always in one order.
    select coalesce(bool_or(private.notify(w.person, 'lost_chat', new.author, new.alert_id)), false) into queued
      from (select a.owner_id as person from public.lost_pet_alerts a where a.id = new.alert_id
            union
            select m.author from public.lost_pet_messages m where m.alert_id = new.alert_id and m.hidden_at is null
            order by 1) w
     where w.person <> new.author;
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
  if tg_table_name in ('lost_pet_alerts', 'lost_pet_sightings', 'lost_pet_messages') and private.email_waiting() then
    perform private.notify_poke('send-email');
  end if;
  return null;
exception when others then
  raise warning 'notify_on_event failed: %', sqlerrm;
  return null;
end $$;

drop trigger if exists notify_lost_chat on public.lost_pet_messages;
create trigger notify_lost_chat after insert on public.lost_pet_messages
  for each row execute function private.notify_on_event();

create or replace function private.notification_valid(n public.notifications) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(n.user_id, n.actor_id)
     and case
       when n.kind = 'friend_post' then private.are_friends(n.user_id, n.actor_id) and private.can_see_post(n.user_id, n.ref)
       when n.kind = 'community_post' then private.is_member(n.community_id, n.user_id)
       when n.kind in ('community_announcement', 'community_event') then private.is_member(n.community_id, n.user_id)
              and exists (select 1 from public.community_posts p where p.id = n.ref and to_jsonb(p) ->> 'hidden_at' is null)
       when n.kind in ('lost_pet', 'lost_chat') then private.can_see_lost(n.user_id, n.ref)
       when n.kind = 'sighting' then exists (select 1 from public.lost_pet_alerts a
              where a.id = n.ref and a.owner_id = n.user_id)
       when n.kind = 'friend_request' then coalesce(private.connection_status(n.user_id, n.actor_id) = 'pending', false)
       else private.are_friends(n.user_id, n.actor_id) end
$$;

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
    left join public.lost_pet_alerts l on n.kind in ('lost_pet', 'sighting', 'lost_chat') and l.id = n.ref
    left join public.pets x on x.id = coalesce(l.pet_id, p.pet_id)
   where n.user_id = u and (my_notifications.before is null or n.created_at < my_notifications.before)
     and private.notification_valid(n)
   order by n.created_at desc, n.id desc
   limit least(greatest(coalesce(my_notifications.lim, 40), 1), 100);
end $$;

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
    left join public.lost_pet_alerts l on t.kind in ('lost_pet', 'sighting', 'lost_chat') and l.id = t.ref
    left join public.pets x on x.id = l.pet_id
   group by t.user_id, u.email, e.locale, me.display_name, e.code;
end $$;

------------------------------------------------------------------------------
-- 6. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.send_lost_pet_message(uuid, text, text, double precision, double precision),
  public.lost_pet_messages(uuid, int, timestamptz), public.delete_lost_pet_message(uuid),
  public.report_lost_pet_message(uuid, text), public.admin_orphan_lost_media(int)
from public, anon, authenticated;
grant execute on function
  public.send_lost_pet_message(uuid, text, text, double precision, double precision),
  public.lost_pet_messages(uuid, int, timestamptz), public.delete_lost_pet_message(uuid),
  public.report_lost_pet_message(uuid, text)
to authenticated;
grant execute on function public.admin_orphan_lost_media(int) to service_role;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;

commit;
