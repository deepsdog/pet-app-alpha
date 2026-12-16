-- 019_post_reactions.sql — Version 0.7.0-dev: reactions on pet posts beyond
-- "suka" (Pak D, 2026-12-14): Suka, Gemas, Lucu, Kagum, Sedih, Tos kaki.
-- Run once AFTER 001-018. Written to be safely re-runnable.
--
-- * One reaction per user per post, stored in the existing pet_post_likes
--   row (column "reaction", default 'love'). like_count in all lists keeps
--   counting every reaction, so older app versions keep working, and
--   toggle_post_like still adds a 'love' or removes any reaction.
-- * react_post(post, reaction) sets, changes or (null) removes my reaction.
-- * post_reaction_summary(ids) returns counts per reaction and my own
--   reaction for a page of posts the caller may see.
-- * post_reactors(post): who reacted with what, for the post OWNER only.
begin;

alter table public.pet_post_likes add column if not exists reaction text not null default 'love';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'pet_post_likes_reaction_known') then
    alter table public.pet_post_likes add constraint pet_post_likes_reaction_known
      check (reaction in ('love', 'cute', 'haha', 'wow', 'sad', 'paw'));
  end if;
end $$;

create or replace function public.react_post(post uuid, reaction text) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not private.can_see_post(u, post) then raise exception 'Post not found / Unggahan tidak ditemukan'; end if;
  if reaction is not null and reaction not in ('love', 'cute', 'haha', 'wow', 'sad', 'paw') then
    raise exception 'Invalid reaction / Reaksi tidak valid';
  end if;
  perform private.consume('post_like', private.setting('max_likes_per_hour'), interval '1 hour');
  if reaction is null then
    delete from public.pet_post_likes l where l.post_id = post and l.user_id = u;
    return null;
  end if;
  insert into public.pet_post_likes(post_id, user_id, reaction) values (post, u, reaction)
  on conflict (post_id, user_id) do update set reaction = excluded.reaction, created_at = now();
  return reaction;
end $$;

-- Counts per reaction for posts the caller may see (others are skipped).
create or replace function public.post_reaction_summary(ids uuid[])
returns table(post_id uuid, reaction text, n bigint, mine boolean)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if coalesce(array_length(ids, 1), 0) > 60 then
    raise exception 'Too many posts / Terlalu banyak unggahan';
  end if;
  return query
  select l.post_id, l.reaction, count(*), bool_or(l.user_id = u)
    from public.pet_post_likes l
   where l.post_id = any(ids)
     and private.can_see_post(u, l.post_id)
   group by l.post_id, l.reaction
   order by l.post_id, count(*) desc, l.reaction;
end $$;

-- Who reacted (owner of the post only), newest first; blocked users hidden.
create or replace function public.post_reactors(post uuid)
returns table(user_id uuid, display_name text, avatar_path text, reaction text, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  if not exists (select 1 from public.pet_posts p where p.id = post and p.owner_id = u) then
    raise exception 'Post not found / Unggahan tidak ditemukan';
  end if;
  return query
  select l.user_id, o.display_name, o.avatar_path, l.reaction, l.created_at
    from public.pet_post_likes l
    join public.profiles o on o.id = l.user_id
   where l.post_id = post and not private.are_blocked(u, l.user_id)
   order by l.created_at desc
   limit 500;
end $$;

revoke all on function
  public.react_post(uuid, text), public.post_reaction_summary(uuid[]), public.post_reactors(uuid)
from public, anon;
grant execute on function
  public.react_post(uuid, text), public.post_reaction_summary(uuid[]), public.post_reactors(uuid)
to authenticated;

commit;
