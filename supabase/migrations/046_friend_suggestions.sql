-- 046_friend_suggestions.sql — add friends from Jelajah, and friend suggestions
-- (Pak D 2026-12-29: "kalau saya buka foto dari explorer, lalu saya klik user
-- nya, saya harusnya bisa add mereka sebagai friend, di kolom friend juga
-- tambahkan friend suggestion dengan meunjukan pet mereka atau pet favorit
-- mereka"). Run once AFTER 045. Re-runnable. Older app versions keep working.
--
-- * Anybody with a visible public post can be sent a friend request. As with
--   people found by name (033), the profile stays closed until it is accepted.
-- * Suggestions show only what the viewer could already see: the owner's name
--   and the pets tagged in public posts. Pets without a public post, the
--   profile photo and the favourite animals (private so far, 029) are added
--   only for people who switch that on (default OFF, in private.consent_log).
begin;

insert into private.settings(key, value, note) values
  ('max_friend_suggestions_per_hour', 120, 'Friend suggestion requests per account per hour.')
on conflict (key) do nothing;

alter table public.profiles add column if not exists suggest_pets boolean not null default false;

create or replace function public.my_suggest_pets() returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return coalesce((select p.suggest_pets from public.profiles p where p.id = u), false);
end $$;

create or replace function public.set_suggest_pets(enabled boolean, consent_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if enabled is null or char_length(v) not between 1 and 40 then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  update public.profiles p set suggest_pets = enabled where p.id = u and p.suggest_pets <> enabled;
  if found then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (u, 'friend_suggestions', enabled, v);
  end if;
end $$;

-- The profile photo and pet photos in use (only those files) of a person who
-- switched it on.
create or replace function public.can_read_suggested_photo(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and exists (
    select 1 from public.profiles p
     where p.id::text = split_part(p_name, '/', 1) and p.suggest_pets
       and (p.avatar_path = p_name
            or exists (select 1 from public.pets x where x.owner_id = p.id and x.photo_path = p_name))
       and not private.are_blocked(auth.uid(), p.id))
$$;
drop policy if exists pet_media_suggested on storage.objects;
create policy pet_media_suggested on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_suggested_photo(name));

-- May a person whose profile is closed to the viewer be sent a request?
create or replace function private.open_to_requests(viewer uuid, target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(viewer, target)
     and (exists (select 1 from public.profiles p where p.id = target and (p.name_searchable or p.suggest_pets))
          or exists (select 1 from public.pet_posts t
                      where t.owner_id = target and t.visibility = 'public' and t.hidden_at is null))
$$;

-- As in 033, with open_to_requests instead of only name_searchable.
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); st text; known boolean;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  known := private.can_view(u, target)
           or exists (select 1 from private.contact_matches m
                       where m.user_id = u and m.target = target and m.expires_at > now());
  if private.are_blocked(u, target) or not (known or private.open_to_requests(u, target)) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  perform private.consume('connect', private.setting('max_connection_requests_per_day'), interval '1 day');
  update public.connections set status = 'accepted'
   where sender = target and receiver = u and status = 'pending';
  if found then return 'accepted'; end if;
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status, via_search) values (u, target, 'pending', not known)
    on conflict do nothing;
  return 'pending';
end $$;

-- Head of a closed profile: name and my request, no bio, pets or photo.
-- No row when a request is not possible.
create or replace function public.closed_profile(target uuid)
returns table(owner_id uuid, display_name text, connection text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select p.id, p.display_name,
         case when c.status = 'accepted' then 'accepted'
              when c.status = 'pending' and c.receiver = u then 'pending_received'
              when c.status is not null then 'pending_sent'  -- also declined: not revealed
              else 'none' end
    from public.profiles p
    left join lateral (select x.status, x.receiver from public.connections x
                        where (x.sender = u and x.receiver = p.id) or (x.sender = p.id and x.receiver = u)
                        order by x.status = 'accepted' desc limit 1) c on true
   where p.id = target and p.id <> u and private.open_to_requests(u, p.id);
end $$;

-- People I am not connected with, best match first: animals I like or keep,
-- then the newest public post. "shared" compares with my own likes and pets.
create or replace function public.friend_suggestions(lim int default 12)
returns table(user_id uuid, display_name text, avatar_path text, pets jsonb, likes text[], shared text[])
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  perform private.consume('friend_suggest', private.setting('max_friend_suggestions_per_hour'), interval '1 hour');
  return query
  with interest as materialized (select * from private.species_interest(u)),
  mine as materialized (
    select f.species from public.feed_preferences f where f.user_id = u and f.preference = 1
    union
    select x.species from public.pets x where x.owner_id = u
      and not exists (select 1 from public.feed_preferences f
                       where f.user_id = u and f.species = x.species and f.preference = -1)),
  posters as materialized (
    select t.owner_id as oid, max(t.created_at) as at from public.pet_posts t
     where t.visibility = 'public' and t.hidden_at is null
     group by t.owner_id),
  people as materialized (
    select p.id, p.display_name, p.suggest_pets as open, s.at,
           case when p.suggest_pets then p.avatar_path end as avatar
      from public.profiles p left join posters s on s.oid = p.id
     where (s.oid is not null or p.suggest_pets)
       and p.id <> u
       and not private.are_blocked(u, p.id)
       and not exists (select 1 from public.connections c
                        where (c.sender = u and c.receiver = p.id) or (c.sender = p.id and c.receiver = u))),
  shown as (
    select h.id as oid, x.name, x.species, i.weight, l.at,
           case when h.open then x.photo_path end as photo,
           case when l.kind = 'video' then l.thumb_path else l.media_path end as cover
      from people h
      join public.pets x on x.owner_id = h.id
      join interest i on i.species = x.species and not i.hidden
      left join lateral (
        select t.kind, t.media_path, t.thumb_path, t.created_at as at from public.pet_posts t
         where t.pet_id = x.id and t.visibility = 'public' and t.hidden_at is null
         order by t.created_at desc, t.id limit 1) l on true
     where h.open or l.at is not null),
  pet_rows as (
    select s.oid, max(s.weight) as weight, array_agg(distinct s.species) as species,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'name', s.name, 'species', s.species, 'photo_path', s.photo, 'cover_path', s.cover))
             order by s.weight desc, s.at desc nulls last, s.name) as list
      from shown s group by s.oid),
  like_rows as (
    select f.user_id as oid, max(i.weight) as weight, array_agg(f.species order by i.weight desc, f.species) as species
      from people h
      join public.feed_preferences f on f.user_id = h.id and f.preference = 1
      join interest i on i.species = f.species and not i.hidden
     where h.open
     group by f.user_id)
  select h.id, h.display_name, h.avatar,
         coalesce(jsonb_path_query_array(r.list, '$[0 to 2]'), '[]'::jsonb),
         coalesce(k.species, '{}'),
         array(select m.species from mine m
                where m.species = any(coalesce(r.species, '{}') || coalesce(k.species, '{}')) order by 1)
    from people h
    left join pet_rows r on r.oid = h.id
    left join like_rows k on k.oid = h.id
   where r.oid is not null or k.oid is not null
   order by greatest(coalesce(r.weight, 0), coalesce(k.weight, 0)) desc, h.at desc nulls last, h.id
   limit least(greatest(coalesce(lim, 12), 1), 30);
end $$;

revoke all on function private.open_to_requests(uuid, uuid) from public, anon, authenticated;
revoke all on function
  public.my_suggest_pets(), public.set_suggest_pets(boolean, text), public.can_read_suggested_photo(text),
  public.request_connection(uuid), public.closed_profile(uuid), public.friend_suggestions(int)
from public, anon;
grant execute on function
  public.my_suggest_pets(), public.set_suggest_pets(boolean, text), public.can_read_suggested_photo(text),
  public.request_connection(uuid), public.closed_profile(uuid), public.friend_suggestions(int)
to authenticated;

commit;
