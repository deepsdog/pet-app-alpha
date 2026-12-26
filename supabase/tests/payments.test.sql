-- pgTAP tests for migration 025 (DOKU payments). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
delete from public.merchants where is_demo;
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
create temp table ids(k text primary key, v uuid);
grant all on ids to authenticated, service_role;
create function pg_temp.id(key text) returns uuid language sql as $$ select v from ids where k = key $$;
create function pg_temp.inv(key text) returns text language sql security definer as $$
  select invoice_number from public.payment_orders where id = (select v from pg_temp.ids where k = key) $$;

insert into auth.users(id, email) values
  ('10000000-0000-0000-0000-00000000000a', 'm@example.test'), ('20000000-0000-0000-0000-00000000000b', 'u@example.test'),
  ('30000000-0000-0000-0000-00000000000c', 'x@example.test');
insert into public.profiles(id, display_name) values
  ('10000000-0000-0000-0000-00000000000a', 'Merchant'), ('20000000-0000-0000-0000-00000000000b', 'Customer'),
  ('30000000-0000-0000-0000-00000000000c', 'Other')
  on conflict (id) do update set display_name = excluded.display_name;

select pg_temp.act('10000000-0000-0000-0000-00000000000a');
insert into ids select 'm', public.register_merchant('Klinik Sehat', 'vet', -6.2, 106.82);
reset role;
insert into public.bookings(id, user_id, merchant_id, service, slot_at, commission_rate, status, price_idr, payment_status)
select g, '20000000-0000-0000-0000-00000000000b', pg_temp.id('m'), 'Vaksin', now() + interval '2 days', 0.10, 'confirmed', 150000, 'unpaid'
  from unnest(array['b0000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000002']::uuid[]) g;

-- 1. Off by default
select is((select value from private.settings where key = 'payments_mode'), 0::numeric, 'payments are off after the migration');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is(public.payment_options(), '{"enabled": false}'::jsonb, 'app is told payments are off');
select throws_like($$select public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001')$$, '%belum aktif%', 'no order while off');
reset role;

-- 2. Sandbox: administrators only
update private.settings set value = 1 where key = 'payments_mode';
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is(public.payment_options() ->> 'enabled', 'false', 'sandbox hidden from normal users');
select throws_like($$select public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001')$$, '%belum aktif%', 'normal user cannot pay with sandbox money');
reset role;
insert into private.admins(user_id) values ('10000000-0000-0000-0000-00000000000a');
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is(public.payment_options() ->> 'sandbox', 'true', 'administrator sees sandbox');
select throws_like($$select public.create_payment_order('listing', pg_temp.id('m'))$$, '%terverifikasi%', 'unverified business cannot buy a listing');
reset role;
select private.admin_set_merchant_status(pg_temp.id('m'), 'verified');
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
insert into ids select 'sbx', public.create_payment_order('listing', pg_temp.id('m'));
select is((select environment from public.payment_orders where id = pg_temp.id('sbx')), 'sandbox', 'order marked sandbox');
reset role;

-- 3. Live
update private.settings set value = 2 where key = 'payments_mode';
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select throws_like($$select public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001')$$, '%belum menerima%', 'needs the business bank settlement ID');
reset role;
select private.admin_set_merchant_settlement(pg_temp.id('m'), 'SBS-0001-TEST');
select pg_temp.act('30000000-0000-0000-0000-00000000000c');
select throws_like($$select public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001')$$, '%tidak dapat dibayar%', 'cannot pay someone else''s booking');
select throws_like($$select public.create_payment_order('listing', pg_temp.id('m'))$$, '%terverifikasi%', 'cannot buy a listing for someone else''s business');
select throws_like($$select public.create_payment_order('premium', pg_temp.id('m'))$$, '%tidak valid%', 'premium is not sold through the gateway');
reset role;
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is(jsonb_array_length(public.payment_options() -> 'payable_bookings'), 2, 'payable bookings listed');
reset role;
select private.admin_set_merchant_status(pg_temp.id('m'), 'suspended');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select throws_like($$select public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001')$$, '%tidak tersedia%', 'suspended business cannot be paid');
select is(jsonb_array_length(public.payment_options() -> 'payable_bookings'), 0, 'suspended business not offered');
reset role;
select private.admin_set_merchant_status(pg_temp.id('m'), 'verified');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
insert into ids select 'o1', public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001');
select is((select amount_idr from public.payment_orders where id = pg_temp.id('o1')), 150000::bigint, 'amount comes from the booking');
select throws_ok($$update public.payment_orders set status = 'paid'$$, '42501', null, 'payer cannot mark paid');
select throws_ok($$insert into public.payment_orders(invoice_number, environment, kind, description, amount_idr) values ('X','production','booking','x',1000)$$, '42501', null, 'direct insert denied');
select throws_ok($$select public.apply_payment('r', 'i', 'production', 'SUCCESS', 1)$$, '42501', null, 'payer cannot call apply_payment');
select throws_ok($$select public.attach_payment_checkout(pg_temp.id('o1'), 'https://evil.example', now())$$, '42501', null, 'payer cannot attach a checkout page');
select throws_ok($$select public.payment_checkout_details(pg_temp.id('o1'))$$, '42501', null, 'settlement IDs hidden from users');
reset role;
select pg_temp.act('30000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.payment_orders), 0::bigint, 'others cannot see the order');
reset role;
set local role service_role;
select is(public.payment_checkout_details(pg_temp.id('o1')) ->> 'merchant_settlement_id', 'SBS-0001-TEST', 'service role gets the split target');
select public.attach_payment_checkout(pg_temp.id('o1'), 'https://sandbox.doku.com/x', now() + interval '1 hour');
reset role;
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is(public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001'), pg_temp.id('o1'), 'open checkout page is reused');
select is(jsonb_array_length(public.payment_options() -> 'pending_orders'), 1, 'pending order listed for a status check');
reset role;

-- 4. Results
select is(public.apply_payment('r1', pg_temp.inv('o1'), 'production', 'FAILED', 150000), 'ignored', 'failed attempt is not final');
select is(public.apply_payment('r2', pg_temp.inv('o1'), 'sandbox', 'SUCCESS', 150000), 'wrong_environment', 'sandbox result cannot pay a live order');
select is(public.apply_payment('r3', pg_temp.inv('o1'), 'production', 'SUCCESS', 1000), 'amount_mismatch', 'wrong amount refused');
select is((select payment_status from public.bookings where id = 'b0000000-0000-0000-0000-000000000001'), 'unpaid', 'booking still unpaid');
select is(public.apply_payment('r4', pg_temp.inv('o1'), 'production', 'SUCCESS', 150000), 'applied', 'correct payment applied');
select is((select payment_status || ':' || payment_provider from public.bookings where id = 'b0000000-0000-0000-0000-000000000001'), 'paid:doku', 'booking paid');
select is(public.apply_payment('r4', pg_temp.inv('o1'), 'production', 'SUCCESS', 150000), 'duplicate', 'same notification twice');
select is(public.apply_payment('r5', pg_temp.inv('o1'), 'production', 'SUCCESS', 150000), 'duplicate', 'second notification for a paid order');
select is(public.apply_payment('r6', 'NOPE', 'production', 'SUCCESS', 150000), 'unknown_order', 'unknown invoice');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select throws_like($$select public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000001')$$, '%tidak dapat dibayar%', 'paid booking cannot be paid again');

-- Paying after cancelling: recorded, flagged for a refund
insert into ids select 'o2', public.create_payment_order('booking', 'b0000000-0000-0000-0000-000000000002');
select lives_ok($$select public.cancel_booking('b0000000-0000-0000-0000-000000000002')$$, 'cancel while a checkout page is open');
reset role;
select is(public.apply_payment('r7', pg_temp.inv('o2'), 'production', 'SUCCESS', 150000), 'review', 'late payment goes to review');
select is((select review_reason from public.payment_orders where id = pg_temp.id('o2')), 'booking_not_payable', 'review reason stored');
select lives_ok($$select private.admin_mark_refunded(pg_temp.inv('o2'))$$, 'refund recorded');
select is((select status from public.payment_orders where id = pg_temp.id('o2')), 'refunded', 'order refunded');

-- Listing; the old sandbox order must not block or feature anything live
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
insert into ids select 'l1', public.create_payment_order('listing', pg_temp.id('m'));
select isnt(pg_temp.id('l1'), pg_temp.id('sbx'), 'sandbox order replaced by a live one');
reset role;
select is(public.apply_payment('r8', pg_temp.inv('l1'), 'production', 'SUCCESS', 199000), 'applied', 'listing paid');
select ok((select featured_until between now() + interval '29 days' and now() + interval '31 days' from public.merchants where id = pg_temp.id('m')), 'featured for 30 days');

-- 5. Records survive account deletion without the account link
delete from auth.users where id = '20000000-0000-0000-0000-00000000000b';
select is((select payer_id is null and booking_id is null and status = 'paid' from public.payment_orders where id = pg_temp.id('o1')), true, 'payment record kept, account link removed');

select * from finish();
rollback;
