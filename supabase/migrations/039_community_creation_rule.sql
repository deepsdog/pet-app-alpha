-- 039_community_creation_rule.sql — who may create a community (Pak D,
-- 2026-12-28: "keep komunitas existing, buka kesempatan untuk 10 user lagi
-- membuat komunitas baru, setelah itu hanya orang dengan minimal 50 friends
-- yang bisa membuat komunitas"; "tidak ada minimal friend kalau premium").
-- Run once AFTER 001-037. Written to be safely re-runnable. Older app versions
-- keep working: they show the server's message when somebody may not create.
--
-- Rules
--   * Existing communities stay as they are, also when their owner has fewer
--     friends. Joining, editing and passing on a community do not change.
--   * Premium members, and users with at least community_min_friends accepted
--     friends, may always create one (within the limits of 007).
--   * Everybody else uses one of the community_open_slots places: one community
--     per account. A place stays used when the community or the account is
--     deleted.
--   * Both numbers can be changed without an app update; the app shows the
--     current values:
--       update private.settings set value = 100 where key = 'community_min_friends';
--       update private.settings set value = 20  where key = 'community_open_slots';
--     community_open_slots is the total since this migration, not what is left.
begin;

insert into private.settings(key, value, note) values
  ('community_open_slots', 10, 'Accounts that may create a community without the friends minimum (total, not remaining).'),
  ('community_min_friends', 50, 'Accepted friends needed to create a community once the open places are used.')
on conflict (key) do nothing;

create table if not exists private.community_open_slot_uses(
  id bigint generated always as identity primary key,
  -- Empty after the account is deleted, so the place stays used.
  user_id uuid unique references auth.users(id) on delete set null,
  used_at timestamptz not null default now()
);
revoke all on private.community_open_slot_uses from public, anon, authenticated;

create or replace function private.friend_count(u uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.connections c
   where c.status = 'accepted' and u in (c.sender, c.receiver)
$$;

------------------------------------------------------------------------------
-- 1. What the app shows at "Buat komunitas" (only about the caller)
------------------------------------------------------------------------------
create or replace function public.community_creation_status() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  premium boolean := public.is_premium();
  friends int := private.friend_count(u);
  min_friends int := private.setting('community_min_friends');
  slots int := private.setting('community_open_slots');
  slots_left int;
  slot_used boolean;
begin
  select greatest(slots - count(*), 0), coalesce(bool_or(s.user_id = u), false)
    into slots_left, slot_used
    from private.community_open_slot_uses s;
  return jsonb_build_object(
    'allowed', premium or friends >= min_friends or (slots_left > 0 and not slot_used),
    'premium', premium,
    'friends', friends,
    'min_friends', min_friends,
    'slots_left', slots_left,
    'slot_used', slot_used);
end $$;

------------------------------------------------------------------------------
-- 2. create_community as in 008, plus the rule
------------------------------------------------------------------------------
create or replace function public.create_community(name text, description text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user(); new_id uuid; clean text;
  min_friends int := private.setting('community_min_friends');
begin
  clean := regexp_replace(btrim(coalesce(name, '')), '\s+', ' ', 'g');
  if char_length(clean) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if private.is_reserved_name(clean) then
    raise exception 'Name not allowed / Nama tidak diizinkan';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if (select count(*) from public.communities c where c.owner = u) >= private.setting('max_communities_owned') then
    raise exception 'Community limit reached / Batas komunitas tercapai';
  end if;
  if exists (select 1 from public.communities c where private.normal_name(c.name) = private.normal_name(clean)) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_create', private.setting('max_communities_created_per_day'), interval '1 day');
  if not public.is_premium() and private.friend_count(u) < min_friends then
    -- One at a time, so that two people cannot both take the last place.
    perform pg_advisory_xact_lock(hashtextextended('community_open_slots', 0));
    if exists (select 1 from private.community_open_slot_uses s where s.user_id = u)
       or (select count(*) from private.community_open_slot_uses) >= private.setting('community_open_slots') then
      -- No mention of Premium: the iOS app may not name it while it is not on sale.
      raise exception 'You need at least % friends to create a community / Perlu minimal % teman untuk membuat komunitas',
        min_friends, min_friends;
    end if;
    insert into private.community_open_slot_uses(user_id) values (u);
  end if;
  insert into public.communities(name, description, owner)
    values (clean, nullif(btrim(coalesce(description, '')), ''), u) returning id into new_id;
  insert into public.community_members(community_id, user_id, role) values (new_id, u, 'owner');
  return new_id;
end $$;

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on function public.community_creation_status(), public.create_community(text, text) from public, anon;
grant execute on function public.community_creation_status(), public.create_community(text, text) to authenticated;
revoke all on function private.friend_count(uuid) from public, anon, authenticated;

commit;
