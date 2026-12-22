-- 0.5.10 map privacy (migration 013): k-anonymity for the stranger group
-- and anti-teleport for shared positions. Reproduces the QA finding of
-- 2026-12-10 (a fake location could confirm where one specific user is).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- R = victim at home; S = stalker; N1, N2, N3 = neighbours.
insert into auth.users(id, email) values
  ('a1000000-0000-0000-0000-000000000001', 'r@example.test'),
  ('b2000000-0000-0000-0000-000000000002', 's@example.test'),
  ('c3000000-0000-0000-0000-000000000003', 'n1@example.test'),
  ('c3000000-0000-0000-0000-000000000004', 'n2@example.test'),
  ('c3000000-0000-0000-0000-000000000005', 'n3@example.test');
insert into public.profiles(id, display_name) values
  ('a1000000-0000-0000-0000-000000000001', 'Rina'), ('b2000000-0000-0000-0000-000000000002', 'Stalker'),
  ('c3000000-0000-0000-0000-000000000003', 'Nina'), ('c3000000-0000-0000-0000-000000000004', 'Nico'),
  ('c3000000-0000-0000-0000-000000000005', 'Nadia')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(owner_id, name, species) values
  ('a1000000-0000-0000-0000-000000000001', 'Mochi', 'Cat'), ('b2000000-0000-0000-0000-000000000002', 'X', 'Dog'),
  ('c3000000-0000-0000-0000-000000000003', 'Bo', 'Dog'), ('c3000000-0000-0000-0000-000000000004', 'Kiki', 'Cat'),
  ('c3000000-0000-0000-0000-000000000005', 'Ollie', 'Dog');

select ok(not has_table_privilege('authenticated', 'private.publish_trail', 'select'), 'publish trail not readable');
select ok(not has_function_privilege('authenticated', 'private.strangers_around(uuid,extensions.geography)', 'execute'), 'strangers_around not callable');
select is(private.setting('stranger_min_group'), 3::numeric, 'default k = 3');

select pg_temp.act('a1000000-0000-0000-0000-000000000001'); select public.publish_discovery(-6.2615, 106.7812);
reset role;

-- 1. The QA repro: a lone victim can no longer be pinpointed.
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select lives_ok($$select public.publish_discovery(-6.2620, 106.7812)$$, 'stalker shares ~55 m from the victim');
select is((select count(*) from public.nearby_group()), 0::bigint, 'one person nearby (< k) -> group is empty');
select is((select count(*) from public.nearby_group() where owner_name = 'Rina'), 0::bigint, 'victim name not revealed');
select throws_like($$select * from public.owner_profile('a1000000-0000-0000-0000-000000000001')$$, 'Profile not available%',
  'victim profile not viewable below k');
reset role;

-- 2. With enough people nearby, the group is shown as before.
select pg_temp.act('c3000000-0000-0000-0000-000000000003'); select public.publish_discovery(-6.2616, 106.7813); reset role;
select pg_temp.act('c3000000-0000-0000-0000-000000000004'); select public.publish_discovery(-6.2618, 106.7811); reset role;
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select is((select count(distinct owner_id) from public.nearby_group()), 3::bigint, '3 strangers nearby (= k) -> group shown');
select lives_ok($$select * from public.owner_profile('a1000000-0000-0000-0000-000000000001')$$, 'stranger profile viewable at k');
reset role;

-- 3. Anti-teleport: a jump > 5 km within 60 minutes is refused, also after hiding.
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select throws_like($$select public.publish_discovery(-6.1754, 106.8272)$$, 'Location moved too far%', 'jump of ~10 km refused');
select lives_ok($$select public.hide_discovery()$$, 'stalker hides');
select throws_like($$select public.publish_discovery(-6.1754, 106.8272)$$, 'Location moved too far%', 'hiding does not reset the trail');
select lives_ok($$select public.publish_discovery(-6.2700, 106.7812)$$, 'short move (~1 km) allowed');
reset role;
update private.publish_trail set at = now() - interval '61 minutes' where owner_id = 'b2000000-0000-0000-0000-000000000002';
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select lives_ok($$select public.publish_discovery(-6.1754, 106.8272)$$, 'long move allowed after the window');
reset role;
select is((select count(*) from private.publish_trail where owner_id = 'b2000000-0000-0000-0000-000000000002'), 1::bigint, 'one trail row per user');

-- 4. A refused jump does not use up the daily share quota.
select is((select count(*) from private.rate_events where user_id = 'b2000000-0000-0000-0000-000000000002' and action = 'publish'), 3::bigint,
  'only successful shares count towards max_publish_per_day');

-- 5. Own leftover merchant documents are listed for automatic removal.
insert into storage.objects(bucket_id, name, created_at) values
  ('merchant-docs', 'c3000000-0000-0000-0000-000000000003/old.jpg', now() - interval '2 days'),
  ('merchant-docs', 'c3000000-0000-0000-0000-000000000003/new.jpg', now()),
  ('merchant-docs', 'c3000000-0000-0000-0000-000000000004/other.jpg', now() - interval '2 days');
select pg_temp.act('c3000000-0000-0000-0000-000000000003');
select results_eq($$select * from public.my_orphan_merchant_documents()$$,
  $$values ('c3000000-0000-0000-0000-000000000003/old.jpg'::text)$$,
  'only own, unattached documents older than 24 h are listed');
reset role;
select ok(not has_function_privilege('anon', 'public.my_orphan_merchant_documents()', 'execute'), 'anon cannot list documents');

-- 6. Account deletion removes the trail.
delete from public.profiles where id = 'b2000000-0000-0000-0000-000000000002';
select is((select count(*) from private.publish_trail where owner_id = 'b2000000-0000-0000-0000-000000000002'), 0::bigint, 'trail removed with the profile');

select * from finish();
rollback;
