-- 009_merchant_applications.sql — Version 0.5.2-dev: merchant pre-registration.
-- Run once AFTER 001-008. Written to be safely re-runnable.
--
-- The merchant directory is "coming soon". Until it opens, businesses
-- (vets, groomers, pet shops, pet hotels, ...) can leave their details with
-- a short form so the Kumpaw team can contact them before launch.
--
--   * Submitted only through public.submit_merchant_application (validated,
--     rate-limited, consent recorded). Direct INSERT/UPDATE/DELETE denied.
--   * Only administrators read all applications: Supabase Dashboard > Table
--     Editor > merchant_applications (the dashboard bypasses RLS). Status is
--     changed with private.admin_set_application_status(id, status, note).
--   * Applicants see only their OWN applications (status, no admin notes)
--     and can withdraw them (UU PDP right to withdraw consent and erase).
--   * Retention: rows are deleted 12 months after the last update, and with
--     the applicant's account (on delete cascade).
begin;

insert into private.settings(key, value, note) values
  ('max_merchant_applications_per_day', 3, 'Merchant pre-registration forms per account per 24 h.'),
  ('max_open_merchant_applications', 5, 'Open (new/contacted) merchant applications per account.')
on conflict (key) do nothing;

create table if not exists public.merchant_applications(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  business_name text not null
    check (char_length(btrim(business_name)) between 2 and 100 and business_name !~ '[[:cntrl:]]'),
  categories text[] not null
    check (cardinality(categories) between 1 and 9
           and categories <@ array['vet','grooming','pet_shop','hotel','sitter','trainer','cafe','transport','other']),
  contact_name text not null
    check (char_length(btrim(contact_name)) between 2 and 100 and contact_name !~ '[[:cntrl:]]'),
  phone text not null check (phone ~ '^\+?[0-9 ()-]{8,20}$'),
  email text check (email is null or (char_length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')),
  city text not null check (char_length(btrim(city)) between 2 and 80 and city !~ '[[:cntrl:]]'),
  area text not null check (char_length(btrim(area)) between 2 and 100 and area !~ '[[:cntrl:]]'),
  address text check (address is null or (char_length(address) <= 300 and address !~ '[[:cntrl:]]')),
  social text check (social is null or (char_length(social) <= 200 and social !~ '[[:cntrl:]]')),
  description text check (description is null or char_length(description) <= 1000),
  consent_version text not null,
  consented_at timestamptz not null default now(),
  status text not null default 'new' check (status in ('new','contacted','approved','rejected')),
  admin_note text check (admin_note is null or char_length(admin_note) <= 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists merchant_applications_user on public.merchant_applications(user_id);
create index if not exists merchant_applications_status on public.merchant_applications(status, created_at);

alter table public.merchant_applications enable row level security;
revoke all on public.merchant_applications from public, anon, authenticated;
-- Applicants may read a few columns of their own rows (never admin_note).
grant select (id, business_name, categories, city, area, status, created_at)
  on public.merchant_applications to authenticated;
drop policy if exists merchant_applications_own_read on public.merchant_applications;
create policy merchant_applications_own_read on public.merchant_applications
  for select to authenticated using (user_id = auth.uid());

create or replace function private.purge_merchant_applications() returns void
language sql security definer set search_path = '' as $$
  delete from public.merchant_applications where updated_at < now() - interval '12 months';
$$;

create or replace function public.submit_merchant_application(
  business_name text, categories text[], contact_name text, phone text, city text, area text,
  email text default null, address text default null, social text default null,
  description text default null, consent_version text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); new_id uuid; cats text[];
begin
  if consent_version is null or btrim(consent_version) = '' or char_length(consent_version) > 40 then
    raise exception 'Consent required / Persetujuan wajib diberikan';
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
                                           city, area, address, social, description, consent_version)
  values (u, btrim(business_name), cats, btrim(contact_name), btrim(phone), nullif(lower(btrim(email)), ''),
          btrim(city), btrim(area), nullif(btrim(address), ''), nullif(btrim(social), ''),
          nullif(btrim(description), ''), btrim(consent_version))
  returning id into new_id;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', true, btrim(consent_version));
  return new_id;
end $$;

-- Withdraw consent: deletes the applicant's own application entirely.
create or replace function public.withdraw_merchant_application(application uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text;
begin
  delete from public.merchant_applications a where a.id = application and a.user_id = u
    returning a.consent_version into v;
  if v is null then raise exception 'Application not found / Pendaftaran tidak ditemukan'; end if;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_application', false, v);
end $$;

-- Administrator only (SQL Editor): update the status of an application.
create or replace function private.admin_set_application_status(application uuid, new_status text, note text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if new_status not in ('new','contacted','approved','rejected') then raise exception 'Invalid status'; end if;
  update public.merchant_applications
     set status = new_status, admin_note = coalesce(note, admin_note), updated_at = now()
   where id = application;
  if not found then raise exception 'Application not found'; end if;
end $$;

------------------------------------------------------------------------------
-- Privileges
------------------------------------------------------------------------------
revoke all on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
from public, anon;
grant execute on function
  public.submit_merchant_application(text, text[], text, text, text, text, text, text, text, text, text),
  public.withdraw_merchant_application(uuid)
to authenticated;
revoke all on all functions in schema private from public;
do $$ begin
  execute 'revoke all on all functions in schema private from anon, authenticated';
  execute 'revoke all on all tables in schema private from anon, authenticated';
end $$;

-- Daily cleanup when pg_cron is enabled; also runs on every new submission.
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    execute $q$select cron.schedule('purge_merchant_applications', '17 3 * * *', 'select private.purge_merchant_applications()')$q$;
  end if;
end $$;

commit;
