-- 007_contacts_communities.sql — Version 0.5.0-dev: find friends from contacts,
-- and communities (create, join, group chat, moderation).
-- Run once AFTER 001-006. Written to be safely re-runnable.
--
-- Contact matching (UU PDP data minimisation):
--   * Opt-in twice: a user is findable only if they switch on
--     profiles.contact_discoverable; a searcher sends contacts only after
--     consenting in the app.
--   * The app sends SHA-256 hashes of normalised emails / phone numbers, never
--     names or raw numbers. The server compares them in memory and stores
--     nothing from the address book. Only verified emails/phones match.
--   * The only thing kept is "A matched B" for 24 h, so A can send B a friend
--     request. Blocked pairs never match. Lookups are rate limited.
begin;

insert into private.settings(key, value, note) values
  ('max_contact_lookups_per_day', 10, 'Contact matching calls per account per 24 h.'),
  ('max_contact_hashes_per_lookup', 2000, 'Max hashed contacts per call.'),
  ('max_communities_created_per_day', 3, 'New communities per account per 24 h.'),
  ('max_communities_owned', 10, 'Communities one account may own.'),
  ('max_community_joins_per_day', 30, 'Community joins per account per 24 h.'),
  ('max_community_posts_per_hour', 120, 'Community messages per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Find friends from contacts
------------------------------------------------------------------------------
alter table public.profiles add column if not exists contact_discoverable boolean not null default false;

create table if not exists private.contact_matches(
  user_id uuid not null references auth.users(id) on delete cascade,
  target uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null,
  primary key (user_id, target)
);

create or replace function private.contact_hash(v text) returns text
language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(v, 'UTF8')), 'hex')
$$;

create or replace function public.set_contact_discoverable(enabled boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if enabled is null then raise exception 'Invalid value'; end if;
  update public.profiles set contact_discoverable = enabled where id = u;
end $$;

create or replace function public.match_contacts(hashes text[])
returns table(user_id uuid, display_name text, avatar_path text, status text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user(); n int := coalesce(cardinality(hashes), 0);
begin
  if n = 0 then return; end if;
  if n > private.setting('max_contact_hashes_per_lookup') then
    raise exception 'Too many contacts in one request / Terlalu banyak kontak sekaligus';
  end if;
  if exists (select 1 from unnest(hashes) h where h is null or h !~ '^[0-9a-f]{64}$') then
    raise exception 'Invalid contact data / Data kontak tidak valid';
  end if;
  perform private.consume('contact_lookup', private.setting('max_contact_lookups_per_day'), interval '1 day');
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

-- Friend requests: allowed for profiles the user may view (003/004 rules) OR
-- a fresh contact match. Replaces the 004 version; behaviour otherwise equal.
create or replace function public.request_connection(target uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); st text;
begin
  if target is null or target = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if not (private.can_view(u, target)
          or exists (select 1 from private.contact_matches m
                      where m.user_id = u and m.target = target and m.expires_at > now()))
     or private.are_blocked(u, target) then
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
  insert into public.connections(sender, receiver, status) values (u, target, 'pending')
    on conflict do nothing;
  return 'pending';
end $$;

------------------------------------------------------------------------------
-- 2. Communities
------------------------------------------------------------------------------
create table if not exists public.communities(
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 3 and 60),
  description text check (description is null or char_length(description) <= 500),
  owner uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);
create unique index if not exists communities_name_unique on public.communities(lower(btrim(name)));

create table if not exists public.community_members(
  community_id uuid not null references public.communities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  primary key (community_id, user_id)
);
create index if not exists community_members_user on public.community_members(user_id);

create table if not exists public.community_posts(
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  author uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists community_posts_by_time on public.community_posts(community_id, created_at desc);

create or replace function private.is_member(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_members m where m.community_id = c and m.user_id = u)
$$;

-- Policy helpers callable by clients (only ever about the caller).
create or replace function public.is_my_community(c uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.is_member(c, auth.uid())
$$;
create or replace function public.is_blocked_with(other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.are_blocked(auth.uid(), other)
$$;

alter table public.communities enable row level security;
alter table public.community_members enable row level security;
alter table public.community_posts enable row level security;
revoke all on public.communities, public.community_members, public.community_posts from anon, authenticated;
grant select on public.communities, public.community_members, public.community_posts to authenticated;

drop policy if exists communities_read on public.communities;
create policy communities_read on public.communities for select to authenticated using (true);
drop policy if exists members_read on public.community_members;
create policy members_read on public.community_members for select to authenticated
  using (public.is_my_community(community_id) and not public.is_blocked_with(user_id));
drop policy if exists posts_read on public.community_posts;
create policy posts_read on public.community_posts for select to authenticated
  using (public.is_my_community(community_id) and not public.is_blocked_with(author));

do $$
declare t text;
begin
  foreach t in array array['communities','community_members','community_posts'] loop
    execute format('drop policy if exists no_anonymous_users on public.%I', t);
    execute format('create policy no_anonymous_users on public.%I as restrictive for all to authenticated
                      using (not coalesce((auth.jwt() ->> ''is_anonymous'')::boolean, false))', t);
  end loop;
end $$;

create or replace function public.create_community(name text, description text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if name is null or char_length(btrim(name)) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if (select count(*) from public.communities c where c.owner = u) >= private.setting('max_communities_owned') then
    raise exception 'Community limit reached / Batas komunitas tercapai';
  end if;
  if exists (select 1 from public.communities c where lower(btrim(c.name)) = lower(btrim(name))) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_create', private.setting('max_communities_created_per_day'), interval '1 day');
  insert into public.communities(name, description, owner)
    values (btrim(name), nullif(btrim(coalesce(description, '')), ''), u) returning id into new_id;
  insert into public.community_members(community_id, user_id, role) values (new_id, u, 'owner');
  return new_id;
end $$;

create or replace function public.list_communities(search text)
returns table(id uuid, name text, description text, member_count bigint, is_member boolean, is_owner boolean)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.description,
         (select count(*) from public.community_members m where m.community_id = c.id),
         private.is_member(c.id, auth.uid()),
         c.owner = auth.uid()
    from public.communities c
   where auth.uid() is not null
     and (search is null or btrim(search) = '' or c.name ilike '%' || btrim(search) || '%')
     and not private.are_blocked(auth.uid(), c.owner)
   order by private.is_member(c.id, auth.uid()) desc, 4 desc, c.name
   limit 100
$$;

create or replace function public.join_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); own uuid;
begin
  select c.owner into own from public.communities c where c.id = community;
  if own is null then raise exception 'Community not found / Komunitas tidak ditemukan'; end if;
  if private.are_blocked(u, own) then raise exception 'Community not available / Komunitas tidak tersedia'; end if;
  if private.is_member(community, u) then return; end if;
  perform private.consume('community_join', private.setting('max_community_joins_per_day'), interval '1 day');
  insert into public.community_members(community_id, user_id) values (community, u) on conflict do nothing;
end $$;

create or replace function public.leave_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Owner cannot leave; delete the community instead / Pemilik tidak bisa keluar; hapus komunitas';
  end if;
  delete from public.community_members where community_id = community and user_id = u;
end $$;

create or replace function public.delete_community(community uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.communities where id = community and owner = u;
  if not found then raise exception 'Only the owner can delete / Hanya pemilik yang dapat menghapus'; end if;
end $$;

create or replace function public.remove_community_member(community uuid, member uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can remove members / Hanya pemilik yang dapat mengeluarkan anggota';
  end if;
  if member = u then raise exception 'Invalid target / Target tidak valid'; end if;
  delete from public.community_members where community_id = community and user_id = member;
end $$;

create or replace function public.send_community_message(community uuid, body text) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  if body is null or char_length(btrim(body)) not between 1 and 2000 then
    raise exception 'Message must be 1-2000 characters / Pesan 1-2000 karakter';
  end if;
  perform private.consume('community_post', private.setting('max_community_posts_per_hour'), interval '1 hour');
  insert into public.community_posts(community_id, author, body) values (community, u, btrim(body))
    returning id into new_id;
  return new_id;
end $$;

create or replace function public.delete_community_message(post uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.community_posts p
   where p.id = post
     and (p.author = u or exists (select 1 from public.communities c where c.id = p.community_id and c.owner = u));
  if not found then raise exception 'Not allowed / Tidak diizinkan'; end if;
end $$;

-- Messages of a community, newest last, with author names (members only).
create or replace function public.community_messages(community uuid, max_rows int)
returns table(id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean)
language sql stable security definer set search_path = '' as $$
  select * from (
    select p.id, p.author, a.display_name, p.body, p.created_at, p.author = auth.uid()
      from public.community_posts p
      join public.profiles a on a.id = p.author
     where p.community_id = community
       and private.is_member(community, auth.uid())
       and not private.are_blocked(auth.uid(), p.author)
     order by p.created_at desc
     limit least(greatest(coalesce(max_rows, 100), 1), 200)
  ) x order by x.created_at
$$;

create or replace function public.report_community_message(post uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); a uuid; c uuid;
begin
  select p.author, p.community_id into a, c from public.community_posts p where p.id = post;
  if a is null or not private.is_member(c, u) then raise exception 'Message not found / Pesan tidak ditemukan'; end if;
  if a = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.reports(reporter, target, reason)
    values (u, a, '[community ' || c::text || ' post ' || post::text || '] ' || btrim(reason));
end $$;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'community_posts') then
    execute 'alter publication supabase_realtime add table public.community_posts';
  end if;
end $$;

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.set_contact_discoverable(boolean), public.match_contacts(text[]),
  public.request_connection(uuid),
  public.create_community(text, text), public.list_communities(text),
  public.join_community(uuid), public.leave_community(uuid), public.delete_community(uuid),
  public.remove_community_member(uuid, uuid), public.send_community_message(uuid, text),
  public.delete_community_message(uuid), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.is_my_community(uuid), public.is_blocked_with(uuid)
from public, anon;
grant execute on function
  public.set_contact_discoverable(boolean), public.match_contacts(text[]),
  public.request_connection(uuid),
  public.create_community(text, text), public.list_communities(text),
  public.join_community(uuid), public.leave_community(uuid), public.delete_community(uuid),
  public.remove_community_member(uuid, uuid), public.send_community_message(uuid, text),
  public.delete_community_message(uuid), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.is_my_community(uuid), public.is_blocked_with(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;
