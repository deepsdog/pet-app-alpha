-- 033_search.sql — one search page (Pak D, 2026-12-26: "siapkan fitur search
-- juga"): people, pets and posts. Communities, merchants and hashtags use the
-- functions that already exist (list_communities, map_merchants,
-- search_post_tags).
-- Run once AFTER 001-028 (023, 025, 026 and 029 are separate and not needed).
-- Written to be safely re-runnable. Older app versions keep working.
--
-- Who and what can be found:
--   * Posts: public ones, mine and my accepted friends'. Never hidden posts,
--     never blocked users, and never through the 100 m map rule or a pending
--     request (a search result must not reveal who is nearby).
--   * Pets: mine, my friends', and pets shown in a post I can find. Breed is
--     matched only for my own and my friends' pets.
--   * People: my friends, and people who switched on "findable by name"
--     (default OFF, recorded in private.consent_log).
--   * A friend request to somebody found by name does NOT open their profile
--     while it is pending (other requests do, see private.can_view).
begin;

insert into private.settings(key, value, note) values
  ('max_app_search_per_hour', 600, 'Search page requests per account per hour (three per search).')
on conflict (key) do nothing;
-- The search page also asks map_merchants, while the user types.
update private.settings set value = 400 where key = 'max_merchant_search_per_hour' and value = 120;

------------------------------------------------------------------------------
-- 1. Opt-in: findable by name
------------------------------------------------------------------------------
alter table public.profiles add column if not exists name_searchable boolean not null default false;

create or replace function public.set_name_searchable(enabled boolean, consent_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if enabled is null or char_length(v) not between 1 and 40 then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  update public.profiles p set name_searchable = enabled where p.id = u and p.name_searchable <> enabled;
  if found then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (u, 'name_search', enabled, v);
  end if;
end $$;

-- The profile photo of a findable person (and only that file) is readable.
create or replace function public.can_read_search_avatar(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.profiles p
     where p.avatar_path = p_name and p.name_searchable
       and p_name like p.id::text || '/%'
       and not private.are_blocked(auth.uid(), p.id))
$$;
drop policy if exists pet_media_search_avatar on storage.objects;
create policy pet_media_search_avatar on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_search_avatar(name));

------------------------------------------------------------------------------
-- 2. Friend requests to people found by name
------------------------------------------------------------------------------
alter table public.connections add column if not exists via_search boolean not null default false;

-- As in 013; a request sent from the search page opens nothing for its sender
-- until it is accepted.
create or replace function private.can_view(viewer uuid, target uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare st text; a extensions.geography; b extensions.geography;
begin
  if viewer is null or target is null then return false; end if;
  if viewer = target then return true; end if;
  if private.are_blocked(viewer, target) then return false; end if;
  st := private.connection_status(viewer, target);
  if st = 'accepted' then return true; end if;
  if st = 'pending' and not exists (select 1 from public.connections c
                                     where c.sender = viewer and c.receiver = target and c.via_search) then
    return true;
  end if;
  a := private.my_position(viewer);
  b := private.my_position(target);
  return a is not null and b is not null
     and extensions.st_dwithin(a, b, private.setting('stranger_radius_m'))
     and private.strangers_around(viewer, a) >= private.setting('stranger_min_group');
end $$;

-- As in 007, and also allowed for people who are findable by name.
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
  st := private.connection_status(u, target);
  if st is not null then
    if st = 'declined' then return 'pending'; end if;  -- do not reveal a decline
    return st;
  end if;
  insert into public.connections(sender, receiver, status, via_search) values (u, target, 'pending', not known)
    on conflict do nothing;
  return 'pending';
end $$;

------------------------------------------------------------------------------
-- 3. Matching
------------------------------------------------------------------------------
-- "  Kucing  Lucu " -> {kucing,lucu}: every word must match (any order).
create or replace function private.search_words(q text) returns text[]
language plpgsql immutable set search_path = '' as $$
declare c text := lower(btrim(coalesce(q, '')));
begin
  if char_length(c) not between 2 and 60 or c ~ '[[:cntrl:]]' then
    raise exception 'Type 2-60 characters / Ketik 2-60 karakter';
  end if;
  return array(select distinct w from regexp_split_to_table(c, '\s+') w where w not in ('', '#') limit 8);
end $$;

create or replace function private.like_word(w text) returns text
language sql immutable set search_path = '' as $$
  select '%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'
$$;

-- Species meant by a word, in both app languages. Beginnings count from three
-- letters on ("kuc"). Kinds the app does not know yet simply never match.
create or replace function private.species_for_word(w text) returns text[]
language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct k.species), '{}')
    from (values ('Dog','anjing'), ('Dog','dog'), ('Dog','dogs'), ('Cat','kucing'), ('Cat','cat'), ('Cat','cats'),
                 ('Rabbit','kelinci'), ('Rabbit','rabbit'), ('Rabbit','rabbits'), ('Hamster','hamster'),
                 ('Hedgehog','landak'), ('Hedgehog','hedgehog'), ('SugarGlider','sugar'), ('SugarGlider','glider'),
                 ('SugarGlider','sugarglider'), ('Bird','burung'), ('Bird','bird'), ('Bird','birds'),
                 ('Turtle','kura-kura'), ('Turtle','kurakura'), ('Turtle','turtle'),
                 ('Reptile','reptil'), ('Reptile','reptile'), ('Fish','ikan'), ('Fish','fish')) k(species, word)
   where k.word = ltrim(w, '#') or (char_length(ltrim(w, '#')) >= 3 and starts_with(k.word, ltrim(w, '#')))
$$;

-- Every word occurs in the text or names the species.
create or replace function private.words_match(words text[], body text, species text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(cardinality(words), 0) > 0
     and not exists (select 1 from unnest(words) w
                      where not (coalesce(body, '') ilike private.like_word(w)
                                 or coalesce(species = any(private.species_for_word(w)), false)))
$$;

-- May this post be found? (Same rule as posts_by_tag.)
create or replace function private.post_findable(viewer uuid, owner uuid, vis text, hidden timestamptz)
returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer = owner
      or (hidden is null and (vis = 'public' or private.are_friends(viewer, owner))
          and not private.are_blocked(viewer, owner))
$$;

------------------------------------------------------------------------------
-- 4. Search
------------------------------------------------------------------------------
create or replace function public.search_people(q text, lim int default 20)
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select p.id, p.display_name, p.avatar_path,
         case when c.status = 'accepted' then 'accepted'
              when c.status = 'pending' and c.receiver = u then 'pending_received'
              when c.status is not null then 'pending_sent'  -- also declined: not revealed
              else 'none' end
    from public.profiles p
    left join lateral (select x.status, x.receiver from public.connections x
                        where (x.sender = u and x.receiver = p.id) or (x.sender = p.id and x.receiver = u)
                        order by x.status = 'accepted' desc limit 1) c on true
   where p.id <> u
     and (p.name_searchable or c.status = 'accepted')
     and private.words_match(words, p.display_name, null)
     and not private.are_blocked(u, p.id)
   order by c.status is not distinct from 'accepted' desc,
            starts_with(lower(p.display_name), words[1]) desc, p.display_name, p.id
   limit least(greatest(coalesce(lim, 20), 1), 50);
end $$;

create or replace function public.search_pets(q text, lim int default 20)
returns table(pet_id uuid, pet_name text, species text, owner_id uuid, owner_name text,
              photo_path text, cover_path text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select x.id, x.name, x.species, x.owner_id, o.display_name,
         case when r.close then x.photo_path end,
         case when l.kind = 'video' then l.thumb_path else l.media_path end
    from public.pets x
    join public.profiles o on o.id = x.owner_id
    cross join lateral (select x.owner_id = u or private.are_friends(u, x.owner_id) as close) r
    left join lateral (
      select p.kind, p.media_path, p.thumb_path, p.created_at from public.pet_posts p
       where p.pet_id = x.id and private.post_findable(u, p.owner_id, p.visibility, p.hidden_at)
       order by p.created_at desc, p.id limit 1) l on true
   where (r.close or l.kind is not null)
     and private.words_match(words, case when r.close then concat_ws(' ', x.name, x.breed) else x.name end, x.species)
     and not private.are_blocked(u, x.owner_id)
   order by starts_with(lower(x.name), words[1]) desc, r.close desc, l.created_at desc nulls last, x.name, x.id
   limit least(greatest(coalesce(lim, 20), 1), 50);
end $$;

-- Newest first, paged with "before". Words are looked up in the caption, the
-- pet's name and the kind of animal.
create or replace function public.search_posts(q text, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); words text[] := private.search_words(q);
begin
  perform private.consume('app_search', private.setting('max_app_search_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p join public.pets x on x.id = p.pet_id
     where (before is null or p.created_at < before)
       and private.words_match(words, concat_ws(' ', x.name, p.caption), x.species)
       and private.post_findable(u, p.owner_id, p.visibility, p.hidden_at)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

------------------------------------------------------------------------------
-- 5. Privileges
------------------------------------------------------------------------------
revoke all on function
  private.can_view(uuid, uuid), private.search_words(text), private.like_word(text),
  private.species_for_word(text), private.words_match(text[], text, text),
  private.post_findable(uuid, uuid, text, timestamptz)
from public, anon, authenticated;
revoke all on function
  public.set_name_searchable(boolean, text), public.can_read_search_avatar(text), public.request_connection(uuid),
  public.search_people(text, int), public.search_pets(text, int), public.search_posts(text, timestamptz, int)
from public, anon;
grant execute on function
  public.set_name_searchable(boolean, text), public.can_read_search_avatar(text), public.request_connection(uuid),
  public.search_people(text, int), public.search_pets(text, int), public.search_posts(text, timestamptz, int)
to authenticated;

commit;
