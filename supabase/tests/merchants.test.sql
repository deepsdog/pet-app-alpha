-- pgTAP tests for migration 006 (merchants, promos, bookings, premium). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- Demo merchants (migration 012) are removed inside this rolled-back transaction.
delete from public.merchants where is_demo;
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.act_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', true); perform set_config('role', 'anon', true); end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- M = merchant owner, U = pet owner (customer), X = another user.
insert into auth.users(id, email) values
  ('10000000-0000-0000-0000-00000000000a', 'm@example.test'), ('20000000-0000-0000-0000-00000000000b', 'u@example.test'),
  ('30000000-0000-0000-0000-00000000000c', 'x@example.test');
insert into public.profiles(id, display_name) values
  ('10000000-0000-0000-0000-00000000000a', 'Merchant Owner'), ('20000000-0000-0000-0000-00000000000b', 'Customer'),
  ('30000000-0000-0000-0000-00000000000c', 'Other')
  on conflict (id) do update set display_name = excluded.display_name;

-- 1. Registration and protected fields
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.register_merchant('Klinik Hewan Sehat', 'vet', -6.2000, 106.8200, 'Vet 24 jam', '+62 21 555 0101', 'https://klinik.example', 'Jl. Contoh 1', 'Jakarta')$$, 'owner registers a business');
select is((select verification_status from public.merchants), 'pending', 'new business starts pending');
select throws_ok($$update public.merchants set verification_status = 'verified'$$, '42501', null, 'owner cannot self-verify');
select throws_ok($$update public.merchants set featured_until = now() + interval '30 days'$$, '42501', null, 'owner cannot buy featuring without payment');
select lives_ok($$update public.merchants set description = 'Vet & grooming'$$, 'owner edits description');
select throws_ok($$insert into public.merchants(owner_id, name, category, location) values (auth.uid(), 'X', 'vet', private.point(0,0))$$, '42501', null, 'direct insert denied');
select throws_ok($$select public.register_merchant('Bad site', 'vet', -6.2, 106.82, null, null, 'http://insecure.example')$$, '23514', null, 'non-HTTPS website rejected');
select throws_like($$select public.create_promo((select id from public.merchants limit 1), 'Diskon 10%', null, 3, 7)$$, 'Only verified businesses%', 'unverified business cannot promote');
reset role;

-- 2. Visibility: only verified merchants are listed
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.nearby_merchants(-6.2088, 106.8456, 10)), 0::bigint, 'pending business not listed');
select is((select count(*) from public.merchants), 0::bigint, 'customer cannot read merchant table directly');
reset role;
select private.admin_set_merchant_status((select id from public.merchants limit 1), 'verified');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is((select name from public.nearby_merchants(-6.2088, 106.8456, 10)), 'Klinik Hewan Sehat', 'verified business listed');
select is((select is_featured from public.nearby_merchants(-6.2088, 106.8456, 10)), true, 'new business starts with the free Pro months (034)');
select throws_like($$select * from public.nearby_merchants(-6.2, 106.8, 51)$$, 'Invalid search%', 'merchant radius limited to 50 km');
reset role;
select private.admin_feature_merchant((select id from public.merchants limit 1), 30);
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is((select is_featured from public.nearby_merchants(-6.2088, 106.8456, 10)), true, 'featured flag exposed for "Sponsored" label');
reset role;

-- 3. Promos require explicit consent AND a shared area
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.create_promo((select id from public.merchants limit 1), 'Vaksin diskon 10%', 'Desember', 5, 14)$$, 'verified business creates promo');
select throws_like($$select public.create_promo((select id from public.merchants limit 1), 'Too far', null, 50, 7)$$, 'Radius too large%', 'promo radius capped');
reset role;
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select public.publish_discovery(-6.2088, 106.8456);
select is((select count(*) from public.promos_for_me()), 0::bigint, 'no promos without consent (default off)');
select public.set_promo_consent(true);
select is((select count(*) from public.promos_for_me()), 1::bigint, 'promo shown after opt-in');
select public.set_promo_consent(false);
select is((select count(*) from public.promos_for_me()), 0::bigint, 'withdrawal stops promos immediately');
reset role;
select is((select count(*) from private.consent_log where user_id = '20000000-0000-0000-0000-00000000000b'), 2::bigint, 'every consent change is logged');
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.marketing_consents), 0::bigint, 'merchant cannot see who consented');
reset role;

-- 4. Bookings and commission
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select lives_ok($$select public.request_booking((select id from public.nearby_merchants(-6.2088, 106.8456, 10) limit 1), 'Vaksin rabies', now() + interval '2 days', 'Anjing 3 th')$$, 'customer requests booking');
select throws_like($$select public.request_booking((select id from public.nearby_merchants(-6.2088, 106.8456, 10) limit 1), 'Past', now() - interval '1 day')$$, 'Choose a time%', 'past slot rejected');
select throws_ok($$update public.bookings set payment_status = 'paid'$$, '42501', null, 'customer cannot mark booking paid');
select is((select status from public.bookings), 'requested', 'customer sees own booking');
reset role;
select pg_temp.act('30000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.bookings), 0::bigint, 'third party cannot see bookings');
select throws_like($$select public.respond_booking((select id from public.bookings limit 1), true, 150000)$$, 'Booking not found%', 'non-owner cannot confirm');
reset role;
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is((select service from public.bookings), 'Vaksin rabies', 'merchant sees booking for own business');
select throws_like($$select public.respond_booking((select id from public.bookings limit 1), true, null)$$, 'Price required%', 'confirmation needs a price');
select lives_ok($$select public.respond_booking((select id from public.bookings limit 1), true, 150000)$$, 'merchant confirms with price');
select is((select commission_idr from public.bookings), 0::bigint, 'no commission since the monthly plan (034)');
select is((select payment_status from public.bookings), 'unpaid', 'payment pending gateway integration');
select throws_like($$select public.request_booking((select id from public.merchants limit 1), 'Self', now() + interval '2 days')$$, 'Cannot book your own business%', 'owner cannot book own business');
reset role;
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select lives_ok($$select public.cancel_booking((select id from public.bookings limit 1))$$, 'customer cancels unpaid booking');
reset role;
update public.bookings set status = 'confirmed', payment_status = 'paid';
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select throws_like($$select public.cancel_booking((select id from public.bookings limit 1))$$, 'Cannot cancel%', 'paid booking needs the refund process');
reset role;

-- 5. Premium, campaigns, partners are server-managed
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is(public.is_premium(), false, 'not premium by default');
select throws_ok($$insert into public.subscriptions(user_id, plan, status, current_period_end) values (auth.uid(), 'premium', 'active', now() + interval '1 year')$$, '42501', null, 'user cannot grant self premium');
select throws_ok($$insert into public.sponsored_campaigns(sponsor_name, kind, title, starts_at, ends_at, active) values ('X', 'contest', 'Fake', now(), now() + interval '1 day', true)$$, '42501', null, 'user cannot create sponsored campaigns');
reset role;
insert into public.subscriptions(user_id, plan, status, current_period_end) values ('20000000-0000-0000-0000-00000000000b', 'premium', 'active', now() + interval '30 days');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is(public.is_premium(), true, 'premium after server-side grant');
reset role;
select pg_temp.act_anon();
select throws_ok($$select * from public.nearby_merchants(-6.2, 106.8, 5)$$, '42501', null, 'anon cannot list merchants');
reset role;

-- 6. Blocking hides the merchant owner's business
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select public.block_user('10000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.nearby_merchants(-6.2088, 106.8456, 10)), 0::bigint, 'blocked owner''s business hidden');
reset role;

select * from finish();
rollback;
