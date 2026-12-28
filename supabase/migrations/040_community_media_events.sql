-- 040_community_media_events.sql — photos, videos, announcements, a calendar,
-- meet-up invitations with answers, polls, pinned messages, an album, admins
-- and rules in communities (Pak D, 2026-12-28: "di chat communities, tambahkan
-- fitur untuk upload foto, video, announcement", "calendar, ajakan ngumpul
-- dll" and "jalankan semua, sampai nomor 5").
-- Run once AFTER 001-039. Written to be safely re-runnable. Older app versions
-- keep working: they show a short text in place of the new messages.
--
-- Rules
--   * Every member can send photos and videos, invite to a meet-up and start a
--     poll. The owner can make members admin. Owner and admins ("managers")
--     post announcements, pin messages, write the rules, delete messages,
--     cancel meet-ups, close polls and remove members. Admins cannot act
--     against the owner or another admin, and only the owner appoints admins.
--   * Polls show numbers only, never who voted for what.
--   * Files are in the private bucket community-media under <author>/c/...
--     (photo or video) and <author>/t/... (video cover). Only members read
--     them. The server checks type, size and the storage budgets.
--   * The animal check (028) does not apply: chat also needs maps and posters.
--   * After community_content_hide_report_count different trusted reporters
--     (015 rule) a photo, video, poll or meet-up is hidden. Show it again:
--       update public.community_posts set hidden_at = null where id = '...';
--       update public.community_events set hidden_at = null where id = '...';
--   * A new or moved meet-up also appears in the chat, as a message.
begin;

insert into private.settings(key, value, note) values
  ('community_content_hide_report_count', 3,  'Different trusted reporters before a photo, video, poll or meet-up in a community is hidden.'),
  ('max_community_photos_per_day',       40,  'Photos sent to communities per account per 24 h.'),
  ('max_community_videos_per_day',        5,  'Videos sent to communities per account per 24 h.'),
  ('max_community_announcements_per_day', 10, 'Announcements per account per 24 h.'),
  ('max_community_events_per_day',        5,  'New meet-ups per account per 24 h.'),
  ('max_community_event_edits_per_day',   20, 'Meet-up edits per account per 24 h.'),
  ('max_event_answers_per_hour',          60, 'Meet-up answers per account per hour.'),
  ('max_community_polls_per_day',        10, 'New polls per account per 24 h.'),
  ('max_poll_votes_per_hour',            60, 'Poll votes per account per hour.'),
  ('max_community_pins',                  3, 'Pinned messages per community; pinning one more unpins the oldest.'),
  ('max_community_admins',               10, 'Admins per community.'),
  ('max_community_storage_mb_user',       50, 'Photos and videos in communities per account (MB).'),
  ('max_community_storage_mb_total',      150,'Photos and videos in all communities (MB). Free plan = 1 GB for everything; raise after upgrading.'),
  ('community_media_pending_max',         6,  'Files in community-media per account not attached to a message.'),
  ('community_uploads_per_hour',          40, 'Files uploaded to community-media per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Admins and rules
------------------------------------------------------------------------------
alter table public.community_members drop constraint if exists community_members_role_check;
alter table public.community_members add constraint community_members_role_check
  check (role in ('owner', 'admin', 'member'));
alter table public.communities add column if not exists rules text;
alter table public.communities drop constraint if exists communities_rules_length;
alter table public.communities add constraint communities_rules_length
  check (rules is null or char_length(rules) between 1 and 2000);
drop trigger if exists tolak_kata_kasar on public.communities;
create trigger tolak_kata_kasar before insert or update on public.communities
  for each row execute function private.tolak_kata_kasar('name:nama', 'description:teks', 'rules:teks');

create or replace function private.community_role(c uuid, u uuid) returns text
language sql stable security definer set search_path = '' as $$
  select m.role from public.community_members m where m.community_id = c and m.user_id = u
$$;
create or replace function private.is_manager(c uuid, u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(private.community_role(c, u) in ('owner', 'admin'), false)
$$;
-- The owner acts on everybody else, an admin only on ordinary members (or on
-- somebody who already left).
create or replace function private.can_manage(c uuid, u uuid, other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select u is distinct from other
     and case private.community_role(c, u)
           when 'owner' then true
           when 'admin' then coalesce(private.community_role(c, other), 'member') = 'member'
           else false end
$$;

create or replace function public.set_community_admin(community uuid, member uuid, admin boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.community_role(community, u) is distinct from 'owner' then
    raise exception 'Only the owner can do this / Hanya pemilik yang dapat melakukan ini';
  end if;
  if member is null or member = u or not private.is_member(community, member) then
    raise exception 'Invalid target / Target tidak valid';
  end if;
  perform 1 from public.communities c where c.id = community for update;
  if coalesce(admin, false)
     and (select count(*) from public.community_members m
           where m.community_id = community and m.role = 'admin' and m.user_id <> member)
         >= private.setting('max_community_admins') then
    raise exception 'Admin limit reached / Batas jumlah admin tercapai';
  end if;
  update public.community_members m set role = case when coalesce(admin, false) then 'admin' else 'member' end
   where m.community_id = community and m.user_id = member;
end $$;

create or replace function public.set_community_rules(community uuid, rules text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); txt text := nullif(btrim(coalesce(rules, '')), '');
begin
  if not private.is_manager(community, u) then
    raise exception 'Only the owner or an admin can do this / Hanya pemilik atau admin yang dapat melakukan ini';
  end if;
  if char_length(txt) > 2000 then raise exception 'Rules max 2000 characters / Aturan maks. 2000 karakter'; end if;
  perform private.consume('community_edit', private.setting('max_community_edits_per_day'), interval '1 day');
  update public.communities c set rules = txt where c.id = community;
end $$;

-- Replaces 008: admins too.
create or replace function public.remove_community_member(community uuid, member uuid, ban boolean default true)
returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.is_manager(community, u) then
    raise exception 'Only the owner or an admin can remove members / Hanya pemilik atau admin yang dapat mengeluarkan anggota';
  end if;
  if member is null or not private.can_manage(community, u, member) then
    raise exception 'Invalid target / Target tidak valid';
  end if;
  perform private.consume('community_remove', private.setting('max_community_removals_per_day'), interval '1 day');
  delete from public.community_members where community_id = community and user_id = member;
  if coalesce(ban, true) then
    insert into public.community_bans(community_id, user_id, banned_by) values (community, member, u)
      on conflict do nothing;
  end if;
end $$;

create or replace function public.community_member_list(community uuid)
returns table(user_id uuid, display_name text, avatar_path text, role text, joined_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.user_id, p.display_name, p.avatar_path, m.role, m.joined_at
    from public.community_members m
    join public.profiles p on p.id = m.user_id
   where m.community_id = community
     and private.is_member(community, auth.uid())
     and not private.are_blocked(auth.uid(), m.user_id)
   order by case m.role when 'owner' then 0 when 'admin' then 1 else 2 end, m.joined_at
   limit 500
$$;

-- Replaces 008: an admin inherits the community before other members.
create or replace function private.handover_communities() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; heir uuid;
begin
  for r in select c.id from public.communities c where c.owner = old.id loop
    select m.user_id into heir from public.community_members m
     where m.community_id = r.id and m.user_id <> old.id
     order by (m.role = 'admin') desc, m.joined_at limit 1;
    if heir is not null then
      update public.communities set owner = heir where id = r.id;
      update public.community_members set role = 'owner' where community_id = r.id and user_id = heir;
    end if;
  end loop;
  return old;
end $$;

-- 036 plus my role and the rules (return type changes: drop first).
drop function if exists public.list_communities(text);
create function public.list_communities(search text)
returns table(id uuid, name text, description text, member_count bigint, is_member boolean, is_owner boolean,
              photo_path text, is_admin boolean, rules text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.description,
         (select count(*) from public.community_members m where m.community_id = c.id),
         private.is_member(c.id, auth.uid()),
         c.owner = auth.uid(),
         case when c.photo_hidden_at is null then c.photo_path end,
         coalesce(private.community_role(c.id, auth.uid()) = 'admin', false),
         c.rules
    from public.communities c
   where auth.uid() is not null
     and (search is null or btrim(search) = '' or c.name ilike '%' || btrim(search) || '%')
     and not private.are_blocked(auth.uid(), c.owner)
   order by private.is_member(c.id, auth.uid()) desc, 4 desc, c.name
   limit 100
$$;

------------------------------------------------------------------------------
-- 2. Meet-ups and polls
------------------------------------------------------------------------------
create table if not exists public.community_events(
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  creator uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 80),
  description text check (description is null or char_length(description) <= 1000),
  place text not null check (char_length(btrim(place)) between 3 and 200),
  starts_at timestamptz not null,
  ends_at timestamptz check (ends_at is null or ends_at > starts_at),
  cancelled_at timestamptz,
  moved_at timestamptz,
  hidden_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists community_events_by_time on public.community_events(community_id, starts_at);
create index if not exists community_events_creator on public.community_events(creator);

create table if not exists public.community_event_answers(
  event_id uuid not null references public.community_events(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  answer text not null check (answer in ('going', 'maybe', 'no')),
  answered_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
create index if not exists community_event_answers_user on public.community_event_answers(user_id);

create table if not exists public.community_polls(
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  creator uuid not null references public.profiles(id) on delete cascade,
  question text not null check (char_length(btrim(question)) between 3 and 200),
  multiple boolean not null default false,
  closes_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists community_polls_community on public.community_polls(community_id);
create index if not exists community_polls_creator on public.community_polls(creator);
create table if not exists public.community_poll_options(
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references public.community_polls(id) on delete cascade,
  position int not null,
  label text not null check (char_length(btrim(label)) between 1 and 80),
  unique (poll_id, position),
  unique (poll_id, id)
);
create table if not exists public.community_poll_votes(
  poll_id uuid not null references public.community_polls(id) on delete cascade,
  option_id uuid not null,
  user_id uuid not null references public.profiles(id) on delete cascade,
  primary key (option_id, user_id),
  foreign key (poll_id, option_id) references public.community_poll_options(poll_id, id) on delete cascade
);
create index if not exists community_poll_votes_poll on public.community_poll_votes(poll_id, user_id);
create index if not exists community_poll_votes_user on public.community_poll_votes(user_id);

-- Only through the functions below.
do $$ declare t text;
begin
  foreach t in array array['community_events', 'community_event_answers', 'community_polls',
                           'community_poll_options', 'community_poll_votes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

drop trigger if exists tolak_kata_kasar on public.community_polls;
create trigger tolak_kata_kasar before insert or update on public.community_polls
  for each row execute function private.tolak_kata_kasar('question:teks');
drop trigger if exists tolak_kata_kasar on public.community_poll_options;
create trigger tolak_kata_kasar before insert or update on public.community_poll_options
  for each row execute function private.tolak_kata_kasar('label:teks');

drop trigger if exists tolak_kata_kasar on public.community_events;
create trigger tolak_kata_kasar before insert or update on public.community_events
  for each row execute function private.tolak_kata_kasar('title:nama', 'description:teks', 'place:teks');

------------------------------------------------------------------------------
-- 3. Messages: photo, video, announcement, meet-up, poll, pin
------------------------------------------------------------------------------
alter table public.community_posts
  add column if not exists announcement boolean not null default false,
  add column if not exists media_kind text,
  add column if not exists media_path text,
  add column if not exists thumb_path text,
  add column if not exists duration_s numeric,
  add column if not exists hidden_at timestamptz,
  add column if not exists pinned_at timestamptz,
  add column if not exists event_id uuid references public.community_events(id) on delete cascade,
  add column if not exists poll_id uuid references public.community_polls(id) on delete cascade;
alter table public.community_posts drop constraint if exists community_posts_body_check;
alter table public.community_posts add constraint community_posts_body_check
  check (char_length(body) <= 2000 and (char_length(body) >= 1 or media_path is not null));
alter table public.community_posts drop constraint if exists community_posts_media_check;
alter table public.community_posts add constraint community_posts_media_check check (
  (media_kind is null and media_path is null and thumb_path is null)
  or (media_kind in ('photo', 'video') and media_path is not null
      and media_path like author::text || '/c/%'
      and (thumb_path is null or (media_kind = 'video' and thumb_path like author::text || '/t/%'))));
create unique index if not exists community_posts_media_path on public.community_posts(media_path);
create unique index if not exists community_posts_thumb_path on public.community_posts(thumb_path);
create index if not exists community_posts_event on public.community_posts(event_id) where event_id is not null;
create index if not exists community_posts_poll on public.community_posts(poll_id) where poll_id is not null;
create index if not exists community_posts_pinned on public.community_posts(community_id) where pinned_at is not null;
create index if not exists community_posts_album
  on public.community_posts(community_id, created_at desc) where media_kind is not null;
create index if not exists community_posts_announcements
  on public.community_posts(community_id, created_at desc) where announcement;

-- Used by Realtime: hidden messages are not delivered to others.
drop policy if exists posts_read on public.community_posts;
create policy posts_read on public.community_posts for select to authenticated
  using (public.is_my_community(community_id) and not public.is_blocked_with(author)
         and (hidden_at is null or author = auth.uid()));

------------------------------------------------------------------------------
-- 4. Files
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('community-media', 'community-media', false, 20971520,
        array['image/jpeg', 'video/mp4', 'video/quicktime'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function private.community_media_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'community-media'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

create or replace function private.community_media_attached(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.community_posts p where p.media_path = p_name)
      or exists (select 1 from public.community_posts p where p.thumb_path = p_name)
$$;

create or replace function public.can_upload_community_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or coalesce((storage.foldername(p_name))[2], '') not in ('c', 't') then
    return false;
  end if;
  if not exists (select 1 from public.community_members m where m.user_id = u) then return false; end if;
  select count(*) filter (where not private.community_media_attached(o.name)),
         count(*) filter (where o.created_at > now() - interval '1 hour')
    into pending, recent
    from storage.objects o
   where o.bucket_id = 'community-media' and (storage.foldername(o.name))[1] = u::text;
  return pending < private.setting('community_media_pending_max')
     and recent < private.setting('community_uploads_per_hour')
     and private.community_media_bytes(u) < private.setting('max_community_storage_mb_user') * 1048576
     and private.community_media_bytes(null) < private.setting('max_community_storage_mb_total') * 1048576;
end $$;

create or replace function public.can_read_community_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.community_posts p
                      where (p.media_path = p_name or p.thumb_path = p_name)
                        and p.hidden_at is null
                        and private.is_member(p.community_id, auth.uid())
                        and not private.are_blocked(auth.uid(), p.author)))
$$;

drop policy if exists community_media_read on storage.objects;
create policy community_media_read on storage.objects for select to authenticated
  using (bucket_id = 'community-media' and public.can_read_community_media(name));
drop policy if exists community_media_insert on storage.objects;
create policy community_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'community-media' and public.can_upload_community_media(name));
drop policy if exists community_media_delete on storage.objects;
create policy community_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'community-media' and (storage.foldername(name))[1] = auth.uid()::text);

-- Files of no message, for the daily Edge Function cleanup-post-media.
create or replace function public.admin_orphan_community_media(lim int default 500) returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name from storage.objects o
   where o.bucket_id = 'community-media'
     and o.created_at < now() - interval '1 day'
     and not private.community_media_attached(o.name)
   order by o.created_at
   limit least(greatest(coalesce(lim, 500), 1), 1000)
$$;

------------------------------------------------------------------------------
-- 5. Send, read and report messages
------------------------------------------------------------------------------
create or replace function public.send_community_post(
  community uuid, body text, announcement boolean default false, media_kind text default null,
  media_path text default null, thumb_path text default null, duration_s numeric default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user(); new_id uuid; txt text := btrim(coalesce(body, ''));
  sz bigint; mime text; t_sz bigint; t_mime text;
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  if char_length(txt) > 2000 or (txt = '' and media_path is null) then
    raise exception 'Message must be 1-2000 characters / Pesan 1-2000 karakter';
  end if;
  if coalesce(announcement, false) then
    if not private.is_manager(community, u) then
      raise exception 'Only the owner or an admin can post announcements / Hanya pemilik atau admin yang dapat membuat pengumuman';
    end if;
    if txt = '' then raise exception 'Write the announcement / Tulis isi pengumuman'; end if;
  end if;

  if media_path is null then
    if media_kind is not null or thumb_path is not null then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
  else
    if media_kind is null or media_kind not in ('photo', 'video')
       or media_path not like u::text || '/c/%'
       or private.community_media_attached(media_path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime from storage.objects o where o.bucket_id = 'community-media' and o.name = media_path;
    if sz is null then
      raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi';
    end if;
    if media_kind = 'photo' then
      if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
      if mime <> 'image/jpeg' or sz > private.setting('post_photo_max_bytes') then
        raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
      end if;
    else
      if mime not in ('video/mp4', 'video/quicktime') then
        raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
      end if;
      if sz > private.setting('post_video_max_bytes') then
        raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
      end if;
      if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
        raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
      end if;
      if thumb_path is not null then
        select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
               lower(coalesce(o.metadata ->> 'mimetype', ''))
          into t_sz, t_mime from storage.objects o
         where o.bucket_id = 'community-media' and o.name = thumb_path;
        if t_sz is null or t_mime <> 'image/jpeg' or t_sz > private.setting('post_thumb_max_bytes')
           or thumb_path not like u::text || '/t/%' or private.community_media_attached(thumb_path) then
          raise exception 'Invalid video cover / Sampul video tidak valid';
        end if;
      end if;
    end if;
    perform pg_advisory_xact_lock(hashtextextended('community_media_budget', 0));
    if private.community_media_bytes(u) > private.setting('max_community_storage_mb_user') * 1048576 then
      raise exception 'Your storage for communities is full; delete old photos or videos first / Ruang komunitas Anda penuh; hapus foto atau video lama dulu';
    end if;
    if private.community_media_bytes(null) > private.setting('max_community_storage_mb_total') * 1048576 then
      raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
    end if;
    if media_kind = 'photo' then
      perform private.consume('community_photo', private.setting('max_community_photos_per_day'), interval '1 day');
    else
      perform private.consume('community_video', private.setting('max_community_videos_per_day'), interval '1 day');
    end if;
  end if;

  perform private.consume('community_post', private.setting('max_community_posts_per_hour'), interval '1 hour');
  if coalesce(announcement, false) then
    perform private.consume('community_announcement', private.setting('max_community_announcements_per_day'), interval '1 day');
  end if;
  insert into public.community_posts(community_id, author, body, announcement, media_kind, media_path, thumb_path, duration_s)
    values (community, u, txt, coalesce(announcement, false), media_kind, media_path, thumb_path,
            case when media_kind = 'video' then duration_s end)
    returning id into new_id;
  return new_id;
end $$;

-- Newest last. only_kind: null = all, 'announcement', 'pinned' or 'media'
-- (album). Hidden messages only for their author.
create or replace function public.community_feed(
  community uuid, max_rows int default 200, only_kind text default null, before timestamptz default null)
returns table(id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean,
              announcement boolean, media_kind text, media_path text, thumb_path text, duration_s numeric,
              event_id uuid, poll_id uuid, pinned boolean, hidden boolean, can_delete boolean)
language sql stable security definer set search_path = '' as $$
  select * from (
    select p.id, p.author, a.display_name, p.body, p.created_at, p.author = auth.uid(),
           p.announcement, p.media_kind, p.media_path, p.thumb_path, p.duration_s,
           p.event_id, p.poll_id, p.pinned_at is not null, p.hidden_at is not null,
           p.author = auth.uid() or private.can_manage(community, auth.uid(), p.author)
      from public.community_posts p
      join public.profiles a on a.id = p.author
     where p.community_id = community
       and private.is_member(community, auth.uid())
       and not private.are_blocked(auth.uid(), p.author)
       and (p.hidden_at is null or p.author = auth.uid())
       and case only_kind when 'announcement' then p.announcement
                          when 'pinned' then p.pinned_at is not null
                          when 'media' then p.media_kind is not null
                          else only_kind is null end
       and (before is null or p.created_at < before)
     order by p.created_at desc
     limit least(greatest(coalesce(max_rows, 200), 1), 200)
  ) x order by x.created_at
$$;

-- For app versions before 040: the new kinds as a short text.
create or replace function public.community_messages(community uuid, max_rows int)
returns table(id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean)
language sql stable security definer set search_path = '' as $$
  select f.id, f.author, f.author_name,
         case when f.event_id is not null then '📅 '
              when f.poll_id is not null then '📊 '
              when f.media_kind = 'photo' then '📷 '
              when f.media_kind = 'video' then '🎬 '
              when f.announcement then '📢 ' else '' end
         || case when f.body <> '' then f.body
                 else '(perbarui aplikasi untuk melihat / update the app to view)' end,
         f.created_at, f.mine
    from public.community_feed(community, max_rows) f
$$;

-- Replaces 008: admins too; a poll goes with its message. A meet-up stays in
-- the calendar when only its message is deleted.
create or replace function public.delete_community_message(post uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); c uuid; poll uuid;
begin
  delete from public.community_posts p
   where p.id = post and private.is_member(p.community_id, u)
     and (p.author = u or private.can_manage(p.community_id, u, p.author))
  returning p.community_id, p.poll_id into c, poll;
  if c is null then
    -- The author may also delete after leaving.
    delete from public.community_posts p where p.id = post and p.author = u
    returning p.community_id, p.poll_id into c, poll;
  end if;
  if c is null then raise exception 'Not allowed / Tidak diizinkan'; end if;
  delete from public.community_polls x where x.id = poll;
  insert into public.community_post_deletions(post_id, community_id) values (post, c) on conflict do nothing;
  delete from public.community_post_deletions d where d.deleted_at < now() - interval '7 days';
end $$;

-- Owner and admins. Pinning one too many unpins the oldest.
create or replace function public.pin_community_message(post uuid, pinned boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); c uuid;
begin
  select p.community_id into c from public.community_posts p where p.id = post and p.hidden_at is null;
  if c is null or not private.is_member(c, u) then
    raise exception 'Message not found / Pesan tidak ditemukan';
  end if;
  if not private.is_manager(c, u) then
    raise exception 'Only the owner or an admin can do this / Hanya pemilik atau admin yang dapat melakukan ini';
  end if;
  perform private.consume('community_pin', private.setting('max_community_posts_per_hour'), interval '1 hour');
  perform 1 from public.communities x where x.id = c for update;
  update public.community_posts p
     set pinned_at = case when coalesce(pinned, false) then clock_timestamp() end where p.id = post;
  update public.community_posts p set pinned_at = null
   where p.id in (select x.id from public.community_posts x
                   where x.community_id = c and x.pinned_at is not null
                   order by x.pinned_at desc offset private.setting('max_community_pins')::int);
end $$;

create or replace function public.report_community_message(post uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); a uuid; c uuid; hideable boolean; mark text; n int;
begin
  select p.author, p.community_id, p.media_path is not null or p.poll_id is not null into a, c, hideable
    from public.community_posts p where p.id = post and p.hidden_at is null;
  if a is null or not private.is_member(c, u) then raise exception 'Message not found / Pesan tidak ditemukan'; end if;
  if a = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[community ' || c::text || ' post ' || post::text || '] ';
  insert into public.reports(reporter, target, reason) values (u, a, mark || btrim(reason));
  if not hideable then return; end if;
  select count(distinct r.reporter) into n from public.reports r
   where r.target = a and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('community_content_hide_report_count') then
    update public.community_posts p set hidden_at = now(), pinned_at = null where p.id = post;
  end if;
end $$;

------------------------------------------------------------------------------
-- 6. Calendar and meet-ups
------------------------------------------------------------------------------
create or replace function private.event_ended(starts timestamptz, ends timestamptz) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(ends, starts + interval '3 hours') < now()
$$;

-- Meet-up the caller may see, or an error.
create or replace function private.visible_event(event uuid, u uuid) returns public.community_events
language plpgsql stable security definer set search_path = '' as $$
declare e public.community_events;
begin
  select * into e from public.community_events x where x.id = event;
  if e.id is null or not private.is_member(e.community_id, u) or private.are_blocked(u, e.creator)
     or (e.hidden_at is not null and e.creator <> u) then
    raise exception 'Meet-up not found / Acara tidak ditemukan';
  end if;
  return e;
end $$;

create or replace function private.check_event(title text, description text, place text, ends_at timestamptz, starts_at timestamptz)
returns void language plpgsql stable set search_path = '' as $$
begin
  if title is null or char_length(btrim(title)) not between 3 and 80 then
    raise exception 'Title 3-80 characters / Judul 3-80 karakter';
  end if;
  if place is null or char_length(btrim(place)) not between 3 and 200 then
    raise exception 'Place 3-200 characters / Tempat 3-200 karakter';
  end if;
  if char_length(coalesce(description, '')) > 1000 then
    raise exception 'Notes max 1000 characters / Catatan maks. 1000 karakter';
  end if;
  if starts_at is null or starts_at > now() + interval '1 year' then
    raise exception 'Choose a date within one year / Pilih tanggal dalam satu tahun ke depan';
  end if;
  if ends_at is not null and (ends_at <= starts_at or ends_at > starts_at + interval '7 days') then
    raise exception 'The end must be after the start, at most 7 days / Waktu selesai harus setelah mulai, maks. 7 hari';
  end if;
end $$;

create or replace function public.create_community_event(
  community uuid, title text, place text, starts_at timestamptz,
  ends_at timestamptz default null, description text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid;
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  perform private.check_event(title, description, place, ends_at, starts_at);
  if starts_at <= now() then
    raise exception 'Choose a time in the future / Pilih waktu yang akan datang';
  end if;
  perform private.consume('community_event', private.setting('max_community_events_per_day'), interval '1 day');
  insert into public.community_events(community_id, creator, title, description, place, starts_at, ends_at)
    values (community, u, btrim(title), nullif(btrim(coalesce(description, '')), ''), btrim(place), starts_at, ends_at)
    returning id into new_id;
  insert into public.community_event_answers(event_id, user_id, answer) values (new_id, u, 'going');
  insert into public.community_posts(community_id, author, body, event_id) values (community, u, btrim(title), new_id);
  return new_id;
end $$;

-- Creator only. A new time or place brings the invitation back to the bottom
-- of the chat, so people who already answered see it.
create or replace function public.update_community_event(
  event uuid, title text, place text, starts_at timestamptz,
  ends_at timestamptz default null, description text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); e public.community_events; moved boolean; pin timestamptz;
begin
  e := private.visible_event(event, u);
  if e.creator <> u then raise exception 'Not allowed / Tidak diizinkan'; end if;
  if e.cancelled_at is not null or private.event_ended(e.starts_at, e.ends_at) then
    raise exception 'This meet-up is over or cancelled / Acara sudah selesai atau dibatalkan';
  end if;
  perform private.check_event(title, description, place, ends_at, starts_at);
  if starts_at <> e.starts_at and starts_at <= now() then
    raise exception 'Choose a time in the future / Pilih waktu yang akan datang';
  end if;
  perform private.consume('community_event_edit', private.setting('max_community_event_edits_per_day'), interval '1 day');
  moved := starts_at <> e.starts_at or ends_at is distinct from e.ends_at or btrim(place) <> e.place;
  update public.community_events x
     set title = btrim(title), description = nullif(btrim(coalesce(description, '')), ''), place = btrim(place),
         starts_at = starts_at, ends_at = ends_at,
         moved_at = case when moved then now() else x.moved_at end
   where x.id = event;
  if moved then
    select max(p.pinned_at) into pin from public.community_posts p where p.event_id = event;
    delete from public.community_posts p where p.event_id = event;
    insert into public.community_posts(community_id, author, body, event_id, hidden_at, pinned_at)
      values (e.community_id, u, btrim(title), event, e.hidden_at, pin);
  else
    update public.community_posts p set body = btrim(title) where p.event_id = event;
  end if;
end $$;

-- Creator, owner or admin. It stays visible as cancelled.
create or replace function public.cancel_community_event(event uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); e public.community_events;
begin
  e := private.visible_event(event, u);
  if e.creator <> u and not private.can_manage(e.community_id, u, e.creator) then
    raise exception 'Not allowed / Tidak diizinkan';
  end if;
  if private.event_ended(e.starts_at, e.ends_at) then
    raise exception 'This meet-up is over or cancelled / Acara sudah selesai atau dibatalkan';
  end if;
  update public.community_events x set cancelled_at = coalesce(x.cancelled_at, now()) where x.id = event;
  -- Tells open chats (Realtime) to load again.
  update public.community_posts p set body = p.body where p.event_id = event;
end $$;

create or replace function public.answer_community_event(event uuid, answer text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); e public.community_events;
begin
  e := private.visible_event(event, u);
  if answer is null or answer not in ('going', 'maybe', 'no') then
    raise exception 'Invalid value / Nilai tidak valid';
  end if;
  if e.cancelled_at is not null or private.event_ended(e.starts_at, e.ends_at) then
    raise exception 'This meet-up is over or cancelled / Acara sudah selesai atau dibatalkan';
  end if;
  perform private.consume('event_answer', private.setting('max_event_answers_per_hour'), interval '1 hour');
  insert into public.community_event_answers as x (event_id, user_id, answer) values (event, u, answer)
    on conflict (event_id, user_id) do update set answer = excluded.answer, answered_at = now();
end $$;

create or replace function public.community_event_list(community uuid, since timestamptz default null)
returns table(id uuid, creator uuid, creator_name text, title text, description text, place text,
              starts_at timestamptz, ends_at timestamptz, cancelled boolean, moved boolean, ended boolean,
              going bigint, maybe bigint, my_answer text, mine boolean, can_cancel boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.creator, a.display_name, e.title, e.description, e.place, e.starts_at, e.ends_at,
         e.cancelled_at is not null, e.moved_at is not null, private.event_ended(e.starts_at, e.ends_at),
         (select count(*) from public.community_event_answers x where x.event_id = e.id and x.answer = 'going'),
         (select count(*) from public.community_event_answers x where x.event_id = e.id and x.answer = 'maybe'),
         (select x.answer from public.community_event_answers x where x.event_id = e.id and x.user_id = auth.uid()),
         e.creator = auth.uid(),
         e.creator = auth.uid() or private.can_manage(e.community_id, auth.uid(), e.creator)
    from public.community_events e
    join public.profiles a on a.id = e.creator
   where e.community_id = community
     and private.is_member(community, auth.uid())
     and not private.are_blocked(auth.uid(), e.creator)
     and (e.hidden_at is null or e.creator = auth.uid())
     and e.starts_at >= coalesce(since, now() - interval '90 days')
   order by e.starts_at, e.id
   limit 300
$$;

create or replace function public.community_event_guests(event uuid)
returns table(user_id uuid, display_name text, answer text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  perform private.visible_event(event, u);
  return query
    select x.user_id, p.display_name, x.answer
      from public.community_event_answers x
      join public.profiles p on p.id = x.user_id
     where x.event_id = event and x.answer <> 'no' and not private.are_blocked(u, x.user_id)
     order by x.answer, x.answered_at
     limit 500;
end $$;

create or replace function public.report_community_event(event uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); e public.community_events; mark text; n int;
begin
  e := private.visible_event(event, u);
  if e.creator = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1800 then
    raise exception 'Reason required (max 1800 characters) / Alasan wajib (maks. 1800 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[community ' || e.community_id::text || ' event ' || event::text || '] ';
  insert into public.reports(reporter, target, reason) values (u, e.creator, mark || btrim(reason));
  select count(distinct r.reporter) into n from public.reports r
   where r.target = e.creator and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('community_content_hide_report_count') then
    update public.community_events x set hidden_at = now() where x.id = event;
    update public.community_posts p set hidden_at = now(), pinned_at = null where p.event_id = event;
  end if;
end $$;

------------------------------------------------------------------------------
-- 7. Polls
------------------------------------------------------------------------------
create or replace function public.create_community_poll(
  community uuid, question text, options text[], multiple boolean default false, closes_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); new_id uuid; clean text[];
begin
  if not private.is_member(community, u) then
    raise exception 'Join the community first / Gabung komunitas dulu';
  end if;
  if question is null or char_length(btrim(question)) not between 3 and 200 then
    raise exception 'Question 3-200 characters / Pertanyaan 3-200 karakter';
  end if;
  select coalesce(array_agg(btrim(o) order by n), '{}') into clean
    from unnest(options) with ordinality x(o, n) where btrim(coalesce(o, '')) <> '';
  if cardinality(clean) not between 2 and 10
     or exists (select 1 from unnest(clean) o where char_length(o) > 80)
     or (select count(distinct lower(o)) from unnest(clean) o) <> cardinality(clean) then
    raise exception 'Give 2-10 different choices, max 80 characters each / Isi 2-10 pilihan berbeda, maks. 80 karakter';
  end if;
  if closes_at is not null and (closes_at <= now() or closes_at > now() + interval '90 days') then
    raise exception 'Choose a closing time within 90 days / Pilih waktu tutup dalam 90 hari ke depan';
  end if;
  perform private.consume('community_poll', private.setting('max_community_polls_per_day'), interval '1 day');
  insert into public.community_polls(community_id, creator, question, multiple, closes_at)
    values (community, u, btrim(question), coalesce(multiple, false), closes_at) returning id into new_id;
  insert into public.community_poll_options(poll_id, position, label)
    select new_id, n, o from unnest(clean) with ordinality x(o, n);
  insert into public.community_posts(community_id, author, body, poll_id) values (community, u, btrim(question), new_id);
  return new_id;
end $$;

-- Replaces my earlier choice; an empty list takes my vote back.
create or replace function public.vote_community_poll(poll uuid, choices uuid[]) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); p public.community_polls; picked uuid[];
begin
  -- Locked, so two votes of one person at the same moment do not add up.
  select * into p from public.community_polls x where x.id = poll for update;
  if p.id is null or not private.is_member(p.community_id, u) or private.are_blocked(u, p.creator)
     or not exists (select 1 from public.community_posts c
                     where c.poll_id = poll and (c.hidden_at is null or c.author = u)) then
    raise exception 'Poll not found / Polling tidak ditemukan';
  end if;
  if p.closes_at is not null and p.closes_at <= now() then
    raise exception 'This poll is closed / Polling sudah ditutup';
  end if;
  select coalesce(array_agg(distinct c), '{}') into picked from unnest(choices) c;
  if (cardinality(picked) > 1 and not p.multiple)
     or exists (select 1 from unnest(picked) c
                 where not exists (select 1 from public.community_poll_options o where o.poll_id = poll and o.id = c)) then
    raise exception 'Invalid value / Nilai tidak valid';
  end if;
  perform private.consume('poll_vote', private.setting('max_poll_votes_per_hour'), interval '1 hour');
  delete from public.community_poll_votes v where v.poll_id = poll and v.user_id = u;
  insert into public.community_poll_votes(poll_id, option_id, user_id) select poll, c, u from unnest(picked) c;
end $$;

create or replace function public.close_community_poll(poll uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); p public.community_polls;
begin
  select * into p from public.community_polls x where x.id = poll;
  if p.id is null or not private.is_member(p.community_id, u)
     or (p.creator <> u and not private.can_manage(p.community_id, u, p.creator)) then
    raise exception 'Not allowed / Tidak diizinkan';
  end if;
  update public.community_polls x set closes_at = least(coalesce(x.closes_at, now()), now()) where x.id = poll;
  update public.community_posts c set body = c.body where c.poll_id = poll;  -- Realtime
end $$;

-- options: [{"id", "label", "votes", "mine"}] in order. Numbers only.
create or replace function public.community_poll_list(ids uuid[])
returns table(id uuid, question text, multiple boolean, closes_at timestamptz, closed boolean,
              voters bigint, can_close boolean, options jsonb)
language sql stable security definer set search_path = '' as $$
  select p.id, p.question, p.multiple, p.closes_at, coalesce(p.closes_at <= now(), false),
         (select count(distinct v.user_id) from public.community_poll_votes v where v.poll_id = p.id),
         p.creator = auth.uid() or private.can_manage(p.community_id, auth.uid(), p.creator),
         (select jsonb_agg(jsonb_build_object(
                   'id', o.id, 'label', o.label,
                   'votes', (select count(*) from public.community_poll_votes v where v.option_id = o.id),
                   'mine', exists (select 1 from public.community_poll_votes v
                                    where v.option_id = o.id and v.user_id = auth.uid())) order by o.position)
            from public.community_poll_options o where o.poll_id = p.id)
    from public.community_polls p
   where p.id = any(ids[1:200])
     and private.is_member(p.community_id, auth.uid())
     and not private.are_blocked(auth.uid(), p.creator)
     and exists (select 1 from public.community_posts c
                  where c.poll_id = p.id and (c.hidden_at is null or c.author = auth.uid()))
$$;

-- Who leaves (or is removed) no longer counts as coming, nor in open polls.
create or replace function private.forget_event_answers() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.community_event_answers x using public.community_events e
   where x.event_id = e.id and x.user_id = old.user_id and e.community_id = old.community_id
     and not private.event_ended(e.starts_at, e.ends_at);
  delete from public.community_poll_votes v using public.community_polls p
   where v.poll_id = p.id and v.user_id = old.user_id and p.community_id = old.community_id
     and (p.closes_at is null or p.closes_at > now());
  return old;
end $$;
drop trigger if exists community_members_forget_answers on public.community_members;
create trigger community_members_forget_answers after delete on public.community_members
  for each row execute function private.forget_event_answers();

------------------------------------------------------------------------------
-- 8. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_upload_community_media(text), public.can_read_community_media(text),
  public.admin_orphan_community_media(int),
  public.send_community_post(uuid, text, boolean, text, text, text, numeric),
  public.community_feed(uuid, int, text, timestamptz), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.create_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.update_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.cancel_community_event(uuid), public.answer_community_event(uuid, text),
  public.community_event_list(uuid, timestamptz), public.community_event_guests(uuid),
  public.set_community_admin(uuid, uuid, boolean), public.set_community_rules(uuid, text),
  public.remove_community_member(uuid, uuid, boolean), public.community_member_list(uuid),
  public.list_communities(text), public.delete_community_message(uuid),
  public.pin_community_message(uuid, boolean),
  public.create_community_poll(uuid, text, text[], boolean, timestamptz),
  public.vote_community_poll(uuid, uuid[]), public.close_community_poll(uuid),
  public.community_poll_list(uuid[]),
  public.report_community_event(uuid, text)
from public, anon, authenticated;
grant execute on function
  public.can_upload_community_media(text), public.can_read_community_media(text),
  public.send_community_post(uuid, text, boolean, text, text, text, numeric),
  public.community_feed(uuid, int, text, timestamptz), public.community_messages(uuid, int),
  public.report_community_message(uuid, text),
  public.create_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.update_community_event(uuid, text, text, timestamptz, timestamptz, text),
  public.cancel_community_event(uuid), public.answer_community_event(uuid, text),
  public.community_event_list(uuid, timestamptz), public.community_event_guests(uuid),
  public.set_community_admin(uuid, uuid, boolean), public.set_community_rules(uuid, text),
  public.remove_community_member(uuid, uuid, boolean), public.community_member_list(uuid),
  public.list_communities(text), public.delete_community_message(uuid),
  public.pin_community_message(uuid, boolean),
  public.create_community_poll(uuid, text, text[], boolean, timestamptz),
  public.vote_community_poll(uuid, uuid[]), public.close_community_poll(uuid),
  public.community_poll_list(uuid[]),
  public.report_community_event(uuid, text)
to authenticated;
grant execute on function public.admin_orphan_community_media(int) to service_role;
revoke all on function
  private.community_role(uuid, uuid), private.is_manager(uuid, uuid), private.can_manage(uuid, uuid, uuid),
  private.community_media_bytes(uuid), private.community_media_attached(text),
  private.event_ended(timestamptz, timestamptz), private.visible_event(uuid, uuid),
  private.check_event(text, text, text, timestamptz, timestamptz), private.forget_event_answers()
from public, anon, authenticated;

commit;
