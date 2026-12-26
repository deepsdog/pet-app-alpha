-- 030: Google Maps link on the merchant application form.
--   * merchant_applications.maps_url: optional link pasted by the applicant,
--     so the administrator can open the place in Google Maps while reviewing.
--   * Only Google Maps addresses are accepted, checked by the table itself:
--     an administrator taps this link, so it must not lead anywhere else.
--   * The link is not published. The map still uses the point the owner marks
--     (set_merchant_listing, migration 024).
--   * Older app versions keep working: the new parameter is optional.
-- Safe to run twice.
begin;

create or replace function private.is_google_maps_url(url text) returns boolean
language sql immutable set search_path = '' as $$
  select url is not null and char_length(url) <= 1000
     and url !~ '[[:space:][:cntrl:]<>"\\]'
     and url ~ '^https://((www\.)?google\.(com|co\.id)/maps([/?].*)?|maps\.google\.(com|co\.id)/(maps[/?].*|\?.*)|maps\.app\.goo\.gl/.+|goo\.gl/maps/.+)$'
$$;

alter table public.merchant_applications add column if not exists maps_url text;
alter table public.merchant_applications drop constraint if exists merchant_applications_maps_url_check;
alter table public.merchant_applications add constraint merchant_applications_maps_url_check
  check (maps_url is null or private.is_google_maps_url(maps_url));
-- The applicant may read their own link (row access stays limited by RLS).
grant select (maps_url) on public.merchant_applications to authenticated;

------------------------------------------------------------------------------
-- Submit: same as migration 010, plus maps_url
------------------------------------------------------------------------------
drop function if exists public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text);
create or replace function public.submit_merchant_application(
  business_name text, categories text[], contact_name text, phone text, city text, area text,
  applicant_type text, document_path text,
  email text default null, address text default null, social text default null,
  description text default null, consent_version text default null,
  maps_url text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; cats text[]; doc text := btrim(document_path);
  maps text := nullif(btrim(maps_url), '');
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
  if maps is not null and not private.is_google_maps_url(maps) then
    raise exception 'Use a Google Maps link / Gunakan link dari Google Maps';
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
                                           applicant_type, document_type, document_path, maps_url)
  values (u, btrim(business_name), cats, btrim(contact_name), btrim(phone), nullif(lower(btrim(email)), ''),
          btrim(city), btrim(area), nullif(btrim(address), ''), nullif(btrim(social), ''),
          nullif(btrim(description), ''), btrim(consent_version),
          applicant_type, case applicant_type when 'individual' then 'ktp' else 'akta' end, doc, maps)
  returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', true, btrim(consent_version));
  return new_id;
end $$;

------------------------------------------------------------------------------
-- Administrator list: same as migration 024, plus maps_url
------------------------------------------------------------------------------
drop function if exists public.admin_merchant_applications(text);
create function public.admin_merchant_applications(status_filter text default null)
returns table(id uuid, business_name text, categories text[], contact_name text, phone text,
              email text, city text, area text, address text, social text, description text,
              applicant_type text, document_type text, document_path text,
              status text, admin_note text, created_at timestamptz, updated_at timestamptz,
              listing_latitude double precision, listing_longitude double precision, is_listed boolean, maps_url text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_admin();
  if status_filter is not null and status_filter not in ('new','contacted','approved','rejected') then
    raise exception 'Invalid status';
  end if;
  return query
  select a.id, a.business_name, a.categories, a.contact_name, a.phone, a.email, a.city, a.area,
         a.address, a.social, a.description, a.applicant_type, a.document_type, a.document_path,
         a.status, a.admin_note, a.created_at, a.updated_at,
         extensions.st_y(a.listing_location::extensions.geometry),
         extensions.st_x(a.listing_location::extensions.geometry),
         exists (select 1 from public.merchants m
                  where m.application_id = a.id and m.verification_status = 'verified'),
         a.maps_url
    from public.merchant_applications a
   where status_filter is null or a.status = status_filter
   order by a.created_at desc
   limit 500;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function private.is_google_maps_url(text) from public, anon, authenticated;
-- The table check also runs for changes made with the service role.
grant execute on function private.is_google_maps_url(text) to service_role;
revoke all on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text, text),
  public.admin_merchant_applications(text)
from public, anon;
grant execute on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text, text, text, text),
  public.admin_merchant_applications(text)
to authenticated;

commit;
