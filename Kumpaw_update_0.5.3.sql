-- Kumpaw update 0.5.3-dev: dokumen KTP/akta pada formulir merchant.
-- Jalankan SEKALI di Supabase SQL Editor (project Kumpaw-dev, sudah berisi 001-009). Aman dijalankan ulang.

-- 010_merchant_documents.sql — Version 0.5.3-dev: identity document on the
-- merchant pre-registration form. Run once AFTER 001-009. Re-runnable.
--
-- Individuals upload their KTP; companies upload their akta pendirian.
--   * Private bucket "merchant-docs" (JPEG/PNG/PDF, max 5 MB), path
--     <user_id>/<file>. Applicants may upload, view and delete ONLY files in
--     their own folder. Nobody else can read them except administrators
--     (Supabase Dashboard > Storage > merchant-docs bypasses RLS).
--   * submit_merchant_application now REQUIRES applicant_type and a document
--     already uploaded to the applicant's own folder. The old 11-argument
--     version is removed, so an outdated app cannot skip the document.
--   * Withdraw returns the document path so the app deletes the file through
--     the Storage API (Supabase does not allow deleting storage files from
--     SQL). Account deletion removes the whole folder from the app.
--   * Retention: after 12 months the application row is purged; the file
--     then shows up in private.merchant_docs_orphans for the administrator
--     to delete in the dashboard (see docs/ADMIN_MERCHANT_APPLICATIONS.md).
begin;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('merchant-docs', 'merchant-docs', false, 5242880, array['image/jpeg', 'image/png', 'application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists merchant_docs_own_read on storage.objects;
drop policy if exists merchant_docs_own_insert on storage.objects;
drop policy if exists merchant_docs_own_delete on storage.objects;
create policy merchant_docs_own_read on storage.objects for select to authenticated
  using (bucket_id = 'merchant-docs' and (storage.foldername(name))[1] = auth.uid()::text);
create policy merchant_docs_own_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'merchant-docs' and (storage.foldername(name))[1] = auth.uid()::text
              and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false));
create policy merchant_docs_own_delete on storage.objects for delete to authenticated
  using (bucket_id = 'merchant-docs' and (storage.foldername(name))[1] = auth.uid()::text);
-- No UPDATE policy: a document cannot be swapped after submission.

alter table public.merchant_applications
  add column if not exists applicant_type text check (applicant_type in ('individual','company')),
  add column if not exists document_type text check (document_type in ('ktp','akta')),
  add column if not exists document_path text check (document_path is null or char_length(document_path) <= 300);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'merchant_applications_doc_matches_type') then
    alter table public.merchant_applications add constraint merchant_applications_doc_matches_type
      check (document_type is null or (applicant_type = 'individual' and document_type = 'ktp')
                                   or (applicant_type = 'company' and document_type = 'akta'));
  end if;
end $$;
create unique index if not exists merchant_applications_document on public.merchant_applications(document_path)
  where document_path is not null;
grant select (applicant_type, document_type) on public.merchant_applications to authenticated;

drop function if exists public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text);
create or replace function public.submit_merchant_application(
  business_name text, categories text[], contact_name text, phone text, city text, area text,
  applicant_type text, document_path text,
  email text default null, address text default null, social text default null,
  description text default null, consent_version text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; cats text[]; doc text := btrim(document_path);
begin
  if consent_version is null or btrim(consent_version) = '' or char_length(consent_version) > 40 then
    raise exception 'Consent required / Persetujuan wajib diberikan';
  end if;
  if applicant_type is null or applicant_type not in ('individual','company') then
    raise exception 'Choose individual or company / Pilih perorangan atau badan usaha';
  end if;
  if doc is null or doc = '' or split_part(doc, '/', 1) <> u::text
     or not exists (select 1 from storage.objects o where o.bucket_id = 'merchant-docs' and o.name = doc) then
    raise exception 'Identity document required / Dokumen identitas (KTP atau akta) wajib diunggah';
  end if;
  if exists (select 1 from public.merchant_applications a where a.document_path = doc) then
    raise exception 'Document already used / Dokumen sudah dipakai, unggah ulang';
  end if;
  select coalesce(array_agg(distinct c order by c), '{}') into cats from unnest(categories) c;
  if cardinality(cats) = 0 then
    raise exception 'Choose at least one category / Pilih minimal satu kategori';
  end if;
  if (select count(*) from public.merchant_applications a
       where a.user_id = u and a.status in ('new','contacted'))
     >= private.setting('max_open_merchant_applications') then
    raise exception 'Too many open applications / Terlalu banyak pendaftaran yang sedang diproses';
  end if;
  perform private.consume('merchant_application', private.setting('max_merchant_applications_per_day'), interval '1 day');
  perform private.purge_merchant_applications();
  insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, email,
                                           city, area, address, social, description, consent_version,
                                           applicant_type, document_type, document_path)
  values (u, btrim(business_name), cats, btrim(contact_name), btrim(phone), nullif(lower(btrim(email)), ''),
          btrim(city), btrim(area), nullif(btrim(address), ''), nullif(btrim(social), ''),
          nullif(btrim(description), ''), btrim(consent_version),
          applicant_type, case applicant_type when 'individual' then 'ktp' else 'akta' end, doc)
  returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', true, btrim(consent_version));
  return new_id;
end $$;

-- Withdraw: deletes the application and returns the document path, which
-- the app then removes from storage.
drop function if exists public.withdraw_merchant_application(uuid);
create or replace function public.withdraw_merchant_application(application uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text; doc text;
begin
  delete from public.merchant_applications a where a.id = application and a.user_id = u
    returning a.consent_version, a.document_path into v, doc;
  if v is null then raise exception 'Application not found / Pendaftaran tidak ditemukan'; end if;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', false, v);
  return doc;
end $$;

-- Administrator: documents no longer attached to an application (withdrawn
-- without file removal, purged after 12 months, or uploaded but never
-- submitted for 24 h). Delete them in Dashboard > Storage > merchant-docs.
create or replace view private.merchant_docs_orphans as
  select o.name as path, o.created_at
    from storage.objects o
   where o.bucket_id = 'merchant-docs'
     and o.created_at < now() - interval '24 hours'
     and not exists (select 1 from public.merchant_applications a where a.document_path = o.name);

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
from public, anon;
grant execute on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

commit;
