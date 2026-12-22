-- Automated privacy/security tests for migrations 001-003 (pgTAP).
-- Run with the Supabase CLI against a local or dev database:  supabase test db
-- Everything runs inside one transaction and is rolled back: no data remains.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- Tests in this file check the 100 m rule with 1-2 strangers and repeated shares;
-- k-anonymity and the anti-teleport limit (013) are covered in map_privacy.test.sql.
update private.settings set value = 1 where key = 'stranger_min_group';
update private.settings set value = 100000 where key = 'max_jump_km';

-- Helpers: act as a signed-in user (Supabase reads request.jwt.claims).
create function pg_temp.act(uid uuid, anonymous boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', anonymous)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.act_anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('role', 'anon', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- Fixture users. Jakarta (Monas -6.1754,106.8272); A, E, F share one ~1 km cell.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('d0000000-0000-0000-0000-00000000000d', 'd@example.test'),
  ('e0000000-0000-0000-0000-00000000000e', 'e@example.test'),
  ('f0000000-0000-0000-0000-00000000000f', 'f@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Owner A'), ('b0000000-0000-0000-0000-00000000000b', 'Owner B'),
  ('c0000000-0000-0000-0000-00000000000c', 'Owner C'), ('d0000000-0000-0000-0000-00000000000d', 'Owner D'),
  ('e0000000-0000-0000-0000-00000000000e', 'Owner E'), ('f0000000-0000-0000-0000-00000000000f', 'Owner F')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(owner_id, name, species) values
  ('a0000000-0000-0000-0000-00000000000a', 'Milo', 'Dog'), ('b0000000-0000-0000-0000-00000000000b', 'Luna', 'Cat'),
  ('c0000000-0000-0000-0000-00000000000c', 'Coco', 'Rabbit'), ('d0000000-0000-0000-0000-00000000000d', 'Rex', 'Dog'),
  ('e0000000-0000-0000-0000-00000000000e', 'Kiki', 'Cat'), ('f0000000-0000-0000-0000-00000000000f', 'Bolt', 'Dog');
update private.settings set value = 1 where key = 'k_min_owners_per_cell';   -- k tested separately below

-- 1. Privileges -------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.nearby_pets(double precision,text)', 'execute'), 'anon cannot search');
select ok(not has_function_privilege('anon', 'public.publish_discovery(double precision,double precision)', 'execute'), 'anon cannot publish');
select ok(not has_function_privilege('anon', 'public.delete_my_account()', 'execute'), 'anon cannot delete accounts');
select ok(not has_schema_privilege('authenticated', 'private', 'usage'), 'private schema not exposed');
select ok(not has_table_privilege('authenticated', 'public.discovery_cells', 'select'), 'no direct read of discovery cells');
select ok(not has_table_privilege('authenticated', 'public.blocks', 'insert'), 'blocks written only via block_user');
select ok(not has_table_privilege('authenticated', 'public.blocks', 'update'), 'blocks cannot be rewritten');
select ok(not has_table_privilege('authenticated', 'public.location_preferences', 'update'), 'visibility changes only via RPC');
select ok(not has_table_privilege('authenticated', 'public.reports', 'insert'), 'reports written only via report_user');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','private') and p.prosecdef
    and not coalesce(p.proconfig @> array['search_path=""'], false)), 'every SECURITY DEFINER function pins search_path');

-- 2. Anonymous role and anonymous sign-in ----------------------------------
select pg_temp.act_anon();
select throws_ok($$select * from public.nearby_pets(5)$$, '42501', null, 'anon role: RPC denied');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a', true);
select throws_like($$select public.publish_discovery(-6.1754, 106.8272)$$, 'Authentication required%', 'anonymous sign-in: publish rejected');
select is((select count(*) from public.pets), 0::bigint, 'anonymous sign-in: no table rows visible');
reset role;

-- 3. Default invisible + reciprocity (D1) -----------------------------------
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_like($$select * from public.nearby_pets(5)$$, 'Share your approximate area first%', 'cannot search before sharing own area');
select is((select visible from public.my_discovery_status()), false, 'default status is invisible');
reset role;

-- 4. Coarse location only ---------------------------------------------------
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.publish_discovery(-6.17541, 106.82719);
select pg_temp.act('b0000000-0000-0000-0000-00000000000b'); select public.publish_discovery(-6.1758, 106.8275);  -- ~80 m from A
select results_eq($$select round(latitude::numeric, 5), round(longitude::numeric, 5) from public.nearby_pets(10) where pet_name = 'Milo'$$,
  $$values (-6.17575::numeric, 106.82775::numeric)$$, 'stranger rows carry only the viewer''s own approximate position (group)');
select is((select count(*) from public.nearby_group() where round(latitude::numeric, 4) = -6.1753), 0::bigint, 'the other owner''s position is never returned');
select is((select visible from public.my_discovery_status()), true, 'status shows visible after sharing');
select ok((select expires_at from public.my_discovery_status()) between now() + interval '23 hours' and now() + interval '25 hours', 'status shows expiry ~24 h');

-- 5. Search centre is server-side: a far-away user cannot scan Jakarta (D1)
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c'); select public.publish_discovery(-7.2575, 112.7521);  -- Surabaya
select is((select count(*) from public.nearby_pets(50)), 0::bigint, 'user in Surabaya sees nobody in Jakarta at 50 km');
reset role;

-- 6. Species filter and distance ordering (D3) -------------------------------
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.nearby_pets(10, 'Rabbit')), 0::bigint, 'species filter excludes other species');
select is((select count(*) from public.nearby_pets(10, 'Dog')), 1::bigint, 'species filter returns matching pets');
select throws_like($$select * from public.nearby_pets(10, 'Dragon')$$, 'Invalid search%', 'unknown species rejected');
select throws_like($$select * from public.nearby_pets(51)$$, 'Invalid search%', 'radius above 50 km rejected');
select throws_like($$select * from public.nearby_pets(0.5)$$, 'Invalid search%', 'radius below 1 km rejected');
reset role;
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select public.publish_discovery(-6.55, 106.80);   -- ~45 km south
insert into public.pets(owner_id, name, species) select auth.uid(), 'spam' || g, 'Dog' from generate_series(1, 9) g;
select throws_like($$insert into public.pets(owner_id, name, species) values (auth.uid(), 'one too many', 'Dog')$$,
  'Pet limit reached%', 'pet cap of 10 per owner enforced');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.nearby_pets(50) where owner_name = 'Owner D'), 0::bigint, 'owner ~45 km away not detected (strangers only within ~100 m)');
select is((select count(distinct owner_id) from public.nearby_pets(50)), 1::bigint, 'only the owner within ~100 m returned');
reset role;

-- 7. Validation (D8) --------------------------------------------------------
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_ok($$insert into public.pets(owner_id, name, species) values (auth.uid(), repeat('x', 1000000), 'Dog')$$, '23514', null, '1 MB pet name rejected');
select throws_ok($$insert into public.pets(owner_id, name, species) values (auth.uid(), 'x', 'anything-goes')$$, '23514', null, 'unknown species rejected at insert');
select throws_ok($$update public.profiles set display_name = E'bad\x01name' where id = auth.uid()$$, '23514', null, 'control characters rejected in display name');

-- 8. Cross-account isolation ------------------------------------------------
select is((select count(*) from public.pets where owner_id = 'a0000000-0000-0000-0000-00000000000a'), 0::bigint, 'cannot read other owners'' pets');
select is((select count(*) from public.profiles where id = 'a0000000-0000-0000-0000-00000000000a'), 0::bigint, 'cannot read other profiles');
select throws_ok($$insert into public.pets(owner_id, name, species) values ('a0000000-0000-0000-0000-00000000000a', 'x', 'Dog')$$, '42501', null, 'cannot create pets for others');
select throws_ok($$select * from public.discovery_cells$$, '42501', null, 'discovery cells not directly readable');
select throws_ok($$update public.location_preferences set visibility = 'approximate'$$, '42501', null, 'visibility not directly writable');

-- 9. Blocking both directions and no existence oracle (D15) ----------------
select lives_ok($$select public.block_user('a0000000-0000-0000-0000-00000000000a')$$, 'B blocks A');
select is((select count(*) from public.nearby_pets(50) where owner_name = 'Owner A'), 0::bigint, 'B no longer sees A');
select lives_ok($$select public.block_user('99999999-0000-0000-0000-000000000099')$$, 'unknown target: silent no-op (no oracle)');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.nearby_pets(50) where owner_name = 'Owner B'), 0::bigint, 'A no longer sees B (both directions)');
select lives_ok($$select public.report_user('d0000000-0000-0000-0000-00000000000d', 'spam listings')$$, 'report_user works');
reset role;
select is((select count(*) from public.reports where reporter = 'a0000000-0000-0000-0000-00000000000a'), 1::bigint, 'report stored with real reporter');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
delete from public.blocks where blocker = auth.uid();
reset role;

-- 10. Hide, sign-out semantics, expiry and retention (D5, D7) ---------------
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.hide_discovery();
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.nearby_pets(50) where owner_name = 'Owner A'), 0::bigint, 'hide takes effect immediately');
reset role;
update public.discovery_cells set expires_at = now() - interval '1 minute' where owner_id = 'd0000000-0000-0000-0000-00000000000d';
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.nearby_pets(50) where owner_name = 'Owner D'), 0::bigint, 'expired area not returned');
reset role;
select private.purge_expired();
select is((select count(*) from public.discovery_cells where expires_at <= now()), 0::bigint, 'expired areas are deleted');
select is((select visibility from public.location_preferences where owner_id = 'd0000000-0000-0000-0000-00000000000d'), 'invisible', 'expired owner reset to invisible');

-- 11. Stranger radius ~100 m (0.5.5) ----------------------------------------
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.publish_discovery(-6.1754, 106.8272);
select pg_temp.act('e0000000-0000-0000-0000-00000000000e'); select public.publish_discovery(-6.1752, 106.8279);   -- ~60 m from B
select pg_temp.act('f0000000-0000-0000-0000-00000000000f'); select public.publish_discovery(-6.1790, 106.8310);   -- ~450 m from B
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(distinct owner_id) from public.nearby_group()), 2::bigint, 'two strangers within ~100 m detected');
select is((select count(*) from public.nearby_group() where owner_name = 'Owner F'), 0::bigint, 'stranger ~450 m away not detected');
select is((select count(distinct (latitude, longitude)) from public.nearby_group()), 1::bigint, 'all strangers shown as one group');
select throws_like($$select * from public.owner_profile('f0000000-0000-0000-0000-00000000000f')$$, 'Profile not available%', 'profile of a stranger beyond ~100 m not viewable');
select lives_ok($$select * from public.owner_profile('e0000000-0000-0000-0000-00000000000e')$$, 'profile of a stranger within ~100 m viewable');
reset role;
select is((select count(*) from private.discovery_positions where owner_id = 'f0000000-0000-0000-0000-00000000000f'), 1::bigint, 'fine position stored privately');
select pg_temp.act('f0000000-0000-0000-0000-00000000000f'); select public.hide_discovery();
reset role;
select is((select count(*) from private.discovery_positions where owner_id = 'f0000000-0000-0000-0000-00000000000f'), 0::bigint, 'hide removes the fine position');

-- 12. Rate limits (D4) ------------------------------------------------------
update private.settings set value = 2 where key = 'max_publish_per_day';
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');   -- already used 1 publish
select lives_ok($$select public.publish_discovery(-6.20, 106.80)$$, 'second publish allowed');
select throws_like($$select public.publish_discovery(-6.30, 106.90)$$, 'Rate limit reached%', 'third publish in 24 h rejected');
reset role;
update private.settings set value = 2 where key = 'max_search_per_hour';   -- C already searched once (test 19)
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select * from public.nearby_pets(5)$$, 'search within limit allowed');
select throws_like($$select * from public.nearby_pets(5)$$, 'Rate limit reached%', 'search rate limit enforced');
reset role;

-- 13. Account deletion (D6) -------------------------------------------------
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select public.delete_my_account()$$, 'user can delete own account');
reset role;
select is((select count(*) from auth.users where id = 'c0000000-0000-0000-0000-00000000000c'), 0::bigint, 'auth user removed');
select is((select count(*) from public.pets where owner_id = 'c0000000-0000-0000-0000-00000000000c'), 0::bigint, 'pets removed by cascade');
select is((select count(*) from public.discovery_cells where owner_id = 'c0000000-0000-0000-0000-00000000000c'), 0::bigint, 'shared area removed by cascade');

select * from finish();
rollback;
