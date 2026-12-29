-- 048_profile_links.sql — every user has a unique profile link
-- (Pak D 2026-12-29: "masing2 profile user, mempunyai link yang unik, agar
-- setiap user lain yang mau add bisa langsung klik dan langsung menuju halaman
-- profile user tersebut"). Run once AFTER 046 (047 is separate and not
-- needed). Re-runnable. Older app versions keep working.
--
-- * https://kumpaw.id/u/<code>. The code is random, so links can not be
--   guessed or listed; it is made when the owner first asks for it, and the
--   owner can replace it, which also ends what the old link opened.
-- * A signed-in user who opens the link sees the name and profile photo and
--   can send a friend request. As in 033 and 046, the profile itself stays
--   closed until the request is accepted. Blocked users see nothing.
begin;

insert into private.settings(key, value, note) values
  ('max_profile_link_opens_per_hour', 60, 'Profile links an account may open per hour.'),
  ('max_profile_link_renewals_per_day', 10, 'Times per day an account may replace its profile link.'),
  ('profile_link_visit_days', 7, 'Days an opened profile link keeps showing name, photo and the request button.')
on conflict (key) do nothing;

create table if not exists private.profile_links(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  code text not null unique check (code ~ '^[0-9a-f]{12}$'),
  created_at timestamptz not null default now()
);
-- Who opened whose link (deleted when it expires; the owner is not told).
create table if not exists private.profile_link_visits(
  user_id uuid not null references auth.users(id) on delete cascade,
  target uuid not null references public.profiles(id) on delete cascade,
  expires_at timestamptz not null,
  primary key (user_id, target)
);
create index if not exists profile_link_visits_target on private.profile_link_visits(target);
revoke all on private.profile_links, private.profile_link_visits from public, anon, authenticated;

-- My code; made on first use, replaced with renew.
create or replace function public.my_profile_link(renew boolean default false) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); c text;
begin
  if coalesce(renew, false) then
    perform private.consume('profile_link_renew', private.setting('max_profile_link_renewals_per_day'), interval '1 day');
    delete from private.profile_links l where l.user_id = u;
    delete from private.profile_link_visits v where v.target = u;
  end if;
  -- The first 12 hex digits of a v4 UUID are all random (48 bits).
  insert into private.profile_links(user_id, code)
    values (u, left(replace(gen_random_uuid()::text, '-', ''), 12))
    on conflict (user_id) do nothing;
  select l.code into c from private.profile_links l where l.user_id = u;
  return c;
end $$;

-- Whose link is this? Null when it is wrong, replaced or of a blocked user:
-- an exception would undo the count of the hourly limit.
create or replace function public.open_profile_link(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); t uuid;
begin
  perform private.consume('profile_link_open', private.setting('max_profile_link_opens_per_hour'), interval '1 hour');
  delete from private.profile_link_visits v where v.expires_at < now();
  select l.user_id into t from private.profile_links l
   where l.code = lower(btrim(open_profile_link.code));
  if t is null or private.are_blocked(u, t) then return null; end if;
  if t <> u then
    insert into private.profile_link_visits(user_id, target, expires_at)
      values (u, t, now() + make_interval(days => private.setting('profile_link_visit_days')::int))
      on conflict (user_id, target) do update set expires_at = excluded.expires_at;
  end if;
  return t;
end $$;

create or replace function private.opened_link(viewer uuid, target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.profile_link_visits v
                  where v.user_id = viewer and v.target = opened_link.target and v.expires_at > now())
$$;

-- As in 046, and also after opening the person's link.
create or replace function private.open_to_requests(viewer uuid, target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.are_blocked(viewer, target)
     and (exists (select 1 from public.profiles p where p.id = target and (p.name_searchable or p.suggest_pets))
          or exists (select 1 from public.pet_posts t
                      where t.owner_id = target and t.visibility = 'public' and t.hidden_at is null)
          or private.opened_link(viewer, target))
$$;

-- As in 046, with the profile photo where the viewer may see it. The result
-- has a new column, so the function has to be made again.
drop function if exists public.closed_profile(uuid);
create function public.closed_profile(target uuid)
returns table(owner_id uuid, display_name text, connection text, avatar_path text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  return query
  select p.id, p.display_name,
         case when c.status = 'accepted' then 'accepted'
              when c.status = 'pending' and c.receiver = u then 'pending_received'
              when c.status is not null then 'pending_sent'  -- also declined: not revealed
              else 'none' end,
         case when p.name_searchable or p.suggest_pets or private.opened_link(u, p.id) then p.avatar_path end
    from public.profiles p
    left join lateral (select x.status, x.receiver from public.connections x
                        where (x.sender = u and x.receiver = p.id) or (x.sender = p.id and x.receiver = u)
                        order by x.status = 'accepted' desc limit 1) c on true
   where p.id = target and p.id <> u and private.open_to_requests(u, p.id);
end $$;

-- The profile photo in use (only that file) after opening the link.
create or replace function public.can_read_linked_avatar(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.profiles p
     where p.avatar_path = p_name and p_name like p.id::text || '/%'
       and private.opened_link(auth.uid(), p.id)
       and not private.are_blocked(auth.uid(), p.id))
$$;
drop policy if exists pet_media_linked_avatar on storage.objects;
create policy pet_media_linked_avatar on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_linked_avatar(name));

revoke all on function private.open_to_requests(uuid, uuid), private.opened_link(uuid, uuid)
  from public, anon, authenticated;
revoke all on function
  public.my_profile_link(boolean), public.open_profile_link(text), public.closed_profile(uuid),
  public.can_read_linked_avatar(text)
from public, anon;
grant execute on function
  public.my_profile_link(boolean), public.open_profile_link(text), public.closed_profile(uuid),
  public.can_read_linked_avatar(text)
to authenticated;

commit;
