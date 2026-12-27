-- 038_declined_and_post_avatar.sql — two bug fixes (audit 2026-12-27).
-- Run once AFTER 033. Safely re-runnable. Older app versions keep working.
--
--  1. A declined friend request locked out both sides forever. The person who
--     declined may now change their mind and send a request themselves. The
--     original sender still sees "request sent" and never learns of the decline.
--  2. The author photo of a Public post was refused to viewers who are not
--     friends, so the feed showed an empty circle. The Privacy Policy already
--     says that a Public post is shown with name and profile photo.
begin;

------------------------------------------------------------------------------
-- 1. Declined requests
------------------------------------------------------------------------------
-- As in 033, plus: the receiver of a declined request starts a new one.
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); st text; known boolean;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  known := private.can_view(u, target)
           or exists (select 1 from private.contact_matches m
                       where m.user_id = u and m.target = target and m.expires_at > now());
  if private.are_blocked(u, target)
     or not (known or exists (select 1 from public.profiles p where p.id = target and p.name_searchable)) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  delete from public.connections
   where sender = target and receiver = u and status = 'declined';
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status, via_search) values (u, target, 'pending', not known)
    on conflict do nothing;
  return 'pending';
end $$;

-- As in 005, but never returns 'declined' (the app has no button for it, and
-- it told the sender about the decline).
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
              else coalesce((select case when c.status = 'accepted' then 'accepted'
                                         when c.sender = u then 'pending_sent'  -- also declined
                                         when c.status = 'pending' then 'pending_received'
                                         else 'none' end
                               from public.connections c
                              where (c.sender = u and c.receiver = o.id) or (c.sender = o.id and c.receiver = u)), 'none')
         end,
         coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'species', p.species, 'breed', p.breed,
                     'age_years', p.age_years, 'bio', p.bio, 'photo_path', p.photo_path,
                     'registered_name', p.registered_name, 'registry', p.registry,
                     'registration_number', case when p.registration_public or o.id = u then p.registration_number end,
                     'sex', p.sex, 'birth_date', p.birth_date, 'color_markings', p.color_markings,
                     'microchip_number', case when p.microchip_public or o.id = u then p.microchip_number end,
                     'sire_name', p.sire_name, 'dam_name', p.dam_name, 'neutered', p.neutered,
                     'weight_kg', p.weight_kg, 'temperament', p.temperament, 'titles', p.titles))
                   order by p.created_at)
                     from public.pets p where p.owner_id = o.id), '[]'::jsonb)
    from public.profiles o where o.id = target;
end $$;

------------------------------------------------------------------------------
-- 2. Profile photo of the author of a visible public post
------------------------------------------------------------------------------
-- Only the current profile photo, only while a public post is up, never when
-- blocked and never for a hidden post.
create or replace function public.can_read_post_avatar(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.profiles o
     where o.avatar_path = p_name
       and p_name like o.id::text || '/%'
       and not private.are_blocked(auth.uid(), o.id)
       and exists (select 1 from public.pet_posts p
                    where p.owner_id = o.id and p.visibility = 'public' and p.hidden_at is null))
$$;
drop policy if exists pet_media_post_avatar on storage.objects;
create policy pet_media_post_avatar on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_post_avatar(name));

revoke all on function public.can_read_post_avatar(text), public.request_connection(uuid), public.owner_profile(uuid)
  from public, anon;
grant execute on function public.can_read_post_avatar(text), public.request_connection(uuid), public.owner_profile(uuid)
  to authenticated;

commit;
