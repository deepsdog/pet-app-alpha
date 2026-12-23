-- 024: approved application + owner's consent -> real merchant on the map.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.app(n text) returns uuid language sql security definer as $$
  select id from public.merchant_applications where business_name = n $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email) values
  ('a4000000-0000-0000-0000-00000000000a', 'owner@example.test'),
  ('b4000000-0000-0000-0000-00000000000b', 'user@example.test'),
  ('c4000000-0000-0000-0000-00000000000c', 'admin@example.test');
insert into public.profiles(id, display_name) values
  ('a4000000-0000-0000-0000-00000000000a', 'Pemilik'), ('b4000000-0000-0000-0000-00000000000b', 'Pengguna'),
  ('c4000000-0000-0000-0000-00000000000c', 'Pengelola')
  on conflict (id) do update set display_name = excluded.display_name;
insert into private.admins(user_id) values ('c4000000-0000-0000-0000-00000000000c');
insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, email, city, area, address, social, description, consent_version)
values
 ('a4000000-0000-0000-0000-00000000000a', 'Uji Klinik', array['grooming','vet'], 'Nama Rahasia', '0812-0000-1111', 'rahasia@example.test', 'Jakarta Selatan', 'Tebet', 'Jl. Uji 1', '@uji.klinik', 'Klinik uji', 'v1'),
 ('a4000000-0000-0000-0000-00000000000a', 'Uji Sitter', array['sitter'], 'Ani', '0812-0000-2222', null, 'Depok', 'Beji', null, 'bukan tautan', null, 'v1');

-- Helpers
select is(private.map_categories(array['grooming','vet']), array['vet','grooming'], 'vet first');
select is(private.map_categories(array['sitter','transport']), array['other'], 'no own map category -> other');
select is(private.listing_website('@uji.klinik'), 'https://www.instagram.com/uji.klinik', 'instagram name -> link');
select is(private.listing_website('javascript:alert(1)'), null, 'only https links');

-- Approval without consent: nothing public
select pg_temp.act('c4000000-0000-0000-0000-00000000000c');
select lives_ok($$select public.admin_update_merchant_application(pg_temp.app('Uji Klinik'), 'approved')$$, 'admin approves');
select is((select is_listed from public.admin_merchant_applications() where business_name = 'Uji Klinik'), false, 'not listed without consent');
reset role;
select is((select count(*) from public.merchants), 0::bigint, 'no merchant row without consent');

-- Consent rules
select pg_temp.act('b4000000-0000-0000-0000-00000000000b');
select throws_like($$select public.set_merchant_listing(pg_temp.app('Uji Klinik'), -6.23, 106.85, 'v')$$, 'Application not found%', 'only the applicant can consent');
select pg_temp.act('a4000000-0000-0000-0000-00000000000a');
select throws_like($$select public.set_merchant_listing(pg_temp.app('Uji Klinik'), -6.23, 106.85, ' ')$$, 'Consent required%', 'consent version required');
select throws_like($$select public.set_merchant_listing(pg_temp.app('Uji Klinik'), 0, 0, 'v')$$, 'Mark a location%', 'outside Indonesia rejected');
select throws_like($$select public.set_merchant_listing(pg_temp.app('Uji Klinik'), 'NaN', 106.8, 'v')$$, 'Mark a location%', 'NaN rejected');
select throws_ok($$update public.merchant_applications set listing_consented_at = now()$$, '42501', null, 'no direct update');

-- Consent after approval publishes at once
select lives_ok($$select public.set_merchant_listing(pg_temp.app('Uji Klinik'), -6.23, 106.85, 'listing-v1')$$, 'applicant consents');
select ok((select listing_consented_at is not null from public.merchant_applications where business_name = 'Uji Klinik'), 'applicant sees own consent');
select throws_like($$select public.set_merchant_listing(pg_temp.app('Uji Klinik'), -6.3, 106.85, 'listing-v1')$$, 'Already listed%', 'owner cannot move a verified listing');
select pg_temp.act('b4000000-0000-0000-0000-00000000000b');
select results_eq($$select name, category, phone, website, address_text, city, round(latitude::numeric, 2), round(longitude::numeric, 2), is_demo from public.map_merchants()$$,
  $$values ('Uji Klinik'::text, 'vet'::text, '0812-0000-1111'::text, 'https://www.instagram.com/uji.klinik'::text, 'Jl. Uji 1'::text, 'Jakarta Selatan'::text, -6.23, 106.85, false)$$,
  'other users see the real merchant');
select is((select count(*) from public.map_merchants('grooming')), 1::bigint, 'found under its second category');
select is((select count(*) from public.map_merchants('hotel')), 0::bigint, 'not under other categories');
select ok(not (select m::text like '%Rahasia%' or m::text like '%rahasia%' from public.map_merchants() m), 'contact name and email stay private');
select throws_like($$select public.remove_my_merchant((select id from public.map_merchants() limit 1))$$, 'Business not found%', 'others cannot remove it');
select throws_ok($$insert into public.merchants(owner_id, name, category, location, verification_status) values (auth.uid(), 'Palsu', 'vet', null, 'verified')$$, '42501', null, 'cannot self-publish');

-- Admin hides and restores; owner's edits survive
select pg_temp.act('a4000000-0000-0000-0000-00000000000a');
update public.merchants set phone = '021-555-0101';
select pg_temp.act('c4000000-0000-0000-0000-00000000000c');
select ok((select is_listed and round(listing_latitude::numeric, 2) = -6.23 from public.admin_merchant_applications('approved')), 'inbox shows listing and position');
select public.admin_update_merchant_application(pg_temp.app('Uji Klinik'), 'rejected');
select is((select count(*) from public.map_merchants()), 0::bigint, 'hidden when no longer approved');
select public.admin_update_merchant_application(pg_temp.app('Uji Klinik'), 'approved');
select is((select phone from public.map_merchants()), '021-555-0101', 'restored with the owner''s edits');

-- Consent first, approval later
select pg_temp.act('a4000000-0000-0000-0000-00000000000a');
select public.set_merchant_listing(pg_temp.app('Uji Sitter'), -6.37, 106.82, 'listing-v1');
select is((select count(*) from public.map_merchants()), 1::bigint, 'consent alone does not publish');
select pg_temp.act('c4000000-0000-0000-0000-00000000000c');
select public.admin_update_merchant_application(pg_temp.app('Uji Sitter'), 'approved');
select results_eq($$select name, website, address_text from public.map_merchants('other')$$,
  $$values ('Uji Sitter'::text, null::text, 'Beji'::text)$$, 'approval publishes; area shown when no address was given');

select is((select name from public.map_merchants('sitter')), 'Uji Sitter', 'found under its own form category too');
select is((select count(*) from public.map_merchants('transport')), 0::bigint, 'not under transport');

-- Removal by the owner
select pg_temp.act('a4000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.remove_my_merchant((select id from public.merchants where name = 'Uji Sitter'))$$, 'owner removes a listing');
reset role;
select is((select listing_consented_at from public.merchant_applications where business_name = 'Uji Sitter'), null, 'publication consent withdrawn');
select private.admin_set_application_status(pg_temp.app('Uji Sitter'), 'contacted');
select private.admin_set_application_status(pg_temp.app('Uji Sitter'), 'approved');
select is((select count(*) from public.merchants where name = 'Uji Sitter'), 0::bigint, 'approval alone does not bring it back');
select is((select count(*) from private.consent_log where purpose = 'merchant_listing' and granted), 2::bigint, 'consents logged');
select is((select count(*) from private.consent_log where purpose = 'merchant_listing' and not granted), 1::bigint, 'withdrawal logged');

-- 12-month purge keeps the listing; withdrawal deletes it
savepoint s;
update public.merchant_applications set updated_at = now() - interval '13 months' where business_name = 'Uji Klinik';
select private.purge_merchant_applications();
select is((select count(*) from public.merchants where name = 'Uji Klinik' and application_id is null and verification_status = 'verified'), 1::bigint, 'purging the form keeps the listing');
select pg_temp.act('a4000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.remove_my_merchant((select id from public.merchants where name = 'Uji Klinik'))$$, 'owner can still remove it');
reset role;
rollback to s;
select pg_temp.act('a4000000-0000-0000-0000-00000000000a');
select public.withdraw_merchant_application(pg_temp.app('Uji Klinik'));
reset role;
select is((select count(*) from public.merchants), 0::bigint, 'withdrawing the application removes the listing');

select * from finish();
rollback;
