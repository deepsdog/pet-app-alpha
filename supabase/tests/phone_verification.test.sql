-- 026: phone verification permits, limits, privacy. Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(31);
insert into auth.users(id, email, email_confirmed_at) values
  ('26000000-0000-0000-0000-000000000001', 'p1@example.test', now()),
  ('26000000-0000-0000-0000-000000000002', 'p2@example.test', null),
  ('26000000-0000-0000-0000-000000000003', 'p3@example.test', now()),
  ('26000000-0000-0000-0000-000000000004', null, null);
insert into auth.identities(user_id, provider, provider_id, identity_data) values
  ('26000000-0000-0000-0000-000000000004', 'facebook', 'fb4', '{}');
update private.settings set value = 1 where key = 'phone_paid_codes_enabled'; -- off since 047
create function pg_temp.u(n int) returns uuid language sql as $$ select ('26000000-0000-0000-0000-00000000000' || n)::uuid $$;
create function pg_temp.permit(n int, p text) returns text language sql as $$ select public.phone_code_permit(pg_temp.u(n), p) $$;
create function pg_temp.login(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true) $$;

select ok(not has_function_privilege('authenticated', 'public.phone_code_permit(uuid, text)', 'execute'), 'clients cannot spend codes');
select ok(not has_function_privilege('anon', 'public.phone_code_permit(uuid, text)', 'execute'), 'anon cannot spend codes');
select ok(has_function_privilege('service_role', 'public.phone_code_permit(uuid, text)', 'execute'), 'the Edge Function can');
select ok(not has_function_privilege('anon', 'public.my_phone_status()', 'execute'), 'anon has no status');
select ok(not has_function_privilege('anon', 'public.remove_my_phone()', 'execute'), 'anon cannot remove');
select ok(not has_table_privilege('authenticated', 'private.phone_code_sends', 'select'), 'send log is private');

select is((select value from private.settings where key = 'phone_verification_enabled'), 0::numeric, 'off by default');
select matches(pg_temp.permit(1, '6281234567890'), 'belum tersedia', 'off: refused');
update private.settings set value = 2 where key = 'phone_verification_enabled';
insert into private.admins(user_id) values (pg_temp.u(3));
select matches(pg_temp.permit(1, '6281234567890'), 'belum tersedia', 'test mode: ordinary account refused');
select is(private.phone_verification_on(pg_temp.u(3)), true, 'test mode: admin allowed');
select is(private.phone_verification_on(pg_temp.u(1)), false, 'test mode: hidden for others');
update private.settings set value = 1 where key = 'phone_verification_enabled';

select matches(pg_temp.permit(1, '14155550100'), 'nomor HP Indonesia', 'foreign number refused');
select matches(pg_temp.permit(1, '622112345678'), 'nomor HP Indonesia', 'landline refused');
select matches(pg_temp.permit(1, null), 'nomor HP Indonesia', 'missing number refused');
select matches(pg_temp.permit(2, '6281234567890'), 'memenuhi syarat', 'unconfirmed email refused');
select matches(pg_temp.permit(9, '6281234567890'), 'memenuhi syarat', 'unknown account (phone sign-up) refused');
select is(pg_temp.permit(4, '6281200000004'), 'ok', 'Facebook login without email allowed');
select is((select count(*)::int from private.phone_code_sends), 1, 'refusals are not counted');

select is((select string_agg(distinct pg_temp.permit(1, '628120000001' || g), ',') from generate_series(1, 5) g), 'ok', 'five codes per account');
select matches(pg_temp.permit(1, '6281200000099'), 'Batas kode', 'sixth refused');
update private.phone_code_sends set at = now() - interval '25 hours' where user_id = pg_temp.u(1);
select is(pg_temp.permit(1, '6281200000099'), 'ok', 'allowed again after 24 h');
update private.settings set value = 1 where key = 'max_phone_codes_per_number_per_day';
select matches(pg_temp.permit(3, '6281200000099'), 'Batas kode', 'limit per number spans accounts');
update private.settings set value = 2 where key = 'max_phone_codes_total_per_day';
select matches(pg_temp.permit(3, '6281200000055'), 'Batas kode', 'daily cost ceiling');
select ok(not exists (select 1 from private.phone_code_sends where phone_hash like '%62812%'), 'no raw number stored');

update auth.users set phone = '6281234567890', phone_confirmed_at = now() where id = pg_temp.u(1);
update auth.users set phone = '6281300000003' where id = pg_temp.u(3);
insert into auth.identities(user_id, provider, provider_id, identity_data) values (pg_temp.u(1), 'phone', pg_temp.u(1)::text, '{}');
select pg_temp.login(1);
set local role authenticated;
select results_eq('select available, masked from public.my_phone_status()', $$values (true, '+62812••••890')$$, 'own number is masked');
select pg_temp.login(3);
select results_eq('select available, masked from public.my_phone_status()', $$values (true, null::text)$$, 'unconfirmed number is not shown');
reset role;

update public.profiles set contact_discoverable = true where id = pg_temp.u(1);
set local role authenticated;
select is((select count(*)::int from public.find_contact(array[encode(sha256('6281234567890'), 'hex')])), 1, 'friend finds the verified number');
select pg_temp.login(1);
select lives_ok('select public.remove_my_phone()', 'own number can be removed');
select is((select masked from public.my_phone_status()), null, 'number is gone');
reset role;
select is((select count(*)::int from auth.identities where user_id = pg_temp.u(1) and provider = 'phone'), 0, 'phone identity removed');
select pg_temp.login(3);
set local role authenticated;
select is((select count(*)::int from public.find_contact(array[encode(sha256('6281234567890'), 'hex')])), 0, 'no longer found by number');
reset role;
select * from finish();
rollback;
