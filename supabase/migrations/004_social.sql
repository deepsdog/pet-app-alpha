-- 004_social.sql — Version 0.4.0-dev: owner profile, pet showcase with photos,
-- friend requests and 1:1 chat between accepted friends.
-- Run once AFTER 001, 002 and 003. Written to be safely re-runnable.
-- Privacy rules: a profile, its pets and photos are visible only to the owner,
-- accepted/pending friends, or signed-in users who currently share an area
-- within 50 km of the owner's shared area; never to blocked users. Chat only
-- between accepted friends. No location data in any of these objects.
begin;

insert into private.settings(key, value, note) values
  ('max_connection_requests_per_day', 30, 'Friend requests per account per 24 h.'),
  ('max_messages_per_hour', 300, 'Chat messages per account per hour.'),
  ('profile_view_radius_km', 50, 'Max distance between shared areas for viewing a non-friend profile.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Profile and pet showcase fields
------------------------------------------------------------------------------
alter table public.profiles add column if not exists bio text;
alter table public.profiles add column if not exists avatar_path text;
alter table public.pets add column if not exists bio text;
alter table public.pets add column if not exists photo_path text;
alter table public.messages add column if not exists read_at timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'profiles_bio_len') then
    alter table public.profiles add constraint profiles_bio_len check (bio is null or char_length(bio) <= 300);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'pets_bio_len') then
    alter table public.pets add constraint pets_bio_len check (bio is null or char_length(bio) <= 500);
  end if;
  -- Media paths must live in the owner's own folder: <owner_id>/...
  if not exists (select 1 from pg_constraint where conname = 'profiles_avatar_own_folder') then
    alter table public.profiles add constraint profiles_avatar_own_folder
      check (avatar_path is null or avatar_path like id::text || '/%');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'pets_photo_own_folder') then
    alter table public.pets add constraint pets_photo_own_folder
      check (photo_path is null or photo_path like owner_id::text || '/%');
  end if;
end $$;
create index if not exists messages_pair on public.messages(least(sender, receiver), greatest(sender, receiver), created_at desc);

------------------------------------------------------------------------------
-- 2. Relationship helpers
------------------------------------------------------------------------------
create or replace function private.are_blocked(a uuid, b uuid) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from public.blocks x
                  where (x.blocker = a and x.blocked = b) or (x.blocker = b and x.blocked = a))
$$;

create or replace function private.connection_status(a uuid, b uuid) returns text
language sql stable set search_path = '' as $$
  select c.status from public.connections c
   where (c.sender = a and c.receiver = b) or (c.sender = b and c.receiver = a)
$$;

create or replace function private.can_view(viewer uuid, target uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare st text;
begin
  if viewer is null or target is null then return false; end if;
  if viewer = target then return true; end if;
  if private.are_blocked(viewer, target) then return false; end if;
  st := private.connection_status(viewer, target);
  if st in ('accepted', 'pending') then return true; end if;
  return exists (
    select 1
      from public.discovery_cells mine
      join public.location_preferences mv on mv.owner_id = mine.owner_id
      join public.discovery_cells theirs on theirs.owner_id = target
      join public.location_preferences tv on tv.owner_id = theirs.owner_id
     where mine.owner_id = viewer
       and mine.expires_at > now() and mv.visibility = 'approximate'
       and theirs.expires_at > now() and tv.visibility = 'approximate'
       and extensions.st_dwithin(mine.cell_center, theirs.cell_center,
                                 private.setting('profile_view_radius_km') * 1000));
end $$;

-- Boolean wrapper used by storage policies (they run as the signed-in user).
create or replace function public.can_view_owner(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and private.can_view(auth.uid(), target)
$$;

------------------------------------------------------------------------------
-- 3. Owner profile + pet showcase (read)
------------------------------------------------------------------------------
create or replace function public.owner_profile(target uuid)
returns table(owner_id uuid, display_name text, bio text, avatar_path text,
              connection text, pets jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  if not private.can_view(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select o.id, o.display_name, o.bio, o.avatar_path,
         case when o.id = u then 'self'
              else coalesce((select case when c.status = 'pending' and c.sender = u then 'pending_sent'
                                         when c.status = 'pending' then 'pending_received'
                                         else c.status end
                               from public.connections c
                              where (c.sender = u and c.receiver = o.id) or (c.sender = o.id and c.receiver = u)), 'none')
         end,
         coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
                                                       'breed', p.breed, 'age_years', p.age_years,
                                                       'bio', p.bio, 'photo_path', p.photo_path)
                                    order by p.created_at)
                     from public.pets p where p.owner_id = o.id), '[]'::jsonb)
    from public.profiles o where o.id = target;
end $$;

------------------------------------------------------------------------------
-- 4. Friend requests
------------------------------------------------------------------------------
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); st text;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if not private.can_view(u, target) then raise exception 'Profile not available / Profil tidak tersedia'; end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  -- A pending request from the other side becomes an accepted friendship.
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status) values (u, target, 'pending')
    on conflict do nothing;
  return 'pending';
end $$;

create or replace function public.respond_connection(requester uuid, accept boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.connections
     set status = case when accept then 'accepted' else 'declined' end
   where sender = requester and receiver = u and status = 'pending';
  if not found then raise exception 'No pending request / Tidak ada permintaan'; end if;
end $$;

create or replace function public.remove_connection(other uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.connections
   where (sender = u and receiver = other) or (sender = other and receiver = u);
end $$;

create or replace function public.my_connections()
returns table(other_id uuid, display_name text, avatar_path text, status text, unread bigint)
language sql stable security definer set search_path = '' as $$
  select o.id, o.display_name, o.avatar_path,
         case when c.status = 'pending' and c.sender = me.u then 'pending_sent'
              when c.status = 'pending' then 'pending_received'
              else c.status end,
         (select count(*) from public.messages m
           where m.sender = o.id and m.receiver = me.u and m.read_at is null)
    from (select auth.uid() as u) me
    join public.connections c on me.u in (c.sender, c.receiver)
    join public.profiles o on o.id = case when c.sender = me.u then c.receiver else c.sender end
   where me.u is not null
     and c.status in ('pending', 'accepted')
     and not private.are_blocked(me.u, o.id)
   order by 4, 2
$$;

-- Blocking also ends any friendship or pending request (replaces 003 version).
create or replace function public.block_user(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  perform private.consume('block', private.setting('max_block_per_day'), interval '1 day');
  insert into public.blocks(blocker, blocked)
    select u, target where exists (select 1 from public.profiles p where p.id = target)
    on conflict do nothing;
  delete from public.connections
   where (sender = u and receiver = target) or (sender = target and receiver = u);
end $$;

------------------------------------------------------------------------------
-- 5. Chat (accepted friends only). History stays readable by both parties
--    after a block (evidence for reports); sending stops immediately.
------------------------------------------------------------------------------
revoke all on public.messages from authenticated;
grant select on public.messages to authenticated;   -- writes only via RPCs
drop policy if exists own_messages on public.messages;
create policy own_messages on public.messages for select to authenticated
  using (sender = auth.uid() or receiver = auth.uid());
drop policy if exists no_anonymous_users on public.messages;
create policy no_anonymous_users on public.messages as restrictive for all to authenticated
  using (not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));

create or replace function public.send_message(receiver uuid, body text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if receiver is null or receiver = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if body is null or char_length(btrim(body)) not between 1 and 4000 then
    raise exception 'Message must be 1-4000 characters / Pesan 1-4000 karakter';
  end if;
  if private.are_blocked(u, receiver) or coalesce(private.connection_status(u, receiver), '') <> 'accepted' then
    raise exception 'Chat available only between friends / Chat hanya antar teman';
  end if;
  perform private.consume('message', private.setting('max_messages_per_hour'), interval '1 hour');
  insert into public.messages(sender, receiver, body) values (u, receiver, btrim(body))
    returning id into new_id;
  return new_id;
end $$;

create or replace function public.mark_read(other uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update public.messages set read_at = now()
   where sender = other and receiver = u and read_at is null;
end $$;

-- Live updates through Supabase Realtime (RLS applies to subscribers).
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
    execute 'alter publication supabase_realtime add table public.messages';
  end if;
end $$;

------------------------------------------------------------------------------
-- 6. Photo storage: private bucket, owner-only writes in <owner_id>/...,
--    reads only for users allowed to view that owner. JPEG/PNG/WebP, 5 MB.
--    The app strips EXIF (including GPS) before upload.
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('pet-media', 'pet-media', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists pet_media_read on storage.objects;
drop policy if exists pet_media_insert on storage.objects;
drop policy if exists pet_media_update on storage.objects;
drop policy if exists pet_media_delete on storage.objects;
create policy pet_media_read on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_view_owner(((storage.foldername(name))[1])::uuid));
create policy pet_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text
              and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));
create policy pet_media_update on storage.objects for update to authenticated
  using (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy pet_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'pet-media' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_view_owner(uuid), public.owner_profile(uuid), public.request_connection(uuid),
  public.respond_connection(uuid, boolean), public.remove_connection(uuid), public.my_connections(),
  public.block_user(uuid), public.send_message(uuid, text), public.mark_read(uuid)
from public, anon;
grant execute on function
  public.can_view_owner(uuid), public.owner_profile(uuid), public.request_connection(uuid),
  public.respond_connection(uuid, boolean), public.remove_connection(uuid), public.my_connections(),
  public.block_user(uuid), public.send_message(uuid, text), public.mark_read(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
end $$;

commit;
