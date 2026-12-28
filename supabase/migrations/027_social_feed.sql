-- 027_social_feed.sql — social features for pet posts (Pak D, 2026-12-24):
-- save posts, reply to and like comments, hashtags, Activity list.
-- Run once AFTER 001-024 (023, 025 and 026 are separate and not needed).
-- Written to be safely re-runnable. Older app versions keep working.
--
-- * Saved posts are private: only the person who saved can list them, and
--   nobody (also not the post owner) can see who saved a post.
-- * Hashtags come from the caption (trigger). posts_by_tag never returns a
--   friends-only post of somebody who is not an accepted friend, so a tag
--   cannot reveal who is within the 100 m map rule.
-- * The Activity list is computed from existing rows (reactions, comments,
--   replies, comment likes); only "last opened" is stored per user.
begin;

insert into private.settings(key, value, note) values
  ('max_post_saves_per_hour',    300, 'Save/unsave actions per account per hour.'),
  ('max_comment_likes_per_hour', 300, 'Comment likes/unlikes per account per hour.'),
  ('max_post_tags',              10,  'Hashtags indexed per post (the rest stays plain text).')
on conflict (key) do nothing;

------------------------------------------------------------------------------
-- 1. Tables
------------------------------------------------------------------------------
create table if not exists public.pet_post_saves(
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);
create index if not exists pet_post_saves_post on public.pet_post_saves(post_id);

-- One level of replies: parent_id is always a top-level comment.
alter table public.pet_post_comments
  add column if not exists parent_id uuid references public.pet_post_comments(id) on delete cascade;
create index if not exists pet_post_comments_parent on public.pet_post_comments(parent_id) where parent_id is not null;
create index if not exists pet_post_comments_author on public.pet_post_comments(author_id);

create table if not exists public.pet_post_comment_likes(
  comment_id uuid not null references public.pet_post_comments(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id)
);
create index if not exists pet_post_comment_likes_user on public.pet_post_comment_likes(user_id);

create table if not exists public.pet_post_tags(
  post_id uuid not null references public.pet_posts(id) on delete cascade,
  tag text not null check (char_length(tag) between 2 and 30),
  primary key (post_id, tag)
);
create index if not exists pet_post_tags_tag on public.pet_post_tags(tag text_pattern_ops);

create table if not exists public.activity_seen(
  user_id uuid primary key references public.profiles(id) on delete cascade,
  seen_at timestamptz not null default now()
);

alter table public.pet_post_saves enable row level security;
alter table public.pet_post_comment_likes enable row level security;
alter table public.pet_post_tags enable row level security;
alter table public.activity_seen enable row level security;
revoke all on public.pet_post_saves, public.pet_post_comment_likes, public.pet_post_tags, public.activity_seen
  from anon, authenticated;

------------------------------------------------------------------------------
-- 2. Hashtags
------------------------------------------------------------------------------
-- "#KucingLucu" -> kucinglucu. Same rule as hashtagPattern in the app.
create or replace function private.caption_tags(caption text) returns setof text
language sql stable set search_path = '' as $$
  select t.tag from (
    select lower(m[1]) as tag, min(n) as first
      from regexp_matches(coalesce(caption, ''), '#([[:alnum:]_]{2,30})', 'g') with ordinality as r(m, n)
     group by lower(m[1])) t
   where char_length(t.tag) between 2 and 30
   order by t.first
   limit (select value::int from private.settings where key = 'max_post_tags')
$$;

create or replace function private.sync_post_tags() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    delete from public.pet_post_tags t where t.post_id = new.id;
  end if;
  insert into public.pet_post_tags(post_id, tag)
  select new.id, t from private.caption_tags(new.caption) t
  on conflict do nothing;
  return null;
end $$;

drop trigger if exists pet_posts_tags on public.pet_posts;
create trigger pet_posts_tags after insert or update of caption on public.pet_posts
  for each row execute function private.sync_post_tags();

-- Posts that already exist.
insert into public.pet_post_tags(post_id, tag)
select p.id, t from public.pet_posts p cross join lateral private.caption_tags(p.caption) t
 where p.caption like '%#%'
on conflict do nothing;

-- Accepted friends only (not the 100 m map rule of can_view).
create or replace function private.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.connections c
                  where c.status = 'accepted'
                    and ((c.sender = a and c.receiver = b) or (c.sender = b and c.receiver = a)))
$$;

-- Public posts of everyone, plus my own and my friends' posts, with a tag.
create or replace function public.posts_by_tag(tag text, before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); t text := lower(ltrim(btrim(coalesce(tag, '')), '#'));
begin
  perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_post_tags x join public.pet_posts p on p.id = x.post_id
     where x.tag = t
       and (p.owner_id = u
            or (p.hidden_at is null and not private.are_blocked(u, p.owner_id)
                and (p.visibility = 'public' or private.are_friends(u, p.owner_id))))
       and (before is null or p.created_at < before)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

-- Popular tags of public posts (last 60 days), or tags starting with a prefix.
create or replace function public.search_post_tags(prefix text default null, lim int default 12)
returns table(tag text, posts bigint)
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); q text := lower(ltrim(btrim(coalesce(prefix, '')), '#'));
begin
  perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  return query
  select x.tag, count(*)
    from public.pet_post_tags x join public.pet_posts p on p.id = x.post_id
   where p.visibility = 'public' and p.hidden_at is null
     and not private.are_blocked(u, p.owner_id)
     and (case when q = '' then p.created_at > now() - interval '60 days' else starts_with(x.tag, q) end)
   group by x.tag
   order by count(*) desc, x.tag
   limit least(greatest(coalesce(lim, 12), 1), 30);
end $$;

------------------------------------------------------------------------------
-- 3. Saved posts
------------------------------------------------------------------------------
create or replace function public.toggle_post_save(post uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  perform private.consume('post_save', private.setting('max_post_saves_per_hour'), interval '1 hour');
  delete from public.pet_post_saves s where s.post_id = post and s.user_id = u;
  if found then return false; end if;
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  insert into public.pet_post_saves(post_id, user_id) values (post, u);
  return true;
end $$;

-- My saved posts that I may still see, newest post first.
create or replace function public.saved_posts(before timestamptz default null, lim int default 30)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
  select * from private.post_rows(u, array(
    select p.id from public.pet_post_saves s join public.pet_posts p on p.id = s.post_id
     where s.user_id = u
       and (before is null or p.created_at < before)
       and private.post_visible(u, p.owner_id, p.visibility, p.hidden_at)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

------------------------------------------------------------------------------
-- 4. Comments: replies and likes
------------------------------------------------------------------------------
-- A comment the viewer may see: post visible, author (and the author of the
-- comment it replies to) not blocked.
create or replace function private.can_see_comment(viewer uuid, comment uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.pet_post_comments c
      left join public.pet_post_comments r on r.id = c.parent_id
     where c.id = comment
       and private.can_see_post(viewer, c.post_id)
       and not private.are_blocked(viewer, c.author_id)
       and (r.id is null or not private.are_blocked(viewer, r.author_id)))
$$;

drop function if exists public.post_comments(uuid);
create function public.post_comments(post uuid)
returns table(id uuid, author_id uuid, author_name text, author_avatar text, body text,
              created_at timestamptz, can_delete boolean, parent_id uuid, like_count bigint, liked_by_me boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  return query
  select c.id, c.author_id, o.display_name, o.avatar_path, c.body, c.created_at,
         (c.author_id = u or owner = u), c.parent_id,
         (select count(*) from public.pet_post_comment_likes l where l.comment_id = c.id),
         exists (select 1 from public.pet_post_comment_likes l where l.comment_id = c.id and l.user_id = u)
    from public.pet_post_comments c
    join public.profiles o on o.id = c.author_id
    left join public.pet_post_comments r on r.id = c.parent_id
   where c.post_id = post and not private.are_blocked(u, c.author_id)
     and (r.id is null or not private.are_blocked(u, r.author_id))
   order by c.created_at, c.id
   limit 200;
end $$;

drop function if exists public.add_post_comment(uuid, text);
create or replace function public.add_post_comment(post uuid, body text, parent uuid default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; new_id uuid; b text := btrim(body); root uuid;
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  select p.owner_id into owner from public.pet_posts p where p.id = post;
  if private.are_blocked(u, owner) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  if b is null or char_length(b) not between 1 and 300 then
    raise exception 'Comment 1-300 characters / Komentar 1-300 karakter';
  end if;
  if parent is not null then
    -- A reply to a reply joins the same conversation.
    select coalesce(c.parent_id, c.id) into root from public.pet_post_comments c
     where c.id = parent and c.post_id = post and private.can_see_comment(u, c.id);
    if root is null then raise exception 'Comment not found / Komentar tidak ditemukan'; end if;
  end if;
  perform private.consume('post_comment', private.setting('max_comments_per_hour'), interval '1 hour');
  insert into public.pet_post_comments(post_id, author_id, body, parent_id) values (post, u, b, root) returning id into new_id;
  return new_id;
end $$;

create or replace function public.toggle_comment_like(comment uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_comment(u, comment) then
    raise exception 'Comment not found / Komentar tidak ditemukan';
  end if;
  perform private.consume('comment_like', private.setting('max_comment_likes_per_hour'), interval '1 hour');
  delete from public.pet_post_comment_likes l where l.comment_id = comment and l.user_id = u;
  if found then return false; end if;
  insert into public.pet_post_comment_likes(comment_id, user_id) values (comment, u);
  return true;
end $$;

------------------------------------------------------------------------------
-- 5. Extras for a page of posts, and one post by id
------------------------------------------------------------------------------
-- Saved by me + the newest comment (shown under the caption in the feed).
create or replace function public.post_extras(ids uuid[])
returns table(post_id uuid, saved boolean, comment_author text, comment_body text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(array_length(ids, 1), 0) > 60 then
    raise exception 'Too many posts / Terlalu banyak unggahan';
  end if;
  return query
  select p.id,
         exists (select 1 from public.pet_post_saves s where s.post_id = p.id and s.user_id = u),
         k.display_name, k.body
    from public.pet_posts p
    left join lateral (
      select o.display_name, c.body from public.pet_post_comments c
        join public.profiles o on o.id = c.author_id
       where c.post_id = p.id and c.parent_id is null and not private.are_blocked(u, c.author_id)
       order by c.created_at desc, c.id limit 1) k on true
   where p.id = any(ids) and private.can_see_post(u, p.id);
end $$;

create or replace function public.pet_post(post uuid)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  return query select * from private.post_rows(u, array[post]);
end $$;

------------------------------------------------------------------------------
-- 6. Activity
------------------------------------------------------------------------------
-- kind: reaction (on my post), comment (on my post), reply (to my comment),
-- comment_like (my comment). Only posts I may still see; blocked users hidden.
create or replace function private.activity_rows(u uuid)
returns table(kind text, actor uuid, post_id uuid, reaction text, body text, at timestamptz)
language sql stable security definer set search_path = '' as $$
  select 'reaction', l.user_id, l.post_id, l.reaction, null::text, l.created_at
    from public.pet_posts p join public.pet_post_likes l on l.post_id = p.id
   where p.owner_id = u and l.user_id <> u and not private.are_blocked(u, l.user_id)
  union all
  select 'comment', c.author_id, c.post_id, null, c.body, c.created_at
    from public.pet_posts p join public.pet_post_comments c on c.post_id = p.id
    left join public.pet_post_comments r on r.id = c.parent_id
   where p.owner_id = u and c.author_id <> u and not private.are_blocked(u, c.author_id)
     and (r.id is null or (r.author_id <> u and not private.are_blocked(u, r.author_id)))
  union all
  select 'reply', c.author_id, c.post_id, null, c.body, c.created_at
    from public.pet_post_comments r join public.pet_post_comments c on c.parent_id = r.id
   where r.author_id = u and c.author_id <> u and not private.are_blocked(u, c.author_id)
     and private.can_see_post(u, c.post_id)
  union all
  select 'comment_like', l.user_id, c.post_id, null, c.body, l.created_at
    from public.pet_post_comments c join public.pet_post_comment_likes l on l.comment_id = c.id
   where c.author_id = u and l.user_id <> u and not private.are_blocked(u, l.user_id)
     and private.can_see_post(u, c.post_id)
$$;

-- Never opened yet: only the last 7 days count as new.
create or replace function private.activity_seen_at(u uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select coalesce((select s.seen_at from public.activity_seen s where s.user_id = u), now() - interval '7 days')
$$;

create or replace function public.my_activity(before timestamptz default null, lim int default 40)
returns table(kind text, actor_id uuid, actor_name text, actor_avatar text, post_id uuid, post_kind text,
              media_path text, thumb_path text, reaction text, body text, created_at timestamptz, is_new boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); seen timestamptz := private.activity_seen_at(u);
begin
  return query
  select a.kind, a.actor, o.display_name, o.avatar_path, p.id, p.kind, p.media_path, p.thumb_path,
         a.reaction, a.body, a.at, a.at > seen
    from private.activity_rows(u) a
    join public.profiles o on o.id = a.actor
    join public.pet_posts p on p.id = a.post_id
   where before is null or a.at < before
   order by a.at desc, a.actor, a.kind
   limit least(greatest(coalesce(lim, 40), 1), 100);
end $$;

create or replace function public.activity_unseen() returns int
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); seen timestamptz := private.activity_seen_at(u);
begin
  return (select count(*)::int from (select 1 from private.activity_rows(u) a where a.at > seen limit 100) x);
end $$;

create or replace function public.mark_activity_seen() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  insert into public.activity_seen(user_id, seen_at) values (u, now())
  on conflict (user_id) do update set seen_at = excluded.seen_at;
end $$;

------------------------------------------------------------------------------
-- 7. Privileges
------------------------------------------------------------------------------
revoke all on function
  private.caption_tags(text), private.sync_post_tags(), private.are_friends(uuid, uuid),
  private.can_see_comment(uuid, uuid), private.activity_rows(uuid), private.activity_seen_at(uuid)
from public, anon, authenticated;
revoke all on function
  public.posts_by_tag(text, timestamptz, int), public.search_post_tags(text, int),
  public.toggle_post_save(uuid), public.saved_posts(timestamptz, int),
  public.post_comments(uuid), public.add_post_comment(uuid, text, uuid), public.toggle_comment_like(uuid),
  public.post_extras(uuid[]), public.pet_post(uuid),
  public.my_activity(timestamptz, int), public.activity_unseen(), public.mark_activity_seen()
from public, anon;
grant execute on function
  public.posts_by_tag(text, timestamptz, int), public.search_post_tags(text, int),
  public.toggle_post_save(uuid), public.saved_posts(timestamptz, int),
  public.post_comments(uuid), public.add_post_comment(uuid, text, uuid), public.toggle_comment_like(uuid),
  public.post_extras(uuid[]), public.pet_post(uuid),
  public.my_activity(timestamptz, int), public.activity_unseen(), public.mark_activity_seen()
to authenticated;

commit;
