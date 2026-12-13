-- 016_lost_pets.sql — Version 0.6.3-dev: lost-pet announcements
-- ("Pengumuman pet hilang"). Run once AFTER 001-015. Safe to re-run.
--
-- Rules
-- * An owner announces one of their OWN pets as lost: photo (optional),
--   last-seen area, time, description and (optional, opt-in) a WhatsApp/phone
--   number. At most lost_max_active (3) active announcements per account,
--   lost_max_per_day (5) new ones per 24 h.
-- * Location privacy (in line with 013_map_privacy): the last-seen point is
--   stored only as the centre of a ~220 m grid cell (0.002°) and shown as an
--   area, never a point. The owner's own shared map position is never used
--   or revealed. Distances are rounded up to 0.5 km steps.
-- * Who sees an active announcement: every signed-in user whose search point
--   (device location sent once, snapped server-side to ~1.1 km and NOT
--   stored, or their shared map area) is within lost_radius_km (10 km), plus
--   the owner's friends at any distance. Never blocked users.
-- * "Saya melihatnya" (sightings) go to the owner only; a sighting location
--   is snapped to ~110 m. The reporter may add a contact number.
-- * Reports: after lost_hide_report_count (3) different TRUSTED reporters
--   (015 rule: account >= report_trust_min_days old with a pet) the
--   announcement is hidden until an administrator reviews it.
-- * Direct uploads to the bucket are limited like 015 does for pet-posts:
--   at most lost_pending_max files without an announcement and
--   lost_uploads_per_hour uploads per account.
-- * Found/closed announcements disappear for everyone else immediately and
--   are deleted with their sightings after lost_keep_days (30); active ones
--   expire after lost_active_days (30) unless the owner extends them.
-- * All access goes through the RPCs below; the tables have RLS on and no
--   client policies.
begin;

insert into private.settings(key, value, note) values
  ('lost_radius_km',          10,      'Active lost-pet announcements are shown to users within this distance (km).'),
  ('lost_max_active',         3,       'Active lost-pet announcements per account.'),
  ('lost_max_per_day',        5,       'New lost-pet announcements per account per 24 h.'),
  ('lost_active_days',        30,      'An announcement expires after this many days unless extended.'),
  ('lost_keep_days',          30,      'Found/closed/expired announcements are deleted after this many days.'),
  ('lost_photo_max_bytes',    3145728, 'Max size of the announcement photo (bytes).'),
  ('max_lost_search_per_hour', 120,    'lost_pets_near calls per account per hour.'),
  ('max_sightings_per_hour',  20,      'Sightings ("Saya melihatnya") per account per hour.'),
  ('lost_hide_report_count',  3,       'Different trusted reporters before an announcement is hidden pending review.'),
  ('lost_pending_max',        3,       'Photos in lost-pets not (yet) attached to an announcement, per account.'),
  ('lost_uploads_per_hour',   6,       'Photo uploads to lost-pets per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.lost_pet_alerts(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  pet_id uuid not null references public.pets(id) on delete cascade,
  photo_path text unique check (photo_path is null or photo_path like owner_id::text || '/l/%'),
  area extensions.geography(Point, 4326) not null,
  area_text text not null check (char_length(btrim(area_text)) between 3 and 120
                                 and area_text !~ '[\x00-\x1F]'),
  last_seen_at timestamptz not null,
  description text check (description is null or (char_length(description) <= 500
                          and description !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]')),
  contact_phone text check (contact_phone is null or contact_phone ~ '^\+?[0-9]{8,15}$'),
  status text not null default 'active' check (status in ('active', 'found', 'closed')),
  resolved_at timestamptz,
  expires_at timestamptz not null default now() + interval '30 days',
  hidden_at timestamptz,
  hidden_reason text,
  created_at timestamptz not null default now()
);
create index if not exists lost_pet_alerts_owner on public.lost_pet_alerts(owner_id, created_at desc);
create index if not exists lost_pet_alerts_area on public.lost_pet_alerts using gist(area)
  where status = 'active' and hidden_at is null;

create table if not exists public.lost_pet_sightings(
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.lost_pet_alerts(id) on delete cascade,
  reporter uuid not null references public.profiles(id) on delete cascade,
  note text not null check (char_length(btrim(note)) between 1 and 300
                            and note !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]'),
  area extensions.geography(Point, 4326),
  contact_phone text check (contact_phone is null or contact_phone ~ '^\+?[0-9]{8,15}$'),
  seen_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index if not exists lost_pet_sightings_alert on public.lost_pet_sightings(alert_id, created_at desc);

create table if not exists public.lost_pet_reports(
  alert_id uuid not null references public.lost_pet_alerts(id) on delete cascade,
  reporter uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('fake', 'not_pet', 'spam', 'other')),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  primary key (alert_id, reporter)
);

alter table public.lost_pet_alerts enable row level security;
alter table public.lost_pet_sightings enable row level security;
alter table public.lost_pet_reports enable row level security;
revoke all on public.lost_pet_alerts, public.lost_pet_sightings, public.lost_pet_reports
  from anon, authenticated;

------------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------------
-- Phone/WhatsApp number as digits with optional leading +; '' → null.
-- Indonesian 08xx numbers are kept as typed (the app builds the wa.me link).
create or replace function private.clean_phone(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare d text;
begin
  if p is null or btrim(p) = '' then return null; end if;
  d := regexp_replace(btrim(p), '[\s\-().]', '', 'g');
  if d !~ '^\+?[0-9]{8,15}$' then
    raise exception 'Invalid phone number / Nomor telepon tidak valid';
  end if;
  return d;
end $$;

-- Active and visible to others (not hidden, not expired).
create or replace function private.lost_live(a public.lost_pet_alerts) returns boolean
language sql stable set search_path = '' as $$
  select a.status = 'active' and a.hidden_at is null and a.expires_at > now()
$$;

-- May viewer open announcement a? Owner always; others: live and not blocked.
-- (The id is only handed out by lost_pets_near, which applies the distance rule.)
create or replace function private.can_see_lost(viewer uuid, alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer is not null and exists (
    select 1 from public.lost_pet_alerts a
     where a.id = alert
       and (a.owner_id = viewer
            or (private.lost_live(a) and not private.are_blocked(viewer, a.owner_id))))
$$;

-- Deletes resolved/expired announcements past the keep period.
create or replace function private.purge_lost() returns void
language sql security definer set search_path = '' as $$
  delete from public.lost_pet_alerts a
   where (a.status <> 'active' and a.resolved_at < now() - make_interval(days => private.setting('lost_keep_days')::int))
      or (a.status = 'active' and a.expires_at < now() - make_interval(days => private.setting('lost_keep_days')::int));
$$;

------------------------------------------------------------------------------
-- 3. Bucket and storage policies (photo under <owner_id>/l/...)
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('lost-pets', 'lost-pets', false, 3145728, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.can_read_lost_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.lost_pet_alerts a
                      where a.photo_path = p_name and private.can_see_lost(auth.uid(), a.id)))
$$;

-- Storage INSERT check (same idea as 015 for pet-posts): own folder <uid>/l/,
-- few unattached files, limited uploads per hour.
create or replace function private.can_upload_lost_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] is distinct from 'l' then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.lost_pet_alerts a where a.photo_path = o.name);
  if pending >= private.setting('lost_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'lost-pets' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  return recent < private.setting('lost_uploads_per_hour');
end $$;

create or replace function public.can_upload_lost_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.can_upload_lost_media(p_name)
$$;

drop policy if exists lost_pets_read on storage.objects;
drop policy if exists lost_pets_insert on storage.objects;
drop policy if exists lost_pets_delete on storage.objects;
create policy lost_pets_read on storage.objects for select to authenticated
  using (bucket_id = 'lost-pets' and public.can_read_lost_media(name));
create policy lost_pets_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'lost-pets' and public.can_upload_lost_media(name));
create policy lost_pets_delete on storage.objects for delete to authenticated
  using (bucket_id = 'lost-pets' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 4. Owner actions
------------------------------------------------------------------------------
create or replace function public.create_lost_pet_alert(
  pet uuid, lat double precision, lng double precision, area_text text,
  last_seen_at timestamptz, description text default null,
  contact_phone text default null, photo_path text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  t text := btrim(area_text); d text := nullif(btrim(description), '');
  ph text := private.clean_phone(contact_phone);
  sz bigint; mime text; new_id uuid;
begin
  if not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if lat is null or lng is null or not (lat between -90 and 90 and lng between -180 and 180) then
    raise exception 'Choose where the pet was last seen / Pilih lokasi terakhir terlihat';
  end if;
  if t is null or char_length(t) not between 3 and 120 then
    raise exception 'Describe the area (3-120 characters) / Tulis nama area (3-120 karakter)';
  end if;
  if last_seen_at is null or last_seen_at > now() + interval '1 hour' or last_seen_at < now() - interval '30 days' then
    raise exception 'Last-seen time must be within the last 30 days / Waktu terakhir terlihat harus dalam 30 hari terakhir';
  end if;
  if d is not null and char_length(d) > 500 then
    raise exception 'Description max 500 characters / Keterangan maksimal 500 karakter';
  end if;
  if exists (select 1 from public.lost_pet_alerts a where a.pet_id = pet and a.status = 'active' and a.expires_at > now()) then
    raise exception 'This pet already has an active announcement / Hewan ini sudah punya pengumuman aktif';
  end if;
  if (select count(*) from public.lost_pet_alerts a
       where a.owner_id = u and a.status = 'active' and a.expires_at > now()) >= private.setting('lost_max_active') then
    raise exception 'Too many active announcements / Terlalu banyak pengumuman aktif';
  end if;
  if photo_path is not null then
    if photo_path not like u::text || '/l/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime
      from storage.objects o where o.bucket_id = 'lost-pets' and o.name = photo_path;
    if sz is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
    if mime <> 'image/jpeg' or sz > private.setting('lost_photo_max_bytes') then
      raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
    end if;
    if exists (select 1 from public.lost_pet_alerts a where a.photo_path = create_lost_pet_alert.photo_path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
  end if;
  perform private.consume('lost_alert', private.setting('lost_max_per_day'), interval '1 day');
  perform private.purge_lost();
  insert into public.lost_pet_alerts(owner_id, pet_id, photo_path, area, area_text, last_seen_at,
                                     description, contact_phone, expires_at)
  values (u, pet, photo_path,
          private.point(private.snap(lat, 0.002, 90), private.snap(lng, 0.002, 180)),
          t, least(last_seen_at, now()), d, ph,
          now() + make_interval(days => private.setting('lost_active_days')::int))
  returning id into new_id;
  return new_id;
end $$;

-- Owner edits the texts and contact (area and time stay as announced).
create or replace function public.update_lost_pet_alert(alert uuid, area_text text, description text,
                                                        contact_phone text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); t text := btrim(area_text); d text := nullif(btrim(description), '');
        ph text := private.clean_phone(contact_phone);
begin
  if t is null or char_length(t) not between 3 and 120 then
    raise exception 'Describe the area (3-120 characters) / Tulis nama area (3-120 karakter)';
  end if;
  if d is not null and char_length(d) > 500 then
    raise exception 'Description max 500 characters / Keterangan maksimal 500 karakter';
  end if;
  update public.lost_pet_alerts a set area_text = t, description = d, contact_phone = ph
   where a.id = alert and a.owner_id = u;
  if not found then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
end $$;

-- 'found' = pet is home; 'closed' = withdrawn. Hidden from others at once.
create or replace function public.resolve_lost_pet_alert(alert uuid, outcome text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if outcome not in ('found', 'closed') then raise exception 'Invalid choice / Pilihan tidak valid'; end if;
  update public.lost_pet_alerts a set status = outcome, resolved_at = now()
   where a.id = alert and a.owner_id = u and a.status = 'active';
  if not found then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
end $$;

-- Another lost_active_days from now (also revives an expired announcement).
create or replace function public.extend_lost_pet_alert(alert uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.lost_pet_alerts a
     set expires_at = now() + make_interval(days => private.setting('lost_active_days')::int)
   where a.id = alert and a.owner_id = u and a.status = 'active';
  if not found then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
end $$;

-- Deletes the announcement and its sightings; returns the photo path for
-- the app to remove from storage (leftovers: my_orphan_lost_media).
create or replace function public.delete_lost_pet_alert(alert uuid) returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); p text; n int;
begin
  delete from public.lost_pet_alerts a where a.id = alert and a.owner_id = u returning a.photo_path into p;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
  if p is not null then return next p; end if;
end $$;

create or replace function public.my_orphan_lost_media() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '1 hour'
     and not exists (select 1 from public.lost_pet_alerts a where a.photo_path = o.name)
   order by o.created_at
   limit 50
$$;

create or replace view private.lost_pets_orphans as
  select o.name, o.created_at
    from storage.objects o
   where o.bucket_id = 'lost-pets'
     and o.created_at < now() - interval '1 day'
     and not exists (select 1 from public.lost_pet_alerts a where a.photo_path = o.name);

------------------------------------------------------------------------------
-- 5. Reading
------------------------------------------------------------------------------
drop function if exists public.lost_pets_near(double precision, double precision);
drop function if exists public.lost_pet_alert(uuid);

-- Rows as the viewer sees them. distance_km is from the (snapped) search
-- point, rounded UP to 0.5 km; null when there is no search point.
create or replace function private.lost_rows(viewer uuid, ids uuid[], origin extensions.geography)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select a.id, a.owner_id, o.display_name, a.pet_id, x.name, x.species, x.breed, a.photo_path,
         extensions.st_y(a.area::extensions.geometry), extensions.st_x(a.area::extensions.geometry),
         a.area_text, a.last_seen_at, a.description, a.contact_phone, a.status, a.expires_at, a.created_at,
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

-- Own announcements (last lost_keep_days), friends' live ones at any
-- distance and live ones within lost_radius_km of the search point. The
-- point is the device location (lat/lng, snapped to ~1.1 km, not stored) or,
-- when null, the caller's shared map area; without either only own and
-- friends' announcements are returned.
create or replace function public.lost_pets_near(lat double precision default null, lng double precision default null)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  origin extensions.geography;
  r double precision := private.setting('lost_radius_km') * 1000;
begin
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  perform private.consume('lost_search', private.setting('max_lost_search_per_hour'), interval '1 hour');
  perform private.purge_lost();
  origin := case when lat is not null
                 then private.point(private.snap(lat, 0.01, 90), private.snap(lng, 0.01, 180))
                 else private.my_position(u) end;
  return query
  select * from private.lost_rows(u, array(
    select a.id from public.lost_pet_alerts a
     where a.owner_id = u
        or (private.lost_live(a)
            and not private.are_blocked(u, a.owner_id)
            and (private.connection_status(u, a.owner_id) = 'accepted'
                 or (origin is not null and extensions.st_dwithin(origin, a.area, r))))
     order by (a.owner_id = u) desc, a.last_seen_at desc
     limit 60), origin);
end $$;

create or replace function public.lost_pet_alert(alert uuid)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_lost(u, alert) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  return query select * from private.lost_rows(u, array[alert], private.my_position(u));
end $$;

------------------------------------------------------------------------------
-- 6. Sightings and reports
------------------------------------------------------------------------------
create or replace function public.add_lost_pet_sighting(
  alert uuid, note text, lat double precision default null, lng double precision default null,
  contact_phone text default null, seen_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); n text := btrim(note); ph text := private.clean_phone(contact_phone);
        owner uuid; new_id uuid;
begin
  if not private.can_see_lost(u, alert) then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
  select a.owner_id into owner from public.lost_pet_alerts a where a.id = alert;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if not exists (select 1 from public.lost_pet_alerts a where a.id = alert and private.lost_live(a)) then
    raise exception 'Announcement is closed / Pengumuman sudah ditutup';
  end if;
  if n is null or char_length(n) not between 1 and 300 then
    raise exception 'Note 1-300 characters / Catatan 1-300 karakter';
  end if;
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  if seen_at is not null and (seen_at > now() + interval '1 hour' or seen_at < now() - interval '30 days') then
    raise exception 'Invalid time / Waktu tidak valid';
  end if;
  perform private.consume('lost_sighting', private.setting('max_sightings_per_hour'), interval '1 hour');
  insert into public.lost_pet_sightings(alert_id, reporter, note, area, contact_phone, seen_at)
  values (alert, u, n,
          case when lat is not null then private.point(private.snap(lat, 0.001, 90), private.snap(lng, 0.001, 180)) end,
          ph, least(coalesce(seen_at, now()), now()))
  returning id into new_id;
  return new_id;
end $$;

-- Owner only: every sighting of their announcement, newest first.
create or replace function public.lost_pet_sightings(alert uuid)
returns table(id uuid, reporter_id uuid, reporter_name text, note text, lat double precision,
              lng double precision, contact_phone text, seen_at timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.lost_pet_alerts a where a.id = alert and a.owner_id = u) then
    raise exception 'Announcement not found / Pengumuman tidak ditemukan';
  end if;
  return query
  select s.id, s.reporter, o.display_name, s.note,
         extensions.st_y(s.area::extensions.geometry), extensions.st_x(s.area::extensions.geometry),
         s.contact_phone, s.seen_at, s.created_at
    from public.lost_pet_sightings s
    join public.profiles o on o.id = s.reporter
   where s.alert_id = alert and not private.are_blocked(u, s.reporter)
   order by s.created_at desc
   limit 200;
end $$;

create or replace function public.report_lost_pet_alert(alert uuid, category text, note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; n int;
begin
  if not private.can_see_lost(u, alert) then raise exception 'Announcement not found / Pengumuman tidak ditemukan'; end if;
  select a.owner_id into owner from public.lost_pet_alerts a where a.id = alert;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if category not in ('fake', 'not_pet', 'spam', 'other') then raise exception 'Choose a reason / Pilih alasan'; end if;
  if note is not null and char_length(note) > 500 then raise exception 'Note max 500 characters / Catatan maks. 500 karakter'; end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.lost_pet_reports(alert_id, reporter, category, note)
  values (alert, u, category, nullif(btrim(note), ''))
  on conflict (alert_id, reporter) do update set category = excluded.category, note = excluded.note, created_at = now();
  insert into public.reports(reporter, target, reason)
  values (u, owner, '[lost pet ' || alert::text || '] ' || category || coalesce(': ' || nullif(btrim(note), ''), ''));
  select count(*) into n from public.lost_pet_reports r
   where r.alert_id = alert and private.trusted_reporter(r.reporter);
  if n >= private.setting('lost_hide_report_count') then
    update public.lost_pet_alerts a set hidden_at = coalesce(a.hidden_at, now()), hidden_reason = 'reports'
     where a.id = alert;
  end if;
end $$;

-- Admin review queue (Dashboard > SQL Editor):
--   select * from private.lost_pets_review;
--   restore: update public.lost_pet_alerts set hidden_at = null, hidden_reason = null where id = '...';
--   remove:  delete from public.lost_pet_alerts where id = '...';
create or replace view private.lost_pets_review as
  select a.id, a.owner_id, o.display_name, a.area_text, a.status, a.photo_path, a.description,
         a.hidden_at, count(r.*) as reports,
         count(r.*) filter (where private.trusted_reporter(r.reporter)) as trusted_reports, string_agg(distinct r.category, ', ') as categories,
         max(r.created_at) as last_report
    from public.lost_pet_alerts a
    join public.profiles o on o.id = a.owner_id
    left join public.lost_pet_reports r on r.alert_id = a.id
   group by a.id, o.display_name
  having count(r.*) > 0 or a.hidden_at is not null
   order by max(r.created_at) desc nulls last;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_lost_media(text),
  public.can_upload_lost_media(text),
  public.create_lost_pet_alert(uuid, double precision, double precision, text, timestamptz, text, text, text),
  public.update_lost_pet_alert(uuid, text, text, text),
  public.resolve_lost_pet_alert(uuid, text),
  public.extend_lost_pet_alert(uuid),
  public.delete_lost_pet_alert(uuid),
  public.my_orphan_lost_media(),
  public.lost_pets_near(double precision, double precision),
  public.lost_pet_alert(uuid),
  public.add_lost_pet_sighting(uuid, text, double precision, double precision, text, timestamptz),
  public.lost_pet_sightings(uuid),
  public.report_lost_pet_alert(uuid, text, text)
from public, anon;
grant execute on function
  public.can_read_lost_media(text),
  public.can_upload_lost_media(text),
  public.create_lost_pet_alert(uuid, double precision, double precision, text, timestamptz, text, text, text),
  public.update_lost_pet_alert(uuid, text, text, text),
  public.resolve_lost_pet_alert(uuid, text),
  public.extend_lost_pet_alert(uuid),
  public.delete_lost_pet_alert(uuid),
  public.my_orphan_lost_media(),
  public.lost_pets_near(double precision, double precision),
  public.lost_pet_alert(uuid),
  public.add_lost_pet_sighting(uuid, text, double precision, double precision, text, timestamptz),
  public.lost_pet_sightings(uuid),
  public.report_lost_pet_alert(uuid, text, text)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

-- Kata kasar (017): when 017 already ran before this file, install its
-- triggers here too (017 installs them itself when 016 ran first).
do $kk$ begin
  if to_regprocedure('private.tolak_kata_kasar()') is not null then
    execute 'drop trigger if exists tolak_kata_kasar on public.lost_pet_alerts';
    execute $t$create trigger tolak_kata_kasar before insert or update on public.lost_pet_alerts for each row execute function private.tolak_kata_kasar('area_text:teks', 'description:teks')$t$;
    execute 'drop trigger if exists tolak_kata_kasar on public.lost_pet_sightings';
    execute $t$create trigger tolak_kata_kasar before insert or update on public.lost_pet_sightings for each row execute function private.tolak_kata_kasar('note:teks')$t$;
  end if;
end $kk$;

commit;
