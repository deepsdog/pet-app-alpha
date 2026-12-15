-- 018_flash.sql — Version 0.6.5-dev: "Flash" (quick camera photos for friends)
-- and an Instagram-style profile (filter the grid by pet or by videos).
-- Run once AFTER 001-015 and 017 (016 = lost pets may come before or after).
-- Written to be safely re-runnable.
--
-- Flash (Pak D 2026-12-13: "lebih seperti instant, tapi namanya flash"):
-- * A photo taken with the camera right now (the app opens the camera, not the
--   gallery), optional short caption (100), no editing.
-- * Sent to all accepted friends (never blocked users, never strangers).
-- * Disappears for a friend after they have opened it (a 10-minute grace so
--   the picture can finish loading), and for everyone after flash_ttl_hours
--   (24 h). Friends can react with one emoji and reply by chat.
-- * The owner keeps a private archive for flash_archive_days (7) with who saw
--   it and the reactions; then row and file are deleted. The owner can delete
--   (unsend) a Flash at any time.
-- * A friend's Flash can be muted ("Bisukan Flash").
-- * Storage: private bucket "flash", JPEG only, max 1 MB per photo. Checked in
--   the storage INSERT policy itself (unattached files, uploads per hour,
--   per-account and project budgets), like pet-posts since 015.
-- * Leftovers and expired archives are deleted by the app (own files) and by
--   the daily Edge Function cleanup-post-media (all users).
begin;

insert into private.settings(key, value, note) values
  ('flash_max_bytes',          1048576, 'Max size of one Flash photo (bytes). The app sends ~1080 px JPEG (~200-400 KB).'),
  ('flash_ttl_hours',          24,      'Hours a Flash stays visible to friends (if they have not opened it).'),
  ('flash_view_grace_minutes', 10,      'Minutes a friend can still load a Flash after opening it.'),
  ('flash_archive_days',       7,       'Days the owner keeps a Flash in their private archive before it is deleted.'),
  ('max_flash_per_day',        30,      'Flash photos per account per 24 h.'),
  ('flash_pending_max',        3,       'Files in the flash bucket per account not (yet) attached to a Flash.'),
  ('flash_uploads_per_hour',   20,      'Files uploaded to the flash bucket per account per hour.'),
  ('max_flash_storage_mb_user', 30,     'Total Flash photos per account (MB), archive included.'),
  ('max_flash_storage_mb_total', 100,   'Total of all Flash photos (MB). Free plan = 1 GB for everything.'),
  ('max_flash_reactions_per_hour', 200, 'Flash reactions per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.flashes(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  media_path text not null unique,
  size_bytes bigint not null default 0 check (size_bytes >= 0),
  caption text check (caption is null or (char_length(caption) <= 100 and caption !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  check (media_path like owner_id::text || '/f/%'),
  check (expires_at > created_at)
);
create index if not exists flashes_owner on public.flashes(owner_id, created_at desc);
create index if not exists flashes_expires on public.flashes(expires_at);

-- One row per friend who opened a Flash; reaction is optional.
create table if not exists public.flash_views(
  flash_id uuid not null references public.flashes(id) on delete cascade,
  viewer uuid not null references public.profiles(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  reaction text check (reaction is null or reaction in ('love', 'haha', 'wow', 'sad', 'paw')),
  primary key (flash_id, viewer)
);
create index if not exists flash_views_viewer on public.flash_views(viewer);

-- user_id does not want to see muted's Flash.
create table if not exists public.flash_mutes(
  user_id uuid not null references public.profiles(id) on delete cascade,
  muted uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, muted),
  check (user_id <> muted)
);

alter table public.flashes enable row level security;
alter table public.flash_views enable row level security;
alter table public.flash_mutes enable row level security;
revoke all on public.flashes, public.flash_views, public.flash_mutes from anon, authenticated;

drop trigger if exists tolak_kata_kasar on public.flashes;
create trigger tolak_kata_kasar before insert or update on public.flashes
  for each row execute function private.tolak_kata_kasar('caption:teks');

------------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------------
create or replace function private.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.connections c
                  where c.status = 'accepted'
                    and ((c.sender = a and c.receiver = b) or (c.sender = b and c.receiver = a)))
$$;

-- May viewer still see flash f (not counting the "already opened" rule)?
create or replace function private.flash_open_for(viewer uuid, owner uuid, expires timestamptz) returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer is not null and viewer <> owner
     and expires > now()
     and private.are_friends(viewer, owner)
     and not private.are_blocked(viewer, owner)
$$;

create or replace function private.flash_bucket_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'flash'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

------------------------------------------------------------------------------
-- 3. Bucket and storage policies
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('flash', 'flash', false, 1048576, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Read: own files; a friend's Flash until it expires, and only until shortly
-- after the friend opened it.
create or replace function public.can_read_flash_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (
            select 1 from public.flashes f
             where f.media_path = p_name
               and private.flash_open_for(auth.uid(), f.owner_id, f.expires_at)
               and not exists (
                 select 1 from public.flash_views v
                  where v.flash_id = f.id and v.viewer = auth.uid()
                    and v.viewed_at < now() - make_interval(mins => private.setting('flash_view_grace_minutes')::int))))
$$;

create or replace function private.can_upload_flash_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] is distinct from 'f' then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'flash' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.flashes f where f.media_path = o.name);
  if pending >= private.setting('flash_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'flash' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  if recent >= private.setting('flash_uploads_per_hour') then return false; end if;
  if private.flash_bucket_bytes(u) >= private.setting('max_flash_storage_mb_user') * 1048576 then return false; end if;
  if private.flash_bucket_bytes(null) >= private.setting('max_flash_storage_mb_total') * 1048576 then return false; end if;
  return true;
end $$;

create or replace function public.can_upload_flash_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.can_upload_flash_media(p_name)
$$;

drop policy if exists flash_read on storage.objects;
drop policy if exists flash_insert on storage.objects;
drop policy if exists flash_delete on storage.objects;
create policy flash_read on storage.objects for select to authenticated
  using (bucket_id = 'flash' and public.can_read_flash_media(name));
create policy flash_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'flash' and public.can_upload_flash_media(name));
create policy flash_delete on storage.objects for delete to authenticated
  using (bucket_id = 'flash' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 4. Send, delete, clean up
------------------------------------------------------------------------------
create or replace function public.create_flash(media_path text, caption text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; new_id uuid; cap text := nullif(btrim(caption), '');
begin
  if media_path is null or media_path not like u::text || '/f/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.flashes f where f.media_path = create_flash.media_path) then
    raise exception 'File already sent / Berkas sudah dikirim';
  end if;
  if cap is not null and char_length(cap) > 100 then
    raise exception 'Caption max 100 characters / Keterangan maksimal 100 karakter';
  end if;
  select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
         lower(coalesce(o.metadata ->> 'mimetype', ''))
    into m_size, m_mime
    from storage.objects o where o.bucket_id = 'flash' and o.name = create_flash.media_path;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
  if m_size > private.setting('flash_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;

  perform pg_advisory_xact_lock(hashtextextended('flash_budget', 0));
  if private.flash_bucket_bytes(u) > private.setting('max_flash_storage_mb_user') * 1048576 then
    raise exception 'Your Flash storage is full; delete old Flash first / Ruang Flash Anda penuh; hapus Flash lama dulu';
  end if;
  if private.flash_bucket_bytes(null) > private.setting('max_flash_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;
  perform private.consume('flash', private.setting('max_flash_per_day'), interval '1 day');
  insert into public.flashes(owner_id, media_path, size_bytes, caption, expires_at)
  values (u, media_path, greatest(m_size, 0), cap,
          now() + make_interval(hours => private.setting('flash_ttl_hours')::int))
  returning id into new_id;
  return new_id;
end $$;

-- Owner deletes (unsends) a Flash; returns the file path for the app to remove.
create or replace function public.delete_flash(flash uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); m text;
begin
  delete from public.flashes f where f.id = flash and f.owner_id = u returning f.media_path into m;
  if m is null then raise exception 'Flash not found / Flash tidak ditemukan'; end if;
  return m;
end $$;

-- Own files to remove: Flash past the archive period (rows deleted here) and
-- files that belong to no Flash and are older than 1 hour.
create or replace function public.my_flash_cleanup() returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  with gone as (
    delete from public.flashes f
     where f.owner_id = u
       and f.created_at < now() - make_interval(days => private.setting('flash_archive_days')::int)
    returning f.media_path)
  select g.media_path from gone g
  union
  (select o.name from storage.objects o
    where o.bucket_id = 'flash'
      and (storage.foldername(o.name))[1] = u::text
      and o.created_at < now() - interval '1 hour'
      and not exists (select 1 from public.flashes f where f.media_path = o.name)
    order by o.created_at
    limit 50);
end $$;

-- Same for all users, for the daily Edge Function (service role only).
create or replace function public.admin_flash_cleanup(lim int default 500) returns setof text
language plpgsql security definer set search_path = '' as $$
begin
  return query
  with gone as (
    delete from public.flashes f
     where f.id in (select x.id from public.flashes x
                     where x.created_at < now() - make_interval(days => private.setting('flash_archive_days')::int)
                     order by x.created_at
                     limit least(greatest(coalesce(lim, 500), 1), 1000))
    returning f.media_path)
  select g.media_path from gone g
  union
  (select o.name from storage.objects o
    where o.bucket_id = 'flash'
      and o.created_at < now() - interval '1 day'
      and not exists (select 1 from public.flashes f where f.media_path = o.name)
    order by o.created_at
    limit least(greatest(coalesce(lim, 500), 1), 1000));
end $$;

------------------------------------------------------------------------------
-- 5. Reading
------------------------------------------------------------------------------
-- Friends with at least one Flash I have not opened yet (the circles above
-- the feed), newest first. Muted friends are left out.
create or replace function public.flash_tray()
returns table(owner_id uuid, owner_name text, owner_avatar text, unseen bigint, latest_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.owner_id, o.display_name, o.avatar_path, count(*), max(f.created_at)
    from public.flashes f
    join public.profiles o on o.id = f.owner_id
   where private.flash_open_for(u, f.owner_id, f.expires_at)
     and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = u)
     and not exists (select 1 from public.flash_mutes m where m.user_id = u and m.muted = f.owner_id)
   group by f.owner_id, o.display_name, o.avatar_path
   order by max(f.created_at) desc
   limit 100;
end $$;

-- One friend's unopened Flash, oldest first (media path comes from open_flash).
create or replace function public.friend_flashes(owner uuid)
returns table(id uuid, caption text, created_at timestamptz, expires_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.id, f.caption, f.created_at, f.expires_at
    from public.flashes f
   where f.owner_id = owner
     and private.flash_open_for(u, f.owner_id, f.expires_at)
     and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = u)
   order by f.created_at, f.id
   limit 50;
end $$;

-- Marks a Flash as opened and returns its file path. After this, the friend
-- can load the picture for flash_view_grace_minutes, then it is gone for them.
create or replace function public.open_flash(flash uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); f record; seen timestamptz;
begin
  select x.id, x.owner_id, x.media_path, x.expires_at into f from public.flashes x where x.id = flash;
  if f.id is null or not private.flash_open_for(u, f.owner_id, f.expires_at) then
    raise exception 'Flash not available / Flash tidak tersedia';
  end if;
  select v.viewed_at into seen from public.flash_views v where v.flash_id = flash and v.viewer = u;
  if seen is not null and seen < now() - make_interval(mins => private.setting('flash_view_grace_minutes')::int) then
    raise exception 'Flash already seen / Flash sudah dilihat';
  end if;
  insert into public.flash_views(flash_id, viewer) values (flash, u) on conflict do nothing;
  return f.media_path;
end $$;

-- A friend who opened a Flash reacts (null removes the reaction).
create or replace function public.react_flash(flash uuid, reaction text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if reaction is not null and reaction not in ('love', 'haha', 'wow', 'sad', 'paw') then
    raise exception 'Invalid reaction / Reaksi tidak valid';
  end if;
  if not exists (select 1 from public.flashes f where f.id = flash
                  and f.owner_id <> u and private.are_friends(u, f.owner_id)
                  and not private.are_blocked(u, f.owner_id)) then
    raise exception 'Flash not available / Flash tidak tersedia';
  end if;
  perform private.consume('flash_reaction', private.setting('max_flash_reactions_per_hour'), interval '1 hour');
  update public.flash_views v set reaction = react_flash.reaction where v.flash_id = flash and v.viewer = u;
  if not found then raise exception 'Open the Flash first / Buka Flash dulu'; end if;
end $$;

-- My own Flash (archive), newest first, with view and reaction counts.
create or replace function public.my_flashes()
returns table(id uuid, media_path text, caption text, created_at timestamptz, expires_at timestamptz,
              views bigint, reactions bigint)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select f.id, f.media_path, f.caption, f.created_at, f.expires_at,
         (select count(*) from public.flash_views v where v.flash_id = f.id),
         (select count(*) from public.flash_views v where v.flash_id = f.id and v.reaction is not null)
    from public.flashes f
   where f.owner_id = u
     and f.created_at >= now() - make_interval(days => private.setting('flash_archive_days')::int)
   order by f.created_at desc, f.id
   limit 200;
end $$;

-- Who opened my Flash, and their reaction (owner only).
create or replace function public.flash_viewers(flash uuid)
returns table(viewer uuid, display_name text, avatar_path text, viewed_at timestamptz, reaction text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.flashes f where f.id = flash and f.owner_id = u) then
    raise exception 'Flash not found / Flash tidak ditemukan';
  end if;
  return query
  select v.viewer, o.display_name, o.avatar_path, v.viewed_at, v.reaction
    from public.flash_views v
    join public.profiles o on o.id = v.viewer
   where v.flash_id = flash and not private.are_blocked(u, v.viewer)
   order by v.viewed_at desc;
end $$;

-- For the profile header ring: unopened Flash of target and whether I muted them.
create or replace function public.flash_status(target uuid)
returns table(unseen bigint, muted boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query select
    (select count(*) from public.flashes f
      where f.owner_id = target
        and private.flash_open_for(u, f.owner_id, f.expires_at)
        and not exists (select 1 from public.flash_views v where v.flash_id = f.id and v.viewer = u)),
    exists (select 1 from public.flash_mutes m where m.user_id = u and m.muted = target);
end $$;

create or replace function public.set_flash_mute(target uuid, mute boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if mute then
    insert into public.flash_mutes(user_id, muted) values (u, target) on conflict do nothing;
  else
    delete from public.flash_mutes m where m.user_id = u and m.muted = target;
  end if;
end $$;

------------------------------------------------------------------------------
-- 6. Profile grid: optional filter by pet ("sorotan" circles) and by videos.
------------------------------------------------------------------------------
drop function if exists public.profile_posts(uuid, timestamptz, int);
create or replace function public.profile_posts(target uuid, before timestamptz default null, lim int default 30,
                                                only_pet uuid default null, only_kind text default null)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where p.owner_id = target
       and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)
       and (before is null or p.created_at < before)
       and (only_pet is null or p.pet_id = only_pet)
       and (only_kind is null or p.kind = only_kind)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 60)));
end $$;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_flash_media(text),
  public.can_upload_flash_media(text),
  public.create_flash(text, text),
  public.delete_flash(uuid),
  public.my_flash_cleanup(),
  public.admin_flash_cleanup(int),
  public.flash_tray(),
  public.friend_flashes(uuid),
  public.open_flash(uuid),
  public.react_flash(uuid, text),
  public.my_flashes(),
  public.flash_viewers(uuid),
  public.flash_status(uuid),
  public.set_flash_mute(uuid, boolean),
  public.profile_posts(uuid, timestamptz, int, uuid, text)
from public, anon;
grant execute on function
  public.can_read_flash_media(text),
  public.can_upload_flash_media(text),
  public.create_flash(text, text),
  public.delete_flash(uuid),
  public.my_flash_cleanup(),
  public.flash_tray(),
  public.friend_flashes(uuid),
  public.open_flash(uuid),
  public.react_flash(uuid, text),
  public.my_flashes(),
  public.flash_viewers(uuid),
  public.flash_status(uuid),
  public.set_flash_mute(uuid, boolean),
  public.profile_posts(uuid, timestamptz, int, uuid, text)
to authenticated;
revoke all on function public.admin_flash_cleanup(int) from authenticated;
grant execute on function public.admin_flash_cleanup(int) to service_role;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;
