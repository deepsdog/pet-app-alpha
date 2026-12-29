-- 045_posts_without_pet.sql — everybody can post, also without a pet profile
-- (Pak D 2026-12-29: "hilangkan saja dulu restriction, semua user bisa upload
-- foto apa saja"). Run once AFTER 044. Re-runnable.
--
-- * The Publish button stayed grey for users who had not added a pet, because
--   every post had to be tagged with one. The tag is now optional.
-- * A post without a pet shows the owner's name where the pet's name was, so
--   older app versions keep working. It is never hidden by "Hewan kesukaan".
-- * Turns the animal check (028) off, as it already is in production.
begin;

update private.settings set value = 0 where key = 'post_photo_check';

alter table public.pet_posts alter column pet_id drop not null;

create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  new_id uuid; cap text := nullif(btrim(caption), '');
  verdict boolean; wait_check boolean := false;
begin
  if kind not in ('photo', 'video') then raise exception 'Invalid post type / Jenis unggahan tidak valid'; end if;
  if coalesce(visibility, 'friends') not in ('friends', 'public') then
    raise exception 'Invalid visibility / Pilihan tampilan tidak valid';
  end if;
  if pet is not null and not exists (select 1 from public.pets x where x.id = pet and x.owner_id = u) then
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
    if private.setting('post_photo_check') = 1 then
      verdict := private.post_photo_verdict(media_path);
      if verdict is false then
        raise exception 'No animal found in this photo. Choose a photo that clearly shows your pet / Tidak ada hewan yang terlihat di foto ini. Pilih foto yang memperlihatkan hewan Anda dengan jelas';
      end if;
      wait_check := verdict is null;
    end if;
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
  if private.post_bucket_bytes(u) > private.setting('max_post_storage_mb_user') * 1048576 then
    raise exception 'Your storage for posts is full; delete old posts first / Ruang unggahan Anda penuh; hapus unggahan lama dulu';
  end if;
  if private.post_bucket_bytes(null) > private.setting('max_post_storage_mb_total') * 1048576 then
    raise exception 'Kumpaw storage is temporarily full, please try later / Penyimpanan Kumpaw sedang penuh, coba lagi nanti';
  end if;
  perform private.consume('pet_post', private.setting('max_posts_per_day'), interval '1 day');
  if kind = 'video' then
    perform private.consume('pet_post_video', private.setting('max_video_posts_per_day'), interval '1 day');
  end if;
  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility,
                               hidden_at, hidden_reason)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'),
          case when wait_check then now() end, case when wait_check then 'photo_check' end)
  returning id into new_id;
  return new_id;
end $$;

create or replace function private.post_rows(viewer uuid, ids uuid[])
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.owner_id, o.display_name, o.avatar_path, p.pet_id, coalesce(x.name, o.display_name),
         coalesce(x.species, 'Other'), p.kind,
         p.media_path, p.thumb_path, p.duration_s, p.caption, p.visibility, p.created_at,
         (select count(*) from public.pet_post_likes l where l.post_id = p.id),
         (select count(*) from public.pet_post_comments c where c.post_id = p.id
             and not private.are_blocked(viewer, c.author_id)),
         exists (select 1 from public.pet_post_likes l where l.post_id = p.id and l.user_id = viewer),
         p.hidden_at is not null
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    left join public.pets x on x.id = p.pet_id
   where p.id = any(ids)
   order by p.created_at desc, p.id
$$;

create or replace function public.ranked_feed(scope text, seen uuid[] default '{}', lim int default 20)
returns table(id uuid, owner_id uuid, owner_name text, owner_avatar text, pet_id uuid, pet_name text,
              pet_species text, kind text, media_path text, thumb_path text, duration_s numeric,
              caption text, visibility text, created_at timestamptz, like_count bigint,
              comment_count bigint, liked_by_me boolean, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  s uuid[] := coalesce(seen, '{}');
  explore boolean := scope = 'explore';
  like_h numeric; pop_h numeric := private.setting('feed_popular_hours');
  seen_h numeric := private.setting('feed_seen_hours');
  gap_h numeric := private.setting('feed_owner_gap_hours');
  ids uuid[];
begin
  if scope is null or scope not in ('friends', 'explore') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  if cardinality(s) > 2000 then return; end if;
  if explore then
    perform private.consume('explore', private.setting('max_explore_per_hour'), interval '1 hour');
  end if;
  like_h := private.setting(case when explore then 'feed_like_hours' else 'feed_friend_like_hours' end);

  with interest as materialized (select * from private.species_interest(u)),
  people as materialized (select * from private.owner_interest(u)),
  friends as materialized (
    select case when c.sender = u then c.receiver else c.sender end as fid
      from public.connections c
     where not explore and c.status = 'accepted' and u in (c.sender, c.receiver)),
  candidates as (
    select p.id as pid, p.created_at as at, p.owner_id as oid, p.owner_id = u as mine, coalesce(i.weight, 0) as weight
      from public.pet_posts p
      left join public.pets x on x.id = p.pet_id
      left join interest i on i.species = x.species
     where (case when explore then p.visibility = 'public' and p.hidden_at is null
                 else p.owner_id = u or (p.hidden_at is null and p.owner_id in (select fid from friends)) end)
       and (not coalesce(i.hidden, false) or (not explore and p.owner_id = u))
       and not private.are_blocked(u, p.owner_id)
       and p.id <> all (s)
     order by p.created_at desc, p.id
     limit private.setting('feed_candidates')::int),
  scored as (
    select c.pid, c.at, c.oid,
           extract(epoch from c.at) / 3600
           + case when c.mine then 0 else (c.weight + coalesce(o.weight, 0)) * like_h end
           - case when v.post_id is null then 0 else seen_h end
           + case when explore then least(pop_h, 6 * ln(1
               + (select count(*) from public.pet_post_likes l where l.post_id = c.pid)
               + (select count(*) from public.pet_post_comments k where k.post_id = c.pid))) else 0 end as score
      from candidates c
      left join people o on o.owner_id = c.oid
      left join public.pet_post_views v on v.user_id = u and v.post_id = c.pid
           and v.viewed_at > now() - private.setting('feed_view_days') * interval '1 day'),
  varied as (
    select d.pid, d.at,
           d.score - gap_h * (row_number() over (partition by d.oid order by d.score desc, d.at desc, d.pid) - 1) as score
      from scored d),
  page as (
    select r.pid, r.score, r.at from varied r
     order by r.score desc, r.at desc, r.pid
     limit least(greatest(coalesce(lim, 20), 1), 50))
  select array_agg(g.pid order by g.score desc, g.at desc, g.pid) into ids from page g;

  return query
  select r.* from private.post_rows(u, coalesce(ids, '{}')) r
   order by array_position(ids, r.id);
end $$;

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
    select p.id from public.pet_posts p left join public.pets x on x.id = p.pet_id
     where (before is null or p.created_at < before)
       and private.words_match(words, concat_ws(' ', x.name, p.caption), coalesce(x.species, ''))
       and private.post_findable(u, p.owner_id, p.visibility, p.hidden_at)
     order by p.created_at desc, p.id
     limit least(greatest(coalesce(lim, 30), 1), 50)));
end $$;

commit;
