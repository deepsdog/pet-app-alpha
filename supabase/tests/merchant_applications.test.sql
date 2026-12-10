-- pgTAP tests for migration 009 (merchant pre-registration form). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.act_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', true); perform set_config('role', 'anon', true); end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A = business applicant, B = another user.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test');

-- 1. Submitting
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.submit_merchant_application('Groom Ceria', array['grooming','pet_shop','grooming'],
  'Budi Santoso', '+62 812 3456 7890', 'Jakarta Selatan', 'Kebayoran Baru',
  ' Budi@Example.Test ', 'Jl. Contoh 2', '@groomceria', 'Grooming kucing dan anjing', 'merchant-form-2026-12')$$,
  'signed-in user submits the form');
select is((select categories from public.merchant_applications), array['grooming','pet_shop'],
  'categories de-duplicated and sorted');
select is((select status from public.merchant_applications), 'new', 'new application starts as new');
select throws_ok($$select email from public.merchant_applications$$, '42501', null,
  'applicant cannot read contact details back (column not granted)');
select throws_ok($$select admin_note from public.merchant_applications$$, '42501', null, 'applicant cannot read admin notes');
select throws_ok($$insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, city, area, consent_version)
  values (auth.uid(), 'X Shop', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'v')$$, '42501', null, 'direct insert denied');
select throws_ok($$update public.merchant_applications set status = 'approved'$$, '42501', null, 'applicant cannot change status');
select throws_like($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet')$$,
  'Consent required%', 'consent is mandatory');
select throws_like($$select public.submit_merchant_application('Toko', array[]::text[], 'Ani', '08123456789', 'Jakarta', 'Tebet', consent_version => 'v1')$$,
  'Choose at least one category%', 'at least one category');
select throws_ok($$select public.submit_merchant_application('Toko', array['casino'], 'Ani', '08123456789', 'Jakarta', 'Tebet', consent_version => 'v1')$$,
  '23514', null, 'unknown category rejected');
select throws_ok($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', 'call me', 'Jakarta', 'Tebet', consent_version => 'v1')$$,
  '23514', null, 'invalid phone rejected');
select throws_ok($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'not-an-email', consent_version => 'v1')$$,
  '23514', null, 'invalid email rejected');
select lives_ok($$select public.submit_merchant_application('Klinik Sehat', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', consent_version => 'v1')$$,
  'second application');
select lives_ok($$select public.submit_merchant_application('Hotel Meong', array['hotel'], 'Ani', '08123456789', 'Depok', 'Beji', consent_version => 'v1')$$,
  'third application');
select throws_like($$select public.submit_merchant_application('Satu Lagi', array['hotel'], 'Ani', '08123456789', 'Depok', 'Beji', consent_version => 'v1')$$,
  'Rate limit%', 'daily limit of 3 forms');
reset role;
select is((select count(*) from private.consent_log where purpose = 'merchant_application' and granted), 3::bigint, 'consent logged per submission');

-- 2. Privacy between users
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.merchant_applications), 0::bigint, 'other users see no applications');
select throws_like($$select public.withdraw_merchant_application((select id from public.merchant_applications limit 1))$$,
  'Application not found%', 'cannot withdraw someone else''s application');
reset role;
select is((select count(*) from public.merchant_applications), 3::bigint, 'administrator (dashboard) sees all applications');
select pg_temp.act_anon();
select throws_ok($$select public.submit_merchant_application('Anon', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', consent_version => 'v1')$$,
  '42501', null, 'anonymous visitors cannot submit');
select throws_ok($$select count(*) from public.merchant_applications$$, '42501', null, 'anonymous visitors cannot read');
reset role;

-- 3. Administrator workflow, applicant view, withdrawal
select private.admin_set_application_status((select id from public.merchant_applications where business_name = 'Groom Ceria'), 'contacted', 'Telepon 10/12');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select status from public.merchant_applications where business_name = 'Groom Ceria'), 'contacted', 'applicant sees updated status');
select is((select count(*) from public.merchant_applications), 3::bigint, 'applicant sees own applications');
select lives_ok($$select public.withdraw_merchant_application((select id from public.merchant_applications where business_name = 'Hotel Meong'))$$,
  'applicant withdraws an application');
select is((select count(*) from public.merchant_applications), 2::bigint, 'withdrawn application deleted');
reset role;
select is((select count(*) from private.consent_log where purpose = 'merchant_application' and not granted), 1::bigint, 'withdrawal logged');
select throws_like($$select private.admin_set_application_status((select id from public.merchant_applications limit 1), 'paid')$$,
  'Invalid status%', 'administrator status values checked');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_ok($$select private.admin_set_application_status((select id from public.merchant_applications limit 1), 'approved')$$,
  '42501', null, 'users cannot call administrator functions');
reset role;

-- 4. Retention and account deletion
update public.merchant_applications set updated_at = now() - interval '13 months' where business_name = 'Klinik Sehat';
select private.purge_merchant_applications();
select is((select count(*) from public.merchant_applications), 1::bigint, 'applications older than 12 months purged');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select public.delete_my_account();
reset role;
select is((select count(*) from public.merchant_applications), 0::bigint, 'applications deleted with the account');

select * from finish();
rollback;
