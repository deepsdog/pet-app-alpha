-- 028_photo_animal_check.sql — photo posts must show an animal (Pak D,
-- 2026-12-26: "foto yang diupload harus ada binatangnya, tidak boleh manusia
-- saja atau lokasi saja"). Run once AFTER 001-027. Safe to re-run. Older app
-- versions keep working.
--
-- * The Edge Function check-post-photo looks at the uploaded photo with a small
--   model that runs inside the function (no paid service, photos never leave
--   Supabase) and stores a verdict here. A person together with an animal is
--   fine; a photo of only people, a place, food or a toy is refused.
-- * create_pet_post refuses a photo with a negative verdict. Without a verdict
--   (older app, or the function was unreachable) the post is created but stays
--   hidden for others (hidden_reason 'photo_check') until the function has
--   checked it; a job calls the function every minute while such posts exist.
--   No animal found: the post stays hidden (hidden_reason 'no_animal').
-- * The verdict belongs to one stored file (storage.objects.id), so replacing
--   the file under the same name needs a new check.
-- * Only photo posts of the tab Anabul. Videos are not checked; they still
--   have the report reason "Bukan hewan peliharaan".
-- * Settings: post_photo_check (1 on, 0 off) and post_photo_min_score.
begin;

insert into private.settings(key, value, note) values
  ('post_photo_check',     1,    '1 = photo posts must show an animal (Edge Function check-post-photo); 0 = off.'),
  ('post_photo_min_score', 0.6, 'Lowest animal score (0-1) that passes. Lower = fewer pet photos refused, more photos without a pet accepted.')
on conflict (key) do nothing;

create table if not exists private.post_photo_checks(
  object_id uuid primary key,          -- storage.objects.id of the checked file
  score numeric not null check (score between 0 and 1),
  has_animal boolean not null,
  checked_at timestamptz not null default now()
);
create index if not exists post_photo_checks_at on private.post_photo_checks(checked_at);
alter table private.post_photo_checks enable row level security;

alter table public.pet_posts add column if not exists photo_check_tries int not null default 0;

create or replace function private.post_object_id(p_name text) returns uuid
language sql stable security definer set search_path = '' as $$
  select o.id from storage.objects o where o.bucket_id = 'pet-posts' and o.name = p_name
$$;

-- true / false, or null when this exact file has not been checked yet.
create or replace function private.post_photo_verdict(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select c.has_animal from private.post_photo_checks c where c.object_id = private.post_object_id(p_name)
$$;

------------------------------------------------------------------------------
-- 1. For the Edge Function (service role only)
------------------------------------------------------------------------------
-- The file to check and, if it was checked before, its verdict.
create or replace function public.admin_post_photo(p_name text)
returns table(object_id uuid, has_animal boolean)
language sql stable security definer set search_path = '' as $$
  select o.id, private.post_photo_verdict(p_name)
    from storage.objects o
   where o.bucket_id = 'pet-posts' and o.name = p_name
$$;

-- Stores the score and answers whether the photo passes. Posts waiting for
-- this file become visible, or stay hidden when there is no animal.
create or replace function public.admin_record_post_photo(p_name text, p_object uuid, p_score numeric)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare ok boolean := p_score >= private.setting('post_photo_min_score');
begin
  insert into private.post_photo_checks(object_id, score, has_animal) values (p_object, p_score, ok)
  on conflict (object_id) do update set score = excluded.score, has_animal = excluded.has_animal, checked_at = now();
  -- Verdicts are needed only between the upload and the post.
  delete from private.post_photo_checks c where c.checked_at < now() - interval '30 days';
  if private.post_object_id(p_name) = p_object then
    if ok then
      update public.pet_posts p set hidden_at = null, hidden_reason = null
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    else
      update public.pet_posts p set hidden_reason = 'no_animal'
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    end if;
  end if;
  return ok;
end $$;

-- Posts waiting for a check. After 5 tries a post is left to the administrator
-- (it is in private.pet_posts_review).
create or replace function public.admin_pending_post_photos(lim int default 3) returns setof text
language sql volatile security definer set search_path = '' as $$
  update public.pet_posts p set photo_check_tries = p.photo_check_tries + 1
   where p.id in (select x.id from public.pet_posts x
                   where x.hidden_reason = 'photo_check' and x.photo_check_tries < 5
                   order by x.photo_check_tries, x.created_at
                   limit least(greatest(coalesce(lim, 3), 1), 10)
                   for update skip locked)
  returning p.media_path
$$;

-- For the every-minute job: is there anything to do?
create or replace function private.post_photos_waiting() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.pet_posts p
                  where p.hidden_reason = 'photo_check' and p.photo_check_tries < 5)
$$;
create index if not exists pet_posts_photo_check on public.pet_posts(created_at)
  where hidden_reason = 'photo_check';

------------------------------------------------------------------------------
-- 2. Upload rule (from 015) and create_pet_post (from 015) with the check
------------------------------------------------------------------------------
create or replace function private.can_upload_post_media(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  u uuid := auth.uid();
  pending int; recent int;
begin
  if u is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then return false; end if;
  if (storage.foldername(p_name))[1] is distinct from u::text
     or (storage.foldername(p_name))[2] not in ('p', 't') then
    return false;
  end if;
  -- 028: a file that belongs to a post can no longer be deleted and replaced
  -- by another one under the same name (that would skip the photo check).
  if exists (select 1 from public.pet_posts p where p.media_path = p_name or p.thumb_path = p_name) then
    return false;
  end if;
  select count(*) into pending
    from storage.objects o
   where o.bucket_id = 'pet-posts' and (storage.foldername(o.name))[1] = u::text
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name);
  if pending >= private.setting('post_pending_max') then return false; end if;
  select count(*) into recent
    from storage.objects o
   where o.bucket_id = 'pet-posts' and (storage.foldername(o.name))[1] = u::text
     and o.created_at > now() - interval '1 hour';
  if recent >= private.setting('post_uploads_per_hour') then return false; end if;
  if private.post_bucket_bytes(u) >= private.setting('max_post_storage_mb_user') * 1048576 then return false; end if;
  if private.post_bucket_bytes(null) >= private.setting('max_post_storage_mb_total') * 1048576 then return false; end if;
  return true;
end $$;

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

------------------------------------------------------------------------------
-- 3. Privileges
------------------------------------------------------------------------------
revoke all on private.post_photo_checks from public, anon, authenticated;
revoke all on function
  private.post_object_id(text), private.post_photo_verdict(text), private.post_photos_waiting(),
  private.can_upload_post_media(text)
from public, anon, authenticated;
revoke all on function
  public.admin_post_photo(text), public.admin_record_post_photo(text, uuid, numeric),
  public.admin_pending_post_photos(int)
from public, anon, authenticated;
grant execute on function
  public.admin_post_photo(text), public.admin_record_post_photo(text, uuid, numeric),
  public.admin_pending_post_photos(int)
to service_role;

commit;
