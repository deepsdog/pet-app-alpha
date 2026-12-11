-- 014_pet_posts.sql — Version 0.6.1-dev: pet photo and video posts on every
-- owner's profile ("like Instagram, pets only"), likes, comments, reports.
-- Run once AFTER 001-013. Written to be safely re-runnable.
--
-- Rules
-- * Every post must be tagged with one of the author's own pets (pets only).
-- * Visibility per post, chosen by the owner (default 'friends'):
--   'friends' = who can see the owner's profile (private.can_view): friends
--   (accepted/pending) and strangers under the 100 m map rule;
--   'public'  = every signed-in Kumpaw user (tab "Jelajah"), not the open web.
--   Never blocked users. Hidden posts are seen by their owner only.
-- * Media live in the private bucket pet-posts under <owner_id>/p/... (photo
--   or video) and <owner_id>/t/... (video cover). The server checks that the
--   file was really uploaded, its type and its size (from storage metadata),
--   per-account quota and a project-wide budget that keeps the Supabase Free
--   plan (1 GB storage) from filling up.
-- * Reports with category; after N different reporters (default 3) a post is
--   hidden automatically until an administrator reviews it.
-- * All access goes through the RPCs below; the tables have RLS on and no
--   client policies.
begin;

insert into private.settings(key, value, note) values
  ('post_photo_max_bytes',      3145728,   'Max size of one photo post (bytes). The app sends ~1280 px JPEG (< 1 MB).'),
  ('post_video_max_bytes',      20971520,  'Max size of one video post (bytes). Supabase Free allows 50 MB per file.'),
  ('post_video_max_seconds',    30,        'Max video length (seconds), checked by the app from the MP4 header.'),
  ('post_thumb_max_bytes',      524288,    'Max size of a video cover image (bytes).'),
  ('max_posts_per_day',         20,        'Posts per account per 24 h.'),
  ('max_video_posts_per_day',   5,         'Video posts per account per 24 h.'),
  ('max_post_storage_mb_user',  150,       'Total media per account (MB) for posts.'),
  ('max_post_storage_mb_total', 700,       'Total media of all posts (MB). Free plan = 1 GB for everything; raise after upgrading to Pro.'),
  ('max_comments_per_hour',     60,        'Post comments per account per hour.'),
  ('max_likes_per_hour',        300,       'Likes/unlikes per account per hour.'),
  ('post_hide_report_count',    3,         'Different reporters before a post is hidden pending review.'),
  ('post_hide_report_count_public', 2,     'Same, for public posts (seen by strangers).'),
  ('max_explore_per_hour',      240,       'Jelajah (public posts) page loads per account per hour.')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.pet_posts(
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  pet_id uuid not null references public.pets(id) on delete cascade,
  kind text not null check (kind in ('photo', 'video')),
  media_path text not null unique,
  thumb_path text unique,
  size_bytes bigint not null default 0 check (size_bytes >= 0),
  duration_s numeric check (duration_s is null or duration_s >= 0),
  visibility text not null default 'friends' check (visibility in ('friends', 'public')),
  caption text check (caption is null or (char_length(caption) <= 500 and caption !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]')),
  hidden_at timestamptz,
  hidden_reason text,
  created_at timestamptz not null default now(),
  check (media_path like owner_id::text || '/p/%'),
  check (thumb_path is null or thumb_path like owner_id::text || '/t/%'),
  check (kind = 'video' or thumb_path is null)
);
create index if not exists pet_posts_owner on public.pet_posts(owner_id, created_at desc);
create index if not exists pet_posts_pet on public.pet_posts(pet_id, created_at desc);
create index if not exists pet_posts_public on public.pet_posts(created_at desc)
  where visibility = 'public' and hidden_at is null;

create table if not exists public.pet_post_likes(
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);
create index if not exists pet_post_likes_user on public.pet_post_likes(user_id);

create table if not exists public.pet_post_comments(
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 300 and body !~ '[\x00-\x08\x0B\x0C\x0E-\x1F]'),
  created_at timestamptz not null default now()
);
create index if not exists pet_post_comments_post on public.pet_post_comments(post_id, created_at);

create table if not exists public.pet_post_reports(
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  reporter uuid not null references public.profiles(id) on delete cascade,
  category text not null check (category in ('not_pet', 'animal_cruelty', 'nudity', 'violence', 'spam', 'other')),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  primary key (post_id, reporter)
);

alter table public.pet_posts enable row level security;
alter table public.pet_post_likes enable row level security;
alter table public.pet_post_comments enable row level security;
alter table public.pet_post_reports enable row level security;
revoke all on public.pet_posts, public.pet_post_likes, public.pet_post_comments, public.pet_post_reports
  from anon, authenticated;

------------------------------------------------------------------------------
-- 2. Helpers
------------------------------------------------------------------------------
-- May viewer see a post row p? Owner always (even hidden); others: not
-- hidden, not blocked, and public or allowed by the profile rule.
create or replace function private.post_visible(viewer uuid, owner uuid, vis text, hidden timestamptz)
returns boolean
language sql stable security definer set search_path = '' as $$
  select viewer is not null and (
    viewer = owner
    or (hidden is null
        and ((vis = 'public' and not private.are_blocked(viewer, owner))
             or private.can_view(viewer, owner))))
$$;

create or replace function private.can_see_post(viewer uuid, post uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.pet_posts p
     where p.id = post
       and private.post_visible(viewer, p.owner_id, p.visibility, p.hidden_at))
$$;

-- Storage objects of the bucket, with size and type from upload metadata.
create or replace function private.post_object(p_name text)
returns table(size_bytes bigint, mime text)
language sql stable security definer set search_path = '' as $$
  select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
         lower(coalesce(o.metadata ->> 'mimetype', ''))
    from storage.objects o
   where o.bucket_id = 'pet-posts' and o.name = p_name
$$;

------------------------------------------------------------------------------
-- 3. Bucket and storage policies
------------------------------------------------------------------------------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('pet-posts', 'pet-posts', false, 20971520,
        array['image/jpeg', 'video/mp4', 'video/quicktime'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Read: own files, or files that belong to a post the reader may see.
create or replace function public.can_read_post_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and auth.uid() is not null
     and ((storage.foldername(p_name))[1] = auth.uid()::text
          or exists (select 1 from public.pet_posts p
                      where (p.media_path = p_name or p.thumb_path = p_name)
                        and private.post_visible(auth.uid(), p.owner_id, p.visibility, p.hidden_at)))
$$;

drop policy if exists pet_posts_read on storage.objects;
drop policy if exists pet_posts_insert on storage.objects;
drop policy if exists pet_posts_delete on storage.objects;
create policy pet_posts_read on storage.objects for select to authenticated
  using (bucket_id = 'pet-posts' and public.can_read_post_media(name));
create policy pet_posts_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-posts' and (storage.foldername(name))[1] = auth.uid()::text
              and (storage.foldername(name))[2] in ('p', 't')
              and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));
create policy pet_posts_delete on storage.objects for delete to authenticated
  using (bucket_id = 'pet-posts' and (storage.foldername(name))[1] = auth.uid()::text);

------------------------------------------------------------------------------
-- 4. Create and delete posts
------------------------------------------------------------------------------
drop function if exists public.create_pet_post(uuid, text, text, text, text, numeric);
create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  used bigint; total bigint; new_id uuid; cap text := nullif(btrim(caption), '');
begin
  if kind not in ('photo', 'video') then raise exception 'Invalid post type / Jenis unggahan tidak valid'; end if;
  if coalesce(visibility, 'friends') not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  if not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
    raise exception 'Choose one of your pets / Pilih salah satu hewan peliharaan Anda';
  end if;
  if media_path is null or media_path not like u::text || '/p/%' then
    raise exception 'Invalid file / Berkas tidak valid';
  end if;
  if exists (select 1 from public.pet_posts p where p.media_path = create_pet_post.media_path) then
    raise exception 'File already posted / Berkas sudah diunggah';
  end if;
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;

  select o.size_bytes, o.mime into m_size, m_mime from private.post_object(media_path) o;
  if m_size is null then raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi'; end if;
  if kind = 'photo' then
    if m_mime <> 'image/jpeg' then raise exception 'Photo must be JPEG / Foto harus JPEG'; end if;
    if m_size > private.setting('post_photo_max_bytes') then raise exception 'Photo too large / Foto terlalu besar'; end if;
    if thumb_path is not null then raise exception 'Invalid file / Berkas tidak valid'; end if;
  else
    if m_mime not in ('video/mp4', 'video/quicktime') then
      raise exception 'Video must be MP4/MOV / Video harus MP4/MOV';
    end if;
    if m_size > private.setting('post_video_max_bytes') then
      raise exception 'Video too large (max 20 MB) / Video terlalu besar (maks. 20 MB)';
    end if;
    if duration_s is not null and duration_s > private.setting('post_video_max_seconds') + 1 then
      raise exception 'Video too long (max 30 seconds) / Video terlalu panjang (maks. 30 detik)';
    end if;
    if thumb_path is not null then
      if thumb_path not like u::text || '/t/%' then raise exception 'Invalid file / Berkas tidak valid'; end if;
      select o.size_bytes, o.mime into t_size, t_mime from private.post_object(thumb_path) o;
      if t_size is null or t_mime <> 'image/jpeg' or t_size > private.setting('post_thumb_max_bytes') then
        raise exception 'Invalid video cover / Sampul video tidak valid';
      end if;
    end if;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('pet_posts_budget', 0));
  select coalesce(sum(p.size_bytes), 0) into used from public.pet_posts p where p.owner_id = u;
  if used + m_size + coalesce(t_size, 0) > private.setting('max_post_storage_mb_user') * 1048576 then
    raise exception 'Your storage for posts is full; delete old posts first / Ruang unggahan Anda penuh; hapus unggahan lama dulu';
  end if;
  select coalesce(sum(p.size_bytes), 0) into total from public.pet_posts p;
  if total + m_size + coalesce(t_size, 0) > private.setting('max_post_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;

  perform private.consume('pet_post', private.setting('max_posts_per_day'), interval '1 day');
  if kind = 'video' then
    perform private.consume('pet_post_video', private.setting('max_video_posts_per_day'), interval '1 day');
  end if;

  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'))
  returning id into new_id;
  return new_id;
end $$;

-- Owner edits the caption and/or visibility (null visibility = unchanged).
drop function if exists public.update_pet_post(uuid, text);
create or replace function public.update_pet_post(post uuid, caption text, visibility text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); cap text := nullif(btrim(caption), '');
begin
  if cap is not null and char_length(cap) > 500 then
    raise exception 'Caption max 500 characters / Keterangan maksimal 500 karakter';
  end if;
  if visibility is not null and visibility not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  update public.pet_posts p set caption = cap, visibility = coalesce(update_pet_post.visibility, p.visibility)
   where p.id = post and p.owner_id = u;
  if not found then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
end $$;

-- Owner deletes a post; returns the file paths the app then removes from
-- storage (leftovers are cleaned by my_orphan_post_media).
create or replace function public.delete_pet_post(post uuid) returns setof text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); m text; t text;
begin
  delete from public.pet_posts p where p.id = post and p.owner_id = u
  returning p.media_path, p.thumb_path into m, t;
  if m is null then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  return next m;
  if t is not null then return next t; end if;
end $$;

-- Own files in pet-posts that belong to no post (upload cancelled, failed
-- delete). Older than 1 hour so an upload in progress is not touched.
create or replace function public.my_orphan_post_media() returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and (storage.foldername(o.name))[1] = auth.uid()::text
     and o.created_at < now() - interval '1 hour'
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name)
   order by o.created_at
   limit 50
$$;

-- For the administrator (users who never come back).
create or replace view private.pet_posts_orphans as
  select o.name, o.created_at
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and o.created_at < now() - interval '1 day'
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name);

------------------------------------------------------------------------------
-- 5. Reading
------------------------------------------------------------------------------
drop function if exists public.profile_posts(uuid, timestamptz, int);
drop function if exists public.pet_feed(timestamptz, int);
drop function if exists public.explore_posts(timestamptz, int);

-- Rows of the given posts as the viewer sees them (shared by all lists).
create or replace function private.post_rows(viewer uuid, ids uuid[])
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.owner_id, o.display_name, o.avatar_path, p.pet_id, x.name, x.species, p.kind,
         p.media_path, p.thumb_path, p.duration_s, p.caption, p.visibility, p.created_at,
         (select count(*) from public.pet_post_likes l where l.post_id = p.id),
         (select count(*) from public.pet_post_comments c where c.post_id = p.id
             and not private.are_blocked(viewer, c.author_id)),
         exists (select 1 from public.pet_post_likes l where l.post_id = p.id and l.user_id = viewer),
         p.hidden_at is not null
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    join public.pets x on x.id = p.pet_id
   where p.id = any(ids)
   order by p.created_at desc, p.id
$$;

-- A profile's grid, newest first, paged with "before". Viewers who may not
-- see the profile (strangers) still get the owner's public posts.
create or replace function public.profile_posts(target uuid, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where p.owner_id = target
       and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 60)));
end $$;

-- Numbers for the profile header (only what the viewer may see).
create or replace function public.profile_post_stats(target uuid)
returns table(posts bigint, likes bigint, friends bigint)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if private.are_blocked(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query select
    (select count(*) from public.pet_posts p
      where p.owner_id = target and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)),
    (select count(*) from public.pet_post_likes l join public.pet_posts p on p.id = l.post_id
      where p.owner_id = target and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)),
    (select count(*) from public.connections c
      where c.status = 'accepted' and (c.sender = target or c.receiver = target));
end $$;

-- Friends' posts (public or friends-only) and my own, newest first.
create or replace function public.pet_feed(before timestamptz default null, lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where (p.owner_id = u
            or (p.hidden_at is null
                and exists (select 1 from public.connections c
                             where c.status = 'accepted'
                               and ((c.sender = u and c.receiver = p.owner_id)
                                 or (c.receiver = u and c.sender = p.owner_id)))
                and not private.are_blocked(u, p.owner_id)))
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 20), 1), 50)));
end $$;

-- "Jelajah": public posts of all users, newest first.
create or replace function public.explore_posts(before timestamptz default null, lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_posts p
     where p.visibility = 'public' and p.hidden_at is null
       and not private.are_blocked(u, p.owner_id)
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 20), 1), 50)));
end $$;

------------------------------------------------------------------------------
-- 6. Likes, comments, reports
------------------------------------------------------------------------------
create or replace function public.toggle_post_like(post uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  perform private.consume('post_like', private.setting('max_likes_per_hour'), interval '1 hour');
  delete from public.pet_post_likes l where l.post_id = post and l.user_id = u;
  if found then return false; end if;
  insert into public.pet_post_likes(post_id, user_id) values (post, u);
  return true;
end $$;

create or replace function public.post_comments(post uuid)
returns table(id uuid, author_id uuid, author_name text, author_avatar text, body text,
              created_at timestamptz, can_delete boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  return query
  select c.id, c.author_id, o.display_name, o.avatar_path, c.body, c.created_at,
         (c.author_id = u or owner = u)
    from public.pet_post_comments c
    join public.profiles o on o.id = c.author_id
   where c.post_id = post and not private.are_blocked(u, c.author_id)
   order by c.created_at, c.id
   limit 200;
end $$;

create or replace function public.add_post_comment(post uuid, body text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; new_id uuid; b text := btrim(body);
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if private.are_blocked(u, owner) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  if b is null or char_length(b) not between 1 and 300 then
    raise exception 'Comment 1-300 characters / Komentar 1-300 karakter';
  end if;
  perform private.consume('post_comment', private.setting('max_comments_per_hour'), interval '1 hour');
  insert into public.pet_post_comments(post_id, author_id, body) values (post, u, b) returning id into new_id;
  return new_id;
end $$;

-- The author or the post owner may delete a comment.
create or replace function public.delete_post_comment(comment uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  delete from public.pet_post_comments c
   using public.pet_posts p
   where c.id = comment and p.id = c.post_id and (c.author_id = u or p.owner_id = u);
  if not found then raise exception 'Comment not found / Komentar tidak ditemukan'; end if;
end $$;

-- Report with a category. "not_pet" enforces the pets-only rule. After
-- post_hide_report_count different reporters (2 for public posts) the post is hidden until an
-- administrator reviews it (see docs/ADMIN_PET_POSTS.md).
create or replace function public.report_pet_post(post uuid, category text, note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; n int;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if owner = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if category not in ('not_pet', 'animal_cruelty', 'nudity', 'violence', 'spam', 'other') then
    raise exception 'Choose a reason / Pilih alasan';
  end if;
  if note is not null and char_length(note) > 500 then raise exception 'Note max 500 characters / Catatan maks. 500 karakter'; end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  insert into public.pet_post_reports(post_id, reporter, category, note)
  values (post, u, category, nullif(btrim(note), ''))
  on conflict (post_id, reporter) do update set category = excluded.category, note = excluded.note, created_at = now();
  insert into public.reports(reporter, target, reason)
  values (u, owner, '[pet post ' || post::text || '] ' || category || coalesce(': ' || nullif(btrim(note), ''), ''));
  select count(*) into n from public.pet_post_reports r where r.post_id = post;
  if n >= private.setting(case when (select p.visibility from public.pet_posts p where p.id = post) = 'public'
                               then 'post_hide_report_count_public' else 'post_hide_report_count' end)
     or category in ('nudity', 'animal_cruelty') and n >= 2 then
    update public.pet_posts p set hidden_at = coalesce(p.hidden_at, now()), hidden_reason = 'reports'
     where p.id = post;
  end if;
end $$;

-- Admin review queue (Dashboard > SQL Editor):
--   select * from private.pet_posts_review;
--   restore: update public.pet_posts set hidden_at = null, hidden_reason = null where id = '...';
--   remove:  delete from public.pet_posts where id = '...';  (file is cleaned later as orphan)
create or replace view private.pet_posts_review as
  select p.id, p.owner_id, o.display_name, p.kind, p.visibility, p.media_path, p.caption, p.hidden_at, p.hidden_reason,
         count(r.*) as reports, string_agg(distinct r.category, ', ') as categories, max(r.created_at) as last_report
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    left join public.pet_post_reports r on r.post_id = p.id
   group by p.id, o.display_name
  having count(r.*) > 0 or p.hidden_at is not null
   order by max(r.created_at) desc nulls last;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_post_media(text),
  public.create_pet_post(uuid, text, text, text, text, numeric, text),
  public.update_pet_post(uuid, text, text),
  public.delete_pet_post(uuid),
  public.my_orphan_post_media(),
  public.profile_posts(uuid, timestamptz, int),
  public.profile_post_stats(uuid),
  public.pet_feed(timestamptz, int),
  public.explore_posts(timestamptz, int),
  public.toggle_post_like(uuid),
  public.post_comments(uuid),
  public.add_post_comment(uuid, text),
  public.delete_post_comment(uuid),
  public.report_pet_post(uuid, text, text)
from public, anon;
grant execute on function
  public.can_read_post_media(text),
  public.create_pet_post(uuid, text, text, text, text, numeric, text),
  public.update_pet_post(uuid, text, text),
  public.delete_pet_post(uuid),
  public.my_orphan_post_media(),
  public.profile_posts(uuid, timestamptz, int),
  public.profile_post_stats(uuid),
  public.pet_feed(timestamptz, int),
  public.explore_posts(timestamptz, int),
  public.toggle_post_like(uuid),
  public.post_comments(uuid),
  public.add_post_comment(uuid, text),
  public.delete_post_comment(uuid),
  public.report_pet_post(uuid, text, text)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;
