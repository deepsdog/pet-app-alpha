-- pgTAP tests for migrations 009-010 (merchant pre-registration form + identity document). Rolled back.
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

-- 0. Identity documents (010): own folder only, private
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$insert into storage.objects(bucket_id, name)
  select 'merchant-docs', 'a0000000-0000-0000-0000-00000000000a/' || f
    from unnest(array['ktp1.jpg','akta1.pdf','akta2.pdf','akta3.pdf','akta4.pdf','akta5.pdf','akta6.pdf',
                      'akta7.pdf','akta8.pdf','akta9.pdf','akta10.pdf','spare.pdf']) f$$,
  'applicant uploads documents to own folder');
select throws_ok($$insert into storage.objects(bucket_id, name) values ('merchant-docs', 'b0000000-0000-0000-0000-00000000000b/ktp.jpg')$$,
  '42501', null, 'cannot upload into another user''s folder');
select is((select count(*) from storage.objects where bucket_id = 'merchant-docs'), 12::bigint, 'applicant sees own documents');
select throws_like($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'company', null, consent_version => 'v1')$$, 'Identity document required%', 'document is mandatory');
select throws_like($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'company', 'a0000000-0000-0000-0000-00000000000a/missing.pdf', consent_version => 'v1')$$, 'Identity document required%', 'document must exist in storage');
select throws_like($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'robot', 'a0000000-0000-0000-0000-00000000000a/spare.pdf', consent_version => 'v1')$$, 'Choose individual or company%', 'applicant type checked');
reset role;
insert into storage.objects(bucket_id, name) values ('merchant-docs', 'b0000000-0000-0000-0000-00000000000b/ktpB.jpg');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'individual', 'b0000000-0000-0000-0000-00000000000b/ktpB.jpg', consent_version => 'v1')$$, 'Identity document required%',
  'cannot attach another user''s document');
select is((select count(*) from storage.objects where name like 'b0000000%'), 0::bigint, 'cannot see another user''s documents');
select is((select count(*) from public.merchant_applications), 0::bigint, 'nothing saved by failed attempts');

-- 1. Submitting
select lives_ok($$select public.submit_merchant_application('Groom Ceria', array['grooming','pet_shop','grooming'],
  'Budi Santoso', '+62 812 3456 7890', 'Jakarta Selatan', 'Kebayoran Baru',
  'individual', 'a0000000-0000-0000-0000-00000000000a/ktp1.jpg', ' Budi@Example.Test ', 'Jl. Contoh 2', '@groomceria', 'Grooming kucing dan anjing', 'merchant-form-2026-12')$$,
  'signed-in user submits the form');
select is((select categories from public.merchant_applications), array['grooming','pet_shop'],
  'categories de-duplicated and sorted');
select is((select status from public.merchant_applications), 'new', 'new application starts as new');
select is((select document_type from public.merchant_applications), 'ktp', 'individual -> KTP');
select throws_ok($$select email from public.merchant_applications$$, '42501', null,
  'applicant cannot read contact details back (column not granted)');
select throws_ok($$select admin_note from public.merchant_applications$$, '42501', null, 'applicant cannot read admin notes');
select throws_ok($$select document_path from public.merchant_applications$$, '42501', null, 'document path not readable by applicant');
select throws_like($$select public.submit_merchant_application('Dobel', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'individual', 'a0000000-0000-0000-0000-00000000000a/ktp1.jpg', consent_version => 'v1')$$, 'Document already used%', 'one document per application');
update storage.objects set name = name || 'x' where bucket_id = 'merchant-docs';
select is((select count(*) from storage.objects where name like '%x'), 0::bigint, 'documents cannot be renamed or swapped (no update policy)');
select throws_ok($$insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, city, area, consent_version)
  values (auth.uid(), 'X Shop', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'v')$$, '42501', null, 'direct insert denied');
select throws_ok($$update public.merchant_applications set status = 'approved'$$, '42501', null, 'applicant cannot change status');
select throws_like($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta2.pdf')$$,
  'Consent required%', 'consent is mandatory');
select throws_like($$select public.submit_merchant_application('Toko', array[]::text[], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta3.pdf', consent_version => 'v1')$$,
  'Choose at least one category%', 'at least one category');
select throws_ok($$select public.submit_merchant_application('Toko', array['casino'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta4.pdf', consent_version => 'v1')$$,
  '23514', null, 'unknown category rejected');
select throws_ok($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', 'call me', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta10.pdf', consent_version => 'v1')$$,
  '23514', null, 'invalid phone rejected');
select throws_ok($$select public.submit_merchant_application('Toko', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta5.pdf', 'not-an-email', consent_version => 'v1')$$,
  '23514', null, 'invalid email rejected');
select lives_ok($$select public.submit_merchant_application('Klinik Sehat', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta6.pdf', consent_version => 'v1')$$,
  'second application');
select lives_ok($$select public.submit_merchant_application('Hotel Meong', array['hotel'], 'Ani', '08123456789', 'Depok', 'Beji', 'company', 'a0000000-0000-0000-0000-00000000000a/akta7.pdf', consent_version => 'v1')$$,
  'third application');
select throws_like($$select public.submit_merchant_application('Satu Lagi', array['hotel'], 'Ani', '08123456789', 'Depok', 'Beji', 'company', 'a0000000-0000-0000-0000-00000000000a/akta8.pdf', consent_version => 'v1')$$,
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
select throws_ok($$select public.submit_merchant_application('Anon', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet', 'company', 'a0000000-0000-0000-0000-00000000000a/akta9.pdf', consent_version => 'v1')$$,
  '42501', null, 'anonymous visitors cannot submit');
select throws_ok($$select count(*) from public.merchant_applications$$, '42501', null, 'anonymous visitors cannot read');
reset role;

-- 3. Administrator workflow, applicant view, withdrawal
select private.admin_set_application_status((select id from public.merchant_applications where business_name = 'Groom Ceria'), 'contacted', 'Telepon 10/12');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select status from public.merchant_applications where business_name = 'Groom Ceria'), 'contacted', 'applicant sees updated status');
select is((select count(*) from public.merchant_applications), 3::bigint, 'applicant sees own applications');
select is((select public.withdraw_merchant_application((select id from public.merchant_applications where business_name = 'Hotel Meong'))),
  'a0000000-0000-0000-0000-00000000000a/akta7.pdf', 'withdraw returns the document path for deletion');
select lives_ok($$delete from storage.objects where name = 'a0000000-0000-0000-0000-00000000000a/akta7.pdf'$$, 'applicant deletes own document');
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
update storage.objects set created_at = now() - interval '2 days' where bucket_id = 'merchant-docs';
select ok((select bool_or(path = 'a0000000-0000-0000-0000-00000000000a/akta6.pdf') from private.merchant_docs_orphans),
  'purged application''s document listed for the administrator');
select ok(not (select bool_or(path = 'a0000000-0000-0000-0000-00000000000a/ktp1.jpg') from private.merchant_docs_orphans),
  'documents of live applications are not listed');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select public.delete_my_account();
reset role;
select is((select count(*) from public.merchant_applications), 0::bigint, 'applications deleted with the account');

select * from finish();
rollback;
