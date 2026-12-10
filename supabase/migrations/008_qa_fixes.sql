-- 008_qa_fixes.sql — Version 0.5.1-dev: fixes from the QA report of 2026-12-10.
-- Run once AFTER 001-007. Written to be safely re-runnable.
--
--   H1  Removed community members are banned: they cannot rejoin or read the
--       chat again until the owner lifts the ban. New member list RPC.
--   M2  Deleted community messages: a small "deletions" feed that members can
--       subscribe to (Supabase Realtime does not deliver filtered DELETEs).
--   M4  Searching one friend by email/phone has its own daily limit and no
--       longer uses up the contact-sync limit.
--   L1  Display names and community names cannot pose as Kumpaw staff.
--   L2  Community names are unique ignoring case and repeated spaces.
--   L5  When an owner deletes their account, their communities pass to the
--       longest-standing member instead of being deleted with all messages.
begin;

insert into private.settings(key, value, note) values
  ('max_contact_searches_per_day', 30, 'Single friend searches (email/phone) per account per 24 h.'),
  ('max_community_removals_per_day', 100, 'Members an owner may remove per 24 h.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- L1. Reserved names (staff impersonation)
------------------------------------------------------------------------------
create or replace function private.is_reserved_name(v text) returns boolean
language sql immutable set search_path = '' as $$
  -- Digits 0/1 read as o/i. A word equal to a staff word, or the name with
  -- all non-letters removed ("A.d.m.i.n", "K u m p a w") containing the
  -- brand or equal to a staff word. "Badminton" stays allowed.
  with n as (select translate(lower(coalesce(v, '')), '01', 'oi') s)
  select exists (
           select 1 from n, regexp_split_to_table(n.s, '[^a-z]+') w
            where w in ('admin', 'administrator', 'moderator', 'mod', 'official', 'resmi', 'staff', 'kumpaw'))
      or (select regexp_replace(n.s, '[^a-z]', '', 'g') from n) like '%kumpaw%'
      or (select regexp_replace(n.s, '[^a-z]', '', 'g') from n)
           in ('admin', 'administrator', 'moderator', 'official', 'staff', 'adminresmi', 'customerservice')
$$;

-- Trigger (not a CHECK) so clients need no access to the private schema and
-- existing names are only checked when they change.
create or replace function private.check_display_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op = 'INSERT' or new.display_name is distinct from old.display_name)
     and private.is_reserved_name(new.display_name) then
    raise exception 'Name not allowed / Nama tidak diizinkan' using errcode = '23514';
  end if;
  return new;
end $$;
drop trigger if exists profiles_display_name_reserved on public.profiles;
create trigger profiles_display_name_reserved before insert or update of display_name on public.profiles
  for each row execute function private.check_display_name();

------------------------------------------------------------------------------
-- L2. Community names: collapse repeated spaces, unique on the normal form
------------------------------------------------------------------------------
create or replace function private.normal_name(v text) returns text
language sql immutable set search_path = '' as $$
  select lower(regexp_replace(btrim(coalesce(v, '')), '\s+', ' ', 'g'))
$$;

update public.communities set name = regexp_replace(btrim(name), '\s+', ' ', 'g')
 where name <> regexp_replace(btrim(name), '\s+', ' ', 'g');
create unique index if not exists communities_name_normal_unique
  on public.communities(private.normal_name(name));
drop index if exists public.communities_name_unique;

create or replace function public.create_community(name text, description text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid; clean text;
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
  insert into public.communities(name, description, owner)
    values (clean, nullif(btrim(coalesce(description, '')), ''), u) returning id into new_id;
  insert into public.community_members(community_id, user_id, role) values (new_id, u, 'owner');
  return new_id;
end $$;

------------------------------------------------------------------------------
-- H1. Bans
------------------------------------------------------------------------------
create table if not exists public.community_bans(
  community_id uuid not null references public.communities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  banned_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (community_id, user_id)
);
alter table public.community_bans enable row level security;
revoke all on public.community_bans from anon, authenticated;

create or replace function private.is_banned(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_bans b where b.community_id = c and b.user_id = u)
$$;

create or replace function public.join_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); own uuid;
begin
  select c.owner into own from public.communities c where c.id = community;
  if own is null then raise exception 'Community not found / Komunitas tidak ditemukan'; end if;
  if private.are_blocked(u, own) or private.is_banned(community, u) then
    raise exception 'Community not available / Komunitas tidak tersedia';
  end if;
  if private.is_member(community, u) then return; end if;
  perform private.consume('community_join', private.setting('max_community_joins_per_day'), interval '1 day');
  insert into public.community_members(community_id, user_id) values (community, u) on conflict do nothing;
end $$;

-- Removing a member bans them by default (ban => false only removes).
drop function if exists public.remove_community_member(uuid, uuid);
create or replace function public.remove_community_member(community uuid, member uuid, ban boolean default true)
returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can remove members / Hanya pemilik yang dapat mengeluarkan anggota';
  end if;
  if member is null or member = u then raise exception 'Invalid target / Target tidak valid'; end if;
  perform private.consume('community_remove', private.setting('max_community_removals_per_day'), interval '1 day');
  delete from public.community_members where community_id = community and user_id = member;
  if coalesce(ban, true) then
    insert into public.community_bans(community_id, user_id, banned_by) values (community, member, u)
      on conflict do nothing;
  end if;
end $$;

create or replace function public.unban_community_member(community uuid, member uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can do this / Hanya pemilik yang dapat melakukan ini';
  end if;
  delete from public.community_bans where community_id = community and user_id = member;
end $$;

-- Members of a community (members only; blocked users hidden), owner first.
create or replace function public.community_member_list(community uuid)
returns table(user_id uuid, display_name text, avatar_path text, role text, joined_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.user_id, p.display_name, p.avatar_path, m.role, m.joined_at
    from public.community_members m
    join public.profiles p on p.id = m.user_id
   where m.community_id = community
     and private.is_member(community, auth.uid())
     and not private.are_blocked(auth.uid(), m.user_id)
   order by (m.role = 'owner') desc, m.joined_at
   limit 500
$$;

-- Banned list for the owner.
create or replace function public.community_ban_list(community uuid)
returns table(user_id uuid, display_name text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select b.user_id, p.display_name, b.created_at
    from public.community_bans b
    join public.profiles p on p.id = b.user_id
   where b.community_id = community
     and exists (select 1 from public.communities c where c.id = community and c.owner = auth.uid())
   order by b.created_at desc
$$;

------------------------------------------------------------------------------
-- M2. Deletion feed for realtime
------------------------------------------------------------------------------
create table if not exists public.community_post_deletions(
  post_id uuid primary key,
  community_id uuid not null references public.communities(id) on delete cascade,
  deleted_at timestamptz not null default now()
);
create index if not exists community_post_deletions_by_time
  on public.community_post_deletions(community_id, deleted_at);
alter table public.community_post_deletions enable row level security;
revoke all on public.community_post_deletions from anon, authenticated;
grant select on public.community_post_deletions to authenticated;
drop policy if exists deletions_read on public.community_post_deletions;
create policy deletions_read on public.community_post_deletions for select to authenticated
  using (public.is_my_community(community_id));
drop policy if exists no_anonymous_users on public.community_post_deletions;
create policy no_anonymous_users on public.community_post_deletions as restrictive for all to authenticated
  using (not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));

create or replace function public.delete_community_message(post uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); c uuid;
begin
  delete from public.community_posts p
   where p.id = post
     and (p.author = u or exists (select 1 from public.communities x where x.id = p.community_id and x.owner = u))
  returning p.community_id into c;
  if c is null then raise exception 'Not allowed / Tidak diizinkan'; end if;
  insert into public.community_post_deletions(post_id, community_id) values (post, c) on conflict do nothing;
  delete from public.community_post_deletions d where d.deleted_at < now() - interval '7 days';
end $$;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public'
                        and tablename = 'community_post_deletions') then
    execute 'alter publication supabase_realtime add table public.community_post_deletions';
  end if;
end $$;

------------------------------------------------------------------------------
-- M4. Single friend search with its own limit
------------------------------------------------------------------------------
create or replace function private.match_contact_hashes(u uuid, hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare n int := coalesce(cardinality(hashes), 0);
begin
  if n = 0 then return; end if;
  if n > private.setting('max_contact_hashes_per_lookup') then
    raise exception 'Too many contacts in one request / Terlalu banyak kontak sekaligus';
  end if;
  if exists (select 1 from unnest(hashes) h where h is null or h !~ '^[0-9a-f]{64}$') then
    raise exception 'Invalid contact data / Data kontak tidak valid';
  end if;
  delete from private.contact_matches m where m.user_id = u and m.expires_at < now();

  insert into private.contact_matches(user_id, target, expires_at)
  select u, a.id, now() + interval '24 hours'
    from auth.users a
    join public.profiles p on p.id = a.id
   where a.id <> u
     and p.contact_discoverable
     and not private.are_blocked(u, a.id)
     and ((a.email_confirmed_at is not null and a.email is not null
           and private.contact_hash(lower(btrim(a.email))) = any(hashes))
       or (a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
           and private.contact_hash(regexp_replace(a.phone, '[^0-9]', '', 'g')) = any(hashes)))
  on conflict (user_id, target) do update set expires_at = excluded.expires_at;

  return query
    select p.id, p.display_name, p.avatar_path,
           coalesce(case when c.status = 'pending' and c.sender = u then 'pending_sent'
                         when c.status = 'pending' then 'pending_received'
                         when c.status = 'declined' then 'pending_sent'
                         else c.status end, 'none')
      from private.contact_matches m
      join public.profiles p on p.id = m.target
      left join public.connections c
        on (c.sender = u and c.receiver = p.id) or (c.sender = p.id and c.receiver = u)
     where m.user_id = u and m.expires_at > now()
       and p.contact_discoverable
       and not private.are_blocked(u, p.id)
     order by p.display_name;
end $$;

create or replace function public.match_contacts(hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(cardinality(hashes), 0) = 0 then return; end if;
  perform private.consume('contact_lookup', private.setting('max_contact_lookups_per_day'), interval '1 day');
  return query select * from private.match_contact_hashes(u, hashes);
end $$;

-- One email or phone (at most 2 hashes); returns only the matching person.
create or replace function public.find_contact(hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(cardinality(hashes), 0) = 0 then return; end if;
  if cardinality(hashes) > 2 then raise exception 'Invalid contact data / Data kontak tidak valid'; end if;
  perform private.consume('contact_search', private.setting('max_contact_searches_per_day'), interval '1 day');
  return query
    select r.* from private.match_contact_hashes(u, hashes) r
     where exists (
       select 1 from auth.users a
        where a.id = r.user_id
          and ((a.email_confirmed_at is not null and private.contact_hash(lower(btrim(a.email))) = any(hashes))
            or (a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
                and private.contact_hash(regexp_replace(a.phone, '[^0-9]', '', 'g')) = any(hashes))));
end $$;

------------------------------------------------------------------------------
-- L5. Pass communities to the longest-standing member when an owner leaves
------------------------------------------------------------------------------
create or replace function private.handover_communities() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; heir uuid;
begin
  for r in select c.id from public.communities c where c.owner = old.id loop
    select m.user_id into heir from public.community_members m
     where m.community_id = r.id and m.user_id <> old.id
     order by m.joined_at limit 1;
    if heir is not null then
      update public.communities set owner = heir where id = r.id;
      update public.community_members set role = 'owner' where community_id = r.id and user_id = heir;
    end if;
  end loop;
  return old;
end $$;

drop trigger if exists profiles_handover_communities on public.profiles;
create trigger profiles_handover_communities before delete on public.profiles
  for each row execute function private.handover_communities();

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.remove_community_member(uuid, uuid, boolean), public.unban_community_member(uuid, uuid),
  public.community_member_list(uuid), public.community_ban_list(uuid),
  public.find_contact(text[]), public.match_contacts(text[]),
  public.join_community(uuid), public.create_community(text, text), public.delete_community_message(uuid)
from public, anon;
grant execute on function
  public.remove_community_member(uuid, uuid, boolean), public.unban_community_member(uuid, uuid),
  public.community_member_list(uuid), public.community_ban_list(uuid),
  public.find_contact(text[]), public.match_contacts(text[]),
  public.join_community(uuid), public.create_community(text, text), public.delete_community_message(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;
