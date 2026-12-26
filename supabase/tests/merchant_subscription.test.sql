-- 034: free months, Pro plan paid by bank transfer, features tied to the plan.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.m(n text) returns uuid language sql security definer as $$ select id from public.merchants where name = n $$;
create function pg_temp.pay() returns uuid language sql security definer as $$
  select id from private.pro_payments where status in ('awaiting','reported') $$;
create function pg_temp.biz() returns jsonb language sql as $$ select public.my_merchant_plans() -> 'businesses' -> 0 $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email) values
  ('a5000000-0000-0000-0000-00000000000a', 'owner@example.test'),
  ('b5000000-0000-0000-0000-00000000000b', 'user@example.test'),
  ('c5000000-0000-0000-0000-00000000000c', 'admin@example.test');
insert into public.profiles(id, display_name) values
  ('a5000000-0000-0000-0000-00000000000a', 'Pemilik'), ('b5000000-0000-0000-0000-00000000000b', 'Pengguna'),
  ('c5000000-0000-0000-0000-00000000000c', 'Pemeriksa')
  on conflict (id) do update set display_name = excluded.display_name;
insert into private.admins(user_id) values ('c5000000-0000-0000-0000-00000000000c');

-- Trial
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select public.register_merchant('Uji Grooming', 'grooming', -6.23, 106.85, null, '0812-0000-1111');
select is(jsonb_array_length(public.my_merchant_plans() -> 'businesses'), 0, 'no plan before verification');
reset role;
select private.admin_set_merchant_status(pg_temp.m('Uji Grooming'), 'verified');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select is(pg_temp.biz() ->> 'plan', 'trial', 'verified business starts the free months');
select is((pg_temp.biz() ->> 'until')::timestamptz, now() + interval '3 months', 'three months');
select is((public.my_merchant_plans() ->> 'price_idr')::int, 199000, 'price');
select lives_ok($$select public.create_promo(pg_temp.m('Uji Grooming'), 'Diskon mandi', null, 3, 30)$$, 'promo during trial');
select throws_like($$select public.create_pro_payment(pg_temp.m('Uji Grooming'), 1)$$, 'Payment is not open yet%', 'no bill without Kumpaw''s account');
select throws_like($$select public.admin_set_pro_account('BCA', '1234567890', 'X Y')$$, 'Administrators only%', 'owner cannot set the account');
select throws_like($$select public.admin_pro_overview()$$, 'Administrators only%', 'owner cannot read the overview');
select throws_like($$select public.admin_review_pro_payment(gen_random_uuid(), true)$$, 'Administrators only%', 'owner cannot confirm');
select throws_ok($$select * from private.pro_payments$$, '42501', null, 'no direct access');

-- Trial over -> Dasar
reset role;
update private.merchant_plans set trial_ends_at = now() - interval '1 day';
update public.merchants set featured_until = now() - interval '1 day' where name = 'Uji Grooming';
select pg_temp.act('b5000000-0000-0000-0000-00000000000b');
select is((select is_featured from public.map_merchants()), false, 'still on the map, not featured');
select throws_like($$select public.request_booking(pg_temp.m('Uji Grooming'), 'Mandi', now() + interval '2 days')$$, 'This business does not take%', 'no booking on Dasar');
select public.set_promo_consent(true);
select public.publish_discovery(-6.23, 106.85);
select is((select count(*) from public.promos_for_me()), 0::bigint, 'running promo is hidden on Dasar');
select throws_like($$select public.create_pro_payment(pg_temp.m('Uji Grooming'), 1)$$, 'Business not found%', 'only the owner can order');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select is(pg_temp.biz() ->> 'plan', 'basic', 'owner sees Dasar');
select throws_like($$select public.create_promo(pg_temp.m('Uji Grooming'), 'Diskon', null, 3, 7)$$, 'Promos are not available%', 'no new promo on Dasar');

-- Pay by transfer
select pg_temp.act('c5000000-0000-0000-0000-00000000000c');
select throws_like($$select public.admin_set_pro_account('BCA', '12ab', 'X Y')$$, 'Complete the bank%', 'account number checked');
select lives_ok($$select public.admin_set_pro_account('BCA', '123-456 7890', 'PT Uji')$$, 'admin enters the account');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select is(public.my_merchant_plans() #>> '{account,account_number}', '1234567890', 'owner sees where to transfer');
select throws_like($$select public.create_pro_payment(pg_temp.m('Uji Grooming'), 2)$$, 'Invalid period%', 'only offered periods');
select lives_ok($$select public.create_pro_payment(pg_temp.m('Uji Grooming'), 3)$$, 'bill for three months');
select is((pg_temp.biz() #>> '{payment,amount_idr}')::int, 597000, 'amount from the server price');
select matches(pg_temp.biz() #>> '{payment,reference}', '^KMP[0-9A-F]{7}$', 'transfer reference');
select throws_like($$select public.create_pro_payment(pg_temp.m('Uji Grooming'), 1)$$, 'Finish or cancel%', 'one open bill');
select throws_like($$select public.report_pro_payment(pg_temp.pay(), ' ')$$, 'Enter the sender%', 'sender required');
select pg_temp.act('b5000000-0000-0000-0000-00000000000b');
select throws_like($$select public.report_pro_payment(pg_temp.pay(), 'Orang Lain')$$, 'Bill not found%', 'others cannot report');
select throws_like($$select public.cancel_pro_payment(pg_temp.pay())$$, 'Bill not found%', 'others cannot cancel');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.report_pro_payment(pg_temp.pay(), 'Ani')$$, 'owner reports the transfer');
select is(pg_temp.biz() ->> 'plan', 'basic', 'reporting alone unlocks nothing');
select throws_like($$select public.cancel_pro_payment(pg_temp.pay())$$, 'Bill not found%', 'reported bill cannot be cancelled');
select pg_temp.act('c5000000-0000-0000-0000-00000000000c');
select is(public.admin_pro_overview() #>> '{payments,0,sender_name}', 'Ani', 'admin sees the report');
select lives_ok($$select public.admin_review_pro_payment(pg_temp.pay(), false, 'Belum masuk')$$, 'not received');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select is(pg_temp.biz() #>> '{payment,note}', 'Belum masuk', 'owner sees why');
select public.report_pro_payment(pg_temp.pay(), 'Ani');
select pg_temp.act('c5000000-0000-0000-0000-00000000000c');
create temp table bill as select pg_temp.pay() as id;
select lives_ok($$select public.admin_review_pro_payment((select id from bill), true)$$, 'received');
select throws_like($$select public.admin_review_pro_payment((select id from bill), true)$$, 'Bill not found or already%', 'cannot be counted twice');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select is(pg_temp.biz() ->> 'plan', 'pro', 'Pro after confirmation');
select is((pg_temp.biz() ->> 'until')::timestamptz, now() + interval '3 months', 'three paid months from today');
select is(pg_temp.biz() -> 'payment', 'null'::jsonb, 'bill closed');

-- Pro features
select pg_temp.act('b5000000-0000-0000-0000-00000000000b');
select is((select is_featured from public.map_merchants()), true, 'shown first with a label');
select is((select count(*) from public.promos_for_me()), 1::bigint, 'promo shown');
select lives_ok($$select public.request_booking(pg_temp.m('Uji Grooming'), 'Mandi', now() + interval '2 days', 'Kucing')$$, 'booking on Pro');
select is((select merchant_name from public.my_bookings()), 'Uji Grooming', 'customer sees the business name');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select results_eq($$select customer_name, note from public.my_bookings()$$, $$values ('Pengguna'::text, 'Kucing'::text)$$, 'owner sees who and what');
select lives_ok($$select public.end_promo((select id from public.merchant_promos))$$, 'owner ends the promo');
select pg_temp.act('c5000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.my_bookings()), 0::bigint, 'others see no bookings');
select throws_like($$select public.end_promo(gen_random_uuid())$$, 'Promo not found%', 'only own promos');

-- Renewal adds to the remaining time; remove + register keeps the plan
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select public.create_pro_payment(pg_temp.m('Uji Grooming'), 1);
select pg_temp.act('c5000000-0000-0000-0000-00000000000c');
select public.admin_review_pro_payment(pg_temp.pay(), true);
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select is((pg_temp.biz() ->> 'until')::timestamptz, now() + interval '4 months', 'renewal extends');
select public.remove_my_merchant(pg_temp.m('Uji Grooming'));
select public.register_merchant('uji grooming ', 'grooming', -6.23, 106.85);
reset role;
select private.admin_set_merchant_status(pg_temp.m('uji grooming'), 'verified');
select pg_temp.act('a5000000-0000-0000-0000-00000000000a');
select results_eq($$select pg_temp.biz() ->> 'plan', (pg_temp.biz() ->> 'until')::timestamptz$$,
  $$values ('pro'::text, now() + interval '4 months')$$, 'no second trial, paid time kept');
reset role;
delete from public.profiles where id = 'a5000000-0000-0000-0000-00000000000a';
select is((select count(*) from private.pro_payments where status = 'confirmed'), 2::bigint, 'payment records survive account deletion');
select * from finish();
rollback;
