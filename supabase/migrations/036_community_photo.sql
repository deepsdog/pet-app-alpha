-- 036_community_photo.sql — profile picture for a community (Pak D,
-- 2026-12-27: "untuk communities, ada pilihan untuk upload gambar profile
-- communities tersebut").
-- Run once AFTER 001-034 (035 is separate and not needed). Written to be
-- safely re-runnable. Older app versions keep working.
--
-- Rules
--   * Only the owner of a community sets, replaces or removes its picture.
--   * The file is in the existing private bucket pet-media, in the owner's own
--     folder: <owner_id>/community/<file>.jpg (004 policies for writing).
--   * Everybody who can find the community (signed in, not blocked with the
--     owner) sees the picture, also before joining.
--   * Logos are fine: the animal check (028) is only for posts in tab Anabul.
--   * Reports: after community_photo_hide_report_count different trusted
--     reporters (015 rule) the picture is hidden until the owner sets another
--     one or an administrator shows it again:
--       update public.communities set photo_hidden_at = null where id = '...';
--   * When a community passes to another owner (008 L5), the picture goes: the
--     file belongs to the account that leaves.
begin;

insert into private.settings(key, value, note) values
  ('community_photo_hide_report_count', 3, 'Different trusted reporters before a community picture is hidden.'),
  ('community_photo_max_bytes', 3145728, 'Max size of a community picture (bytes).')
on conflict (key) do nothing;

alter table public.communities add column if not exists photo_path text;
alter table public.communities add column if not exists photo_hidden_at timestamptz;
alter table public.communities drop constraint if exists communities_photo_of_owner;
alter table public.communities add constraint communities_photo_of_owner
  check (photo_path is null or photo_path like owner::text || '/community/%');
create unique index if not exists communities_photo_path on public.communities(photo_path);

create or replace function private.clear_photo_of_old_owner() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.owner is distinct from old.owner then
    new.photo_path := null;
    new.photo_hidden_at := null;
  end if;
  return new;
end $$;
drop trigger if exists communities_clear_photo on public.communities;
create trigger communities_clear_photo before update of owner on public.communities
  for each row execute function private.clear_photo_of_old_owner();

------------------------------------------------------------------------------
-- 1. Reading the file
------------------------------------------------------------------------------
create or replace function public.can_read_community_photo(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
     and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false)
     and exists (select 1 from public.communities c
                  where c.photo_path = p_name
                    and c.photo_hidden_at is null
                    and not private.are_blocked(auth.uid(), c.owner))
$$;

drop policy if exists community_photo_read on storage.objects;
create policy community_photo_read on storage.objects for select to authenticated
  using (bucket_id = 'pet-media' and public.can_read_community_photo(name));

------------------------------------------------------------------------------
-- 2. Set, replace or remove (null). Returns the previous path, so the app can
--    delete that file.
------------------------------------------------------------------------------
create or replace function public.set_community_photo(community uuid, path text) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); previous text; sz bigint; mime text;
begin
  select c.photo_path into previous from public.communities c
   where c.id = community and c.owner = u for update;
  if not found then
    raise exception 'Only the owner can edit / Hanya pemilik yang dapat mengubah';
  end if;
  if path is not distinct from previous then return null; end if;
  if path is not null then
    if path not like u::text || '/community/%' then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
    select coalesce((o.metadata ->> 'size')::bigint, (o.metadata ->> 'contentLength')::bigint, -1),
           lower(coalesce(o.metadata ->> 'mimetype', ''))
      into sz, mime
      from storage.objects o where o.bucket_id = 'pet-media' and o.name = path;
    if sz is null then
      raise exception 'Upload not found, try again / Unggahan tidak ditemukan, coba lagi';
    end if;
    if mime <> 'image/jpeg' or sz > private.setting('community_photo_max_bytes') then
      raise exception 'Photo must be JPEG up to 3 MB / Foto harus JPEG maks. 3 MB';
    end if;
    if exists (select 1 from public.communities c where c.photo_path = path) then
      raise exception 'Invalid file / Berkas tidak valid';
    end if;
  end if;
  perform private.consume('community_edit', private.setting('max_community_edits_per_day'), interval '1 day');
  update public.communities c set photo_path = path, photo_hidden_at = null where c.id = community;
  return previous;
end $$;

------------------------------------------------------------------------------
-- 3. Report
------------------------------------------------------------------------------
create or replace function public.report_community_photo(community uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); own uuid; photo text; mark text; n int;
begin
  select c.owner, c.photo_path into own, photo from public.communities c
   where c.id = community and c.photo_path is not null and c.photo_hidden_at is null;
  if own is null or private.are_blocked(u, own) then
    raise exception 'Picture not found / Gambar tidak ditemukan';
  end if;
  if own = u then raise exception 'Invalid target / Target tidak valid'; end if;
  if reason is null or char_length(btrim(reason)) not between 1 and 1700 then
    raise exception 'Reason required (max 1700 characters) / Alasan wajib (maks. 1700 karakter)';
  end if;
  perform private.consume('report', private.setting('max_report_per_day'), interval '1 day');
  mark := '[community ' || community::text || ' photo ' || photo || '] ';
  insert into public.reports(reporter, target, reason) values (u, own, mark || btrim(reason));
  select count(distinct r.reporter) into n from public.reports r
   where r.target = own and starts_with(r.reason, mark) and private.trusted_reporter(r.reporter);
  if n >= private.setting('community_photo_hide_report_count') then
    update public.communities c set photo_hidden_at = now() where c.id = community;
  end if;
end $$;

------------------------------------------------------------------------------
-- 4. The list also returns the picture (return type changes: drop first)
------------------------------------------------------------------------------
drop function if exists public.list_communities(text);
create function public.list_communities(search text)
returns table(id uuid, name text, description text, member_count bigint, is_member boolean, is_owner boolean,
              photo_path text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.description,
         (select count(*) from public.community_members m where m.community_id = c.id),
         private.is_member(c.id, auth.uid()),
         c.owner = auth.uid(),
         case when c.photo_hidden_at is null then c.photo_path end
    from public.communities c
   where auth.uid() is not null
     and (search is null or btrim(search) = '' or c.name ilike '%' || btrim(search) || '%')
     and not private.are_blocked(auth.uid(), c.owner)
   order by private.is_member(c.id, auth.uid()) desc, 4 desc, c.name
   limit 100
$$;

------------------------------------------------------------------------------
-- 5. Privileges
------------------------------------------------------------------------------
revoke all on function
  public.can_read_community_photo(text), public.set_community_photo(uuid, text),
  public.report_community_photo(uuid, text), public.list_communities(text)
from public, anon;
grant execute on function
  public.can_read_community_photo(text), public.set_community_photo(uuid, text),
  public.report_community_photo(uuid, text), public.list_communities(text)
to authenticated;
revoke all on function private.clear_photo_of_old_owner() from public, anon, authenticated;

commit;
