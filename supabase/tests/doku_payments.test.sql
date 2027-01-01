-- 049: Pro bills paid online through DOKU; only the service role records them.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.owner() returns void language sql as $$ select pg_temp.act('a6000000-0000-0000-0000-00000000000a') $$;
create function pg_temp.admin() returns void language sql as $$ select pg_temp.act('c6000000-0000-0000-0000-00000000000c') $$;
create function pg_temp.m() returns uuid language sql security definer as $$ select id from public.merchants where name = 'Uji DOKU' $$;
create function pg_temp.pay() returns uuid language sql security definer as $$
  select id from private.pro_payments where status in ('awaiting','reported') $$;
create function pg_temp.inv(i uuid) returns text language sql security definer as $$ select invoice from private.online_payments where id = i $$;
create function pg_temp.mode(v int) returns void language sql security definer as $$
  update private.settings set value = v where key = 'payments_mode' $$;
create function pg_temp.biz() returns jsonb language sql as $$ select public.my_merchant_plans() -> 'businesses' -> 0 $$;
create temp table o(k text primary key, id uuid);
grant all on o to authenticated, service_role;
grant execute on all functions in schema pg_temp to anon, authenticated, service_role;

insert into auth.users(id, email) values
  ('a6000000-0000-0000-0000-00000000000a', 'owner6@example.test'),
  ('b6000000-0000-0000-0000-00000000000b', 'user6@example.test'),
  ('c6000000-0000-0000-0000-00000000000c', 'admin6@example.test');
insert into public.profiles(id, display_name) values
  ('a6000000-0000-0000-0000-00000000000a', 'Pemilik'), ('b6000000-0000-0000-0000-00000000000b', 'Pengguna'),
  ('c6000000-0000-0000-0000-00000000000c', 'Pemeriksa')
  on conflict (id) do update set display_name = excluded.display_name;
insert into private.admins(user_id) values ('c6000000-0000-0000-0000-00000000000c');
select pg_temp.owner();
select public.register_merchant('Uji DOKU', 'grooming', -6.23, 106.85, null, '0812-0000-1111');
reset role;
select private.admin_set_merchant_status(pg_temp.m(), 'verified');
update private.merchant_plans set trial_ends_at = now() - interval '1 day';
update public.merchants set featured_until = now() - interval '1 day' where name = 'Uji DOKU';

-- Off
select is((select value from private.settings where key = 'payments_mode')::int, 0, 'off by default');
select pg_temp.owner();
select is((public.my_merchant_plans() ->> 'online')::boolean, false, 'not offered');
select throws_like($$select public.create_pro_payment(pg_temp.m(), 1)$$, 'Payment is not open yet%', 'no bill while nothing is open');
select pg_temp.admin();
select throws_like($$select public.start_online_payment(null)$$, 'Online payment is not active%', 'no test while off');

-- Nobody can record a payment from the app
select throws_ok($$select public.apply_online_payment('x','sandbox','SUCCESS',1)$$, '42501', null, 'app cannot record a payment');
select throws_ok($$select public.attach_online_checkout(gen_random_uuid(),'x',1)$$, '42501', null, 'app cannot attach a page');
select throws_ok($$select public.online_payment_details(gen_random_uuid())$$, '42501', null, 'app cannot read details');
select throws_ok($$select * from private.online_payments$$, '42501', null, 'no direct access');

-- Sandbox: administrator's test only, never a real bill
reset role; select pg_temp.mode(1);
insert into private.pro_account(bank_name, account_number, holder_name) values ('BCA', '1234567890', 'PT Uji');
select pg_temp.owner();
select is((public.my_merchant_plans() ->> 'online')::boolean, false, 'merchants never see the sandbox');
select public.create_pro_payment(pg_temp.m(), 1);
select throws_like($$select public.start_online_payment(pg_temp.pay())$$, 'Online payment is not active%', 'no sandbox page for a bill');
select throws_like($$select public.start_online_payment(null)$$, 'Administrators only%', 'test is for administrators');
select throws_like($$select * from public.my_pending_online_payments(null)$$, 'Administrators only%', 'so is its status');
select public.cancel_pro_payment(pg_temp.pay());
select pg_temp.admin();
insert into o values ('test', public.start_online_payment(null));
set local role service_role;
select is(public.online_payment_details((select id from o where k = 'test')) ->> 'environment', 'sandbox', 'sandbox payment');
select public.attach_online_checkout((select id from o where k = 'test'), 'https://sandbox.doku.com/c/1', 60);
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'test')), 'production', 'SUCCESS', 10000), 'wrong_environment', 'other environment refused');
select is(public.apply_online_payment('NOPE', 'sandbox', 'SUCCESS', 10000), 'unknown_order', 'unknown invoice');
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'test')), 'sandbox', 'FAILED', 10000), 'ignored', 'failed try changes nothing');
select pg_temp.admin();
select is((select count(*) from public.my_pending_online_payments(null)), 1::bigint, 'admin can ask again');
set local role service_role;
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'test')), 'sandbox', 'SUCCESS', 10000), 'applied', 'test paid');
select pg_temp.admin();
select is(public.admin_pro_overview() #>> '{last_test,status}', 'paid', 'admin sees the test result');
select is(jsonb_array_length(public.admin_pro_overview() -> 'payments'), 0, 'a test is not income');

-- Real money, administrator's own payment only
reset role; select pg_temp.mode(2);
select pg_temp.owner();
select is((public.my_merchant_plans() ->> 'online')::boolean, false, 'not offered to merchants yet');
select public.create_pro_payment(pg_temp.m(), 1);
select throws_like($$select public.start_online_payment(pg_temp.pay())$$, 'Online payment is not active%', 'merchant cannot open a real page yet');
select throws_like($$select public.start_online_payment(null)$$, 'Administrators only%', 'nor the test');
select public.cancel_pro_payment(pg_temp.pay());
select pg_temp.admin();
insert into o values ('real', public.start_online_payment(null));
set local role service_role;
select is(public.online_payment_details((select id from o where k = 'real')) ->> 'environment', 'production', 'administrator pays for real');
select is((public.online_payment_details((select id from o where k = 'real')) ->> 'amount_idr')::int, 10000, 'Rp10,000');
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'real')), 'sandbox', 'SUCCESS', 10000), 'wrong_environment', 'sandbox message cannot confirm it');
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'real')), 'production', 'SUCCESS', 10000), 'applied', 'recorded');

-- Open to merchants
reset role; delete from private.pro_account; select pg_temp.mode(3);
select pg_temp.owner();
select is((public.my_merchant_plans() ->> 'online')::boolean, true, 'offered when live');
select lives_ok($$select public.create_pro_payment(pg_temp.m(), 3)$$, 'bill without a bank account');
create temp table bill as select pg_temp.pay() as id;
grant select on bill to authenticated, service_role;
select pg_temp.act('b6000000-0000-0000-0000-00000000000b');
select throws_like($$select public.start_online_payment((select id from bill))$$, 'Bill not found%', 'others cannot open my bill');
select is((select count(*) from public.my_pending_online_payments((select id from bill))), 0::bigint, 'nor see it');
select pg_temp.owner();
insert into o values ('a', public.start_online_payment((select id from bill)));
select matches(pg_temp.inv((select id from o where k = 'a')), '^KMP[0-9A-F]{7}D[0-9A-F]{6}$', 'letters and digits only, under 30');
set local role service_role;
select public.attach_online_checkout((select id from o where k = 'a'), 'https://doku.com/c/a', 60);
select pg_temp.owner();
select is(public.start_online_payment((select id from bill)), (select id from o where k = 'a'), 'open page is used again');
select is((pg_temp.biz() #>> '{payment,online_pending}')::boolean, true, 'owner sees it is pending');
select is((select count(*) from public.my_pending_online_payments((select id from bill))), 1::bigint, 'owner can ask again');
reset role; update private.online_payments set expires_at = now() where id = (select id from o where k = 'a');
select pg_temp.owner();
insert into o values ('b', public.start_online_payment((select id from bill)));
select isnt((select id from o where k = 'b'), (select id from o where k = 'a'), 'new page after expiry');
set local role service_role;
select public.attach_online_checkout((select id from o where k = 'b'), 'https://doku.com/c/b', 60);
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'b')), 'production', 'SUCCESS', 597000), 'applied', 'paid');
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'b')), 'production', 'SUCCESS', 597000), 'duplicate', 'counted once');
select pg_temp.owner();
select is(pg_temp.biz() ->> 'plan', 'pro', 'Pro at once');
select is((pg_temp.biz() ->> 'until')::timestamptz, now() + interval '3 months', 'three months, once');
set local role service_role;
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'a')), 'production', 'SUCCESS', 597000), 'review', 'second payment goes to the administrator');
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'b')), 'production', 'REFUNDED', 597000), 'review', 'refund goes to the administrator');
select pg_temp.owner();
select is((pg_temp.biz() ->> 'until')::timestamptz, now() + interval '3 months', 'neither changed the plan');
select pg_temp.admin();
select is(jsonb_array_length(public.admin_pro_overview() -> 'online_review'), 2, 'administrator sees both');

-- Wrong amount; paid after cancelling
select pg_temp.owner();
select public.create_pro_payment(pg_temp.m(), 1);
reset role; update bill set id = pg_temp.pay();
select pg_temp.owner();
insert into o values ('c', public.start_online_payment((select id from bill)));
set local role service_role;
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'c')), 'production', 'SUCCESS', 1000), 'review', 'wrong amount is not accepted');
select pg_temp.owner();
insert into o values ('d', public.start_online_payment((select id from bill)));
select public.cancel_pro_payment((select id from bill));
set local role service_role;
select is(public.apply_online_payment(pg_temp.inv((select id from o where k = 'd')), 'production', 'SUCCESS', 199000), 'applied', 'paid after cancelling still counts');
select pg_temp.owner();
select is((pg_temp.biz() ->> 'until')::timestamptz, now() + interval '4 months', 'one more month');

select * from finish();
rollback;
