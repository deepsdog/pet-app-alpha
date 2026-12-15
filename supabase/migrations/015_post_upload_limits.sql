-- 015 (0.6.2): pet-post upload limits and fairer reports, from the QA review
-- of 2026-12-12. Run once AFTER 001-014. Safe to re-run.
--
-- High: the storage policy let any user upload files into their own
-- pet-posts folder without creating a post. Quotas were checked only in
-- create_pet_post, so 60 x 20 MB direct uploads (1.2 GB) passed and could
-- fill the Supabase Free plan (1 GB) for everyone.
--  * Uploads are now checked in the storage INSERT policy itself
--    (private.can_upload_post_media): at most post_pending_max files not yet
--    attached to a post, post_uploads_per_hour uploads per hour, and the
--    account and project budgets count EVERY file in the bucket (attached or
--    not), so the bucket can no longer grow past max_post_storage_mb_total.
--  * create_pet_post also counts unattached files in the budgets.
--  * Leftovers are deleted daily by the Edge Function cleanup-post-media
--    (service role, Storage API); public.admin_orphan_post_media lists them.
--
-- Medium: two brand-new accounts could hide any public post by reporting it.
--  * Only "trusted" reporters count towards automatic hiding: account at
--    least report_trust_min_days old (default 7) with at least one pet.
--  * spam / other / not_pet need report_hide_count_low (3) trusted reporters
--    on any post; nudity / animal_cruelty need 2 trusted reporters.
--  * Every report still reaches the admin queue (private.pet_posts_review),
--    which now shows how many reporters are trusted.

insert into private.settings(key, value, note) values
  ('post_pending_max',        6,  'Files in pet-posts per account not (yet) attached to a post.'),
  ('post_uploads_per_hour',  30,  'Files uploaded to pet-posts per account per hour.'),
  ('report_trust_min_days',   7,  'Account age (days) before its post reports count towards automatic hiding.'),
  ('report_trust_require_pet', 1, '1 = a reporter needs at least one pet to count towards automatic hiding.'),
  ('report_hide_count_low',   3,  'Trusted reporters needed to auto-hide a post for spam / other / not a pet.'),
  ('report_hide_count_high',  2,  'Trusted reporters needed to auto-hide a post for nudity / animal cruelty.')
on conflict (key) do nothing;
update private.settings set note = 'Unused since 015 (see report_hide_count_low / _high).'
 where key in ('post_hide_report_count', 'post_hide_report_count_public');

------------------------------------------------------------------------------
-- 1. Size of files in the bucket (attached or not).
------------------------------------------------------------------------------
create or replace function private.post_bucket_bytes(p_owner uuid default null) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(coalesce((o.metadata ->> 'size')::bigint,
                                         (o.metadata ->> 'contentLength')::bigint, 0), 0)), 0)::bigint
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and (p_owner is null or (storage.foldername(o.name))[1] = p_owner::text)
$$;

-- Storage INSERT check. Runs as the uploading user's policy, so it is a
-- security definer function that only answers true/false.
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

-- Wrapper callable from the policy (policies run as the signed-in user).
create or replace function public.can_upload_post_media(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.can_upload_post_media(p_name)
$$;
revoke all on function public.can_upload_post_media(text) from public, anon;
grant execute on function public.can_upload_post_media(text) to authenticated;

drop policy if exists pet_posts_insert on storage.objects;
create policy pet_posts_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-posts' and public.can_upload_post_media(name));

------------------------------------------------------------------------------
-- 2. create_pet_post: budgets count every file in the bucket. The file being
--    attached is already in the bucket, so it is counted once.
------------------------------------------------------------------------------
create or replace function public.create_pet_post(
  pet uuid, kind text, media_path text, thumb_path text default null,
  caption text default null, duration_s numeric default null, visibility text default 'friends')
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  m_size bigint; m_mime text; t_size bigint; t_mime text;
  new_id uuid; cap text := nullif(btrim(caption), '');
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
  insert into public.pet_posts(owner_id, pet_id, kind, media_path, thumb_path, size_bytes, duration_s, caption, visibility)
  values (u, pet, kind, media_path, thumb_path, m_size + coalesce(t_size, 0),
          case when kind = 'video' then duration_s end, cap, coalesce(visibility, 'friends'))
  returning id into new_id;
  return new_id;
end $$;

------------------------------------------------------------------------------
-- 3. Leftover files for the daily Edge Function (service role only).
------------------------------------------------------------------------------
create or replace function public.admin_orphan_post_media(lim int default 500) returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name
    from storage.objects o
   where o.bucket_id = 'pet-posts'
     and o.created_at < now() - interval '1 day'
     and not exists (select 1 from public.pet_posts p where p.media_path = o.name or p.thumb_path = o.name)
   order by o.created_at
   limit least(greatest(coalesce(lim, 500), 1), 1000)
$$;
revoke all on function public.admin_orphan_post_media(int) from public, anon, authenticated;
grant execute on function public.admin_orphan_post_media(int) to service_role;

------------------------------------------------------------------------------
-- 4. Reports: only trusted reporters hide posts automatically.
------------------------------------------------------------------------------
create or replace function private.trusted_reporter(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles o
     where o.id = u
       and o.created_at <= now() - make_interval(days => private.setting('report_trust_min_days')::int)
       and (private.setting('report_trust_require_pet') = 0
            or exists (select 1 from public.pets x where x.owner_id = u)))
$$;

create or replace function public.report_pet_post(post uuid, category text, note text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); owner uuid; n_low int; n_high int;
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

  select count(*) filter (where true),
         count(*) filter (where r.category in ('nudity', 'animal_cruelty'))
    into n_low, n_high
    from public.pet_post_reports r
   where r.post_id = post and private.trusted_reporter(r.reporter);
  if n_low >= private.setting('report_hide_count_low')
     or n_high >= private.setting('report_hide_count_high') then
    update public.pet_posts p set hidden_at = coalesce(p.hidden_at, now()), hidden_reason = 'reports'
     where p.id = post;
  end if;
end $$;

drop view if exists private.pet_posts_review;
create view private.pet_posts_review as
  select p.id, p.owner_id, o.display_name, p.kind, p.visibility, p.media_path, p.caption, p.hidden_at, p.hidden_reason,
         count(r.*) as reports,
         count(r.*) filter (where private.trusted_reporter(r.reporter)) as trusted_reports,
         string_agg(distinct r.category, ', ') as categories, max(r.created_at) as last_report
    from public.pet_posts p
    join public.profiles o on o.id = p.owner_id
    left join public.pet_post_reports r on r.post_id = p.id
   group by p.id, o.display_name
  having count(r.*) > 0 or p.hidden_at is not null
   order by max(r.created_at) desc nulls last;

------------------------------------------------------------------------------
-- 5. Profile header: friend count only for viewers who may see the profile.
------------------------------------------------------------------------------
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
    case when private.can_view(u, target)
         then (select count(*) from public.connections c
                where c.status = 'accepted' and (c.sender = target or c.receiver = target))
    end;
end $$;

revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;
