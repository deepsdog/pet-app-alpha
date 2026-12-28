-- 041: Premium bought in the app stores.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.apply(u text, ref text, until interval, account text default null, prov text default 'play_store') returns text
  language sql as $$ select public.admin_apply_subscription((u || '1000000-0000-0000-0000-000000000041')::uuid, prov, ref,
    'kumpaw_premium_monthly', now() + until, true, false, (account || '1000000-0000-0000-0000-000000000041')::uuid) $$;
grant execute on all functions in schema pg_temp to anon, authenticated, service_role;
insert into auth.users(id, email) values
  ('a1000000-0000-0000-0000-000000000041', 'pa@example.test'), ('b1000000-0000-0000-0000-000000000041', 'pb@example.test');
insert into public.profiles(id, display_name) values
  ('a1000000-0000-0000-0000-000000000041', 'Ana'), ('b1000000-0000-0000-0000-000000000041', 'Budi')
  on conflict (id) do nothing;

select pg_temp.act('a1000000-0000-0000-0000-000000000041');
select is(public.my_premium() - 'until',
  '{"premium":false,"provider":null,"product_id":null,"auto_renew":false,"sales_android":false,"sales_ios":false,"price_month_idr":29000,"price_year_idr":290000,"intro_month_idr":9000,"intro_months":3,"intro_year_idr":230000,"refresh":false}'::jsonb,
  'sales are off and prices are set');
select throws_ok($$select pg_temp.apply('a', 'tok-1', '30 days')$$, '42501', null, 'users cannot grant Premium');
select throws_ok($$select public.admin_subscription_ref('a1000000-0000-0000-0000-000000000041')$$, '42501', null, 'nor read references');
select throws_ok($$insert into public.subscriptions(user_id, plan, status, current_period_end)
  values ('a1000000-0000-0000-0000-000000000041', 'premium', 'active', now() + interval '1 day')$$, '42501', null, 'nor write the table');
reset role;
set local role anon;
select throws_ok($$select public.my_premium()$$, '42501', null, 'not for visitors');
reset role;

set local role service_role;
select is(pg_temp.apply('a', 'tok-1', '30 days', 'a'), 'applied', 'the server applies the store answer');
select is(pg_temp.apply('b', 'tok-1', '30 days'), 'linked_elsewhere', 'the same purchase cannot serve two accounts');
select is(pg_temp.apply('b', 'tok-2', '30 days', 'a'), 'linked_elsewhere', 'bought from another Kumpaw account');
select is(pg_temp.apply('b', 'tok-3', '30 days', 'c'), 'applied', 'bought from an account that no longer exists');
select is(public.admin_subscription_ref('a1000000-0000-0000-0000-000000000041'),
  '{"provider":"play_store","reference":"tok-1"}'::jsonb, 'reference for a new check');
select is(pg_temp.apply('a', 'tok-9', '5 days', 'a', 'app_store'), 'kept_other', 'a shorter one does not replace the running one');
reset role;

select pg_temp.act('a1000000-0000-0000-0000-000000000041');
select ok(public.is_premium(), 'Premium is active');
select is((public.my_premium() ->> 'refresh')::boolean, false, 'just checked');
reset role;
update public.subscriptions set checked_at = now() - interval '25 hours';
select pg_temp.act('a1000000-0000-0000-0000-000000000041');
select is((public.my_premium() ->> 'refresh')::boolean, true, 'checked again after a day');
reset role;

set local role service_role;
select is(pg_temp.apply('a', 'tok-1', '-1 minute', 'a'), 'applied', 'refunded or ended');
reset role;
select pg_temp.act('a1000000-0000-0000-0000-000000000041');
select ok(not public.is_premium(), 'Premium ends');
select is(public.my_premium() ->> 'until', null, 'no end date without Premium');
reset role;
update public.subscriptions set current_period_end = now() - interval '1 day', status = 'expired' where provider_ref = 'tok-3';
set local role service_role;
select is(pg_temp.apply('a', 'tok-3', '30 days'), 'linked_elsewhere', 'an ended one needs proof that this account bought it again');
select is(pg_temp.apply('a', 'tok-3', '30 days', 'a'), 'applied', 'bought again from this account');
reset role;
select is((select count(*)::int from public.subscriptions where provider_ref = 'tok-3'), 1, 'one owner per purchase');
update public.subscriptions set provider = null, provider_ref = null, current_period_end = now() + interval '30 days';
select pg_temp.act('a1000000-0000-0000-0000-000000000041');
select is((public.my_premium() ->> 'refresh')::boolean, false, 'Premium given by an administrator is not checked');
select * from finish();
rollback;
