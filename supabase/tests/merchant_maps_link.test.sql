-- 030: Google Maps link on the merchant application form.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email) values
  ('a5000000-0000-0000-0000-00000000000a', 'owner@example.test'),
  ('b5000000-0000-0000-0000-00000000000b', 'other@example.test'),
  ('c5000000-0000-0000-0000-00000000000c', 'admin@example.test');
insert into private.admins(user_id) values ('c5000000-0000-0000-0000-00000000000c');
insert into storage.objects(bucket_id, name)
  select 'merchant-docs', 'a5000000-0000-0000-0000-00000000000a/ktp' || i || '.jpg' from generate_series(1, 3) i;

-- 1. Which links are accepted
select ok(private.is_google_maps_url(u), 'accepted: ' || u) from unnest(array[
  'https://maps.app.goo.gl/AbC123xyz',
  'https://goo.gl/maps/AbC123',
  'https://www.google.com/maps/place/Klinik/@-6.24,106.80,17z/data=!3d-6.2441!4d106.8003',
  'https://www.google.com/maps/search/?api=1&query=-6.2441,106.8003',
  'https://google.com/maps?q=-6.2,106.8',
  'https://www.google.co.id/maps/place/Klinik',
  'https://maps.google.com/?q=-6.2,106.8',
  'https://maps.google.com/maps?q=-6.2,106.8']) u;
select ok(not private.is_google_maps_url(u), 'refused: ' || u) from unnest(array[
  'https://evil.example/maps',
  'https://maps.app.goo.gl.evil.example/x',
  'https://www.google.com@evil.example/maps/',
  'https://evil.example/https://www.google.com/maps/',
  'https://www.google.com/url?q=https://evil.example',
  'https://maps.google.com/url?q=https://evil.example',
  'https://www.google.com/mapsevil',
  'https://maps.app.goo.gl/',
  'http://www.google.com/maps/',
  'javascript:alert(1)',
  E'https://www.google.com/maps/\nx',
  'https://www.google.com/maps/ x',
  'https://www.google.com/maps/' || repeat('a', 1000)]) u;

-- 2. Submitting
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select throws_like($$select public.submit_merchant_application('Palsu', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'individual', 'a5000000-0000-0000-0000-00000000000a/ktp1.jpg', consent_version => 'v1', maps_url => 'https://evil.example/maps')$$,
  'Use a Google Maps link%', 'other websites are refused');
select lives_ok($$select public.submit_merchant_application('Dengan Link', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'individual', 'a5000000-0000-0000-0000-00000000000a/ktp1.jpg', consent_version => 'v1', maps_url => ' https://maps.app.goo.gl/AbC123 ')$$,
  'submits with a link');
select lives_ok($$select public.submit_merchant_application('Tanpa Link', array['vet'], 'Ani', '08123456789', 'Jakarta', 'Tebet',
  'individual', 'a5000000-0000-0000-0000-00000000000a/ktp2.jpg', consent_version => 'v1')$$,
  'older app versions without the parameter still submit');
select is((select maps_url from public.merchant_applications where business_name = 'Dengan Link'),
  'https://maps.app.goo.gl/AbC123', 'link saved, trimmed; applicant can read it');
select is((select maps_url from public.merchant_applications where business_name = 'Tanpa Link'), null, 'link stays optional');
select throws_ok($$select email from public.merchant_applications$$, '42501', null, 'contact details still not readable');
select throws_like($$select * from public.admin_merchant_applications()$$, '%Administrators only%', 'applicant cannot use the admin list');

-- 3. Others and administrators
select pg_temp.act('b5000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.merchant_applications), 0::bigint, 'another user sees no application or link');
select pg_temp.act('c5000000-0000-0000-0000-00000000000c');
select is((select maps_url from public.admin_merchant_applications('new') where business_name = 'Dengan Link'),
  'https://maps.app.goo.gl/AbC123', 'administrator receives the link');
reset role;
select throws_ok($$update public.merchant_applications set maps_url = 'https://evil.example' $$, '23514', null,
  'the table itself refuses other websites');
select ok(not has_function_privilege('anon', 'public.submit_merchant_application(text,text[],text,text,text,text,text,text,text,text,text,text,text,text)', 'execute'), 'anon cannot submit');
select is((select count(*) from pg_proc where proname = 'submit_merchant_application'), 1::bigint, 'only one version of the function');

select * from finish();
rollback;
