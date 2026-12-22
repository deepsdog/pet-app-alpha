-- 0.5.5 map rules (migration 011): strangers within ~100 m as one group,
-- friends at any distance, merchants at any distance with category/name search.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- Tests in this file check the 100 m rule with 1-2 strangers and repeated shares;
-- k-anonymity and the anti-teleport limit (013) are covered in map_privacy.test.sql.
update private.settings set value = 1 where key = 'stranger_min_group';
update private.settings set value = 100000 where key = 'max_jump_km';

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A Jakarta (Monas); B ~80 m from A; C Surabaya; D does not share.
insert into auth.users(id, email) values
  ('a1000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b1000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c1000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('d1000000-0000-0000-0000-00000000000d', 'd@example.test');
insert into public.profiles(id, display_name) values
  ('a1000000-0000-0000-0000-00000000000a', 'Ana'), ('b1000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c1000000-0000-0000-0000-00000000000c', 'Citra'), ('d1000000-0000-0000-0000-00000000000d', 'Dewi')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(owner_id, name, species) values
  ('a1000000-0000-0000-0000-00000000000a', 'Milo', 'Dog'), ('b1000000-0000-0000-0000-00000000000b', 'Luna', 'Cat'),
  ('c1000000-0000-0000-0000-00000000000c', 'Coco', 'Rabbit');
select pg_temp.act('a1000000-0000-0000-0000-00000000000a'); select public.publish_discovery(-6.17541, 106.82719);
select pg_temp.act('b1000000-0000-0000-0000-00000000000b'); select public.publish_discovery(-6.1758, 106.8275);
select pg_temp.act('c1000000-0000-0000-0000-00000000000c'); select public.publish_discovery(-7.2575, 112.7521);
reset role;

-- 1. Privileges
select ok(not has_function_privilege('anon', 'public.nearby_group(text)', 'execute'), 'anon cannot search the group');
select ok(not has_function_privilege('anon', 'public.friends_on_map()', 'execute'), 'anon cannot list friends on map');
select ok(not has_function_privilege('anon', 'public.map_merchants(text,text)', 'execute'), 'anon cannot search merchants');
select ok(not has_table_privilege('authenticated', 'private.discovery_positions', 'select'), 'fine positions not readable');
select ok(not has_function_privilege('authenticated', 'private.my_position(uuid)', 'execute'), 'my_position not callable');

-- 2. Fine position is snapped on the server (~55 m grid)
select results_eq($$select round(extensions.st_y(pos::extensions.geometry)::numeric, 5), round(extensions.st_x(pos::extensions.geometry)::numeric, 5)
                    from private.discovery_positions where owner_id = 'a1000000-0000-0000-0000-00000000000a'$$,
  $$values (-6.17525::numeric, 106.82725::numeric)$$, 'precise input is snapped to the ~55 m grid');

-- 3. Friends at any distance
insert into public.connections(sender, receiver, status) values
  ('c1000000-0000-0000-0000-00000000000c', 'a1000000-0000-0000-0000-00000000000a', 'accepted');
select pg_temp.act('c1000000-0000-0000-0000-00000000000c');
select is((select display_name from public.friends_on_map()), 'Ana', 'friend ~660 km away is shown');
select results_eq($$select round(latitude::numeric, 5), round(longitude::numeric, 5) from public.friends_on_map()$$,
  $$values (-6.17525::numeric, 106.82725::numeric)$$, 'friend shown at the ~50 m approximate position only');
select is((select count(*) from public.friends_on_map() where display_name = 'Budi'), 0::bigint, 'non-friends are not listed');
select is((select count(*) from public.nearby_group()), 0::bigint, 'friend far away is not in the stranger group');
reset role;
select pg_temp.act('a1000000-0000-0000-0000-00000000000a');
select is((select display_name from public.friends_on_map()), 'Citra', 'friendship works both ways');
select is((select count(distinct owner_id) from public.nearby_group()), 1::bigint, 'stranger B within ~100 m is in the group');
reset role;
insert into public.connections(sender, receiver, status) values
  ('a1000000-0000-0000-0000-00000000000a', 'b1000000-0000-0000-0000-00000000000b', 'accepted');
select pg_temp.act('a1000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.nearby_group()), 0::bigint, 'nearby friend is not duplicated in the stranger group');
select is((select count(*) from public.friends_on_map()), 2::bigint, 'nearby friend listed with friends');
select lives_ok($$select public.block_user('c1000000-0000-0000-0000-00000000000c')$$, 'A blocks C');
select is((select count(*) from public.friends_on_map() where display_name = 'Citra'), 0::bigint, 'blocked friend hidden');
reset role;
select pg_temp.act('c1000000-0000-0000-0000-00000000000c'); select public.hide_discovery();
select throws_like($$select * from public.friends_on_map()$$, 'Share your approximate area first%', 'friends map needs own sharing (reciprocity)');
reset role;
select pg_temp.act('d1000000-0000-0000-0000-00000000000d');
select throws_like($$select * from public.nearby_group()$$, 'Share your approximate area first%', 'group needs own sharing');
reset role;
update public.discovery_cells set expires_at = now() - interval '1 minute' where owner_id = 'b1000000-0000-0000-0000-00000000000b';
select pg_temp.act('a1000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.friends_on_map() where display_name = 'Budi'), 0::bigint, 'expired friend not shown');
reset role;
select private.purge_expired();
select is((select count(*) from private.discovery_positions where owner_id = 'b1000000-0000-0000-0000-00000000000b'), 0::bigint, 'purge removes expired fine positions');

-- 4. Merchants at any distance, by category or name
insert into public.merchants(owner_id, name, category, city, location, verification_status) values
  ('d1000000-0000-0000-0000-00000000000d', 'Klinik Hewan Sehat', 'vet', 'Surabaya', private.point(-7.26, 112.75), 'verified'),
  ('d1000000-0000-0000-0000-00000000000d', 'Vet 100% Care', 'vet', 'Jakarta', private.point(-6.20, 106.84), 'verified'),
  ('d1000000-0000-0000-0000-00000000000d', 'Salon Bulu', 'grooming', 'Jakarta', private.point(-6.21, 106.82), 'verified'),
  ('d1000000-0000-0000-0000-00000000000d', 'Klinik Belum Verifikasi', 'vet', 'Jakarta', private.point(-6.18, 106.83), 'pending');
select pg_temp.act('a1000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.map_merchants('vet') where not is_demo), 2::bigint, 'category filter shows verified vets only, any distance');
select is((select count(*) from public.map_merchants('vet') where category <> 'vet'), 0::bigint, 'no other categories when filtering vets');
select is((select name from public.map_merchants('vet') where not is_demo limit 1), 'Vet 100% Care', 'nearest vet first');
select is((select count(*) from public.map_merchants(null, 'salon') where not is_demo), 1::bigint, 'name search');
select is((select count(*) from public.map_merchants(null, 'surabaya') where not is_demo), 1::bigint, 'city search');
select is((select count(*) from public.map_merchants(null, '%') where not is_demo), 1::bigint, 'wildcards are treated literally');
select is((select count(*) from public.map_merchants() where not is_demo), 3::bigint, 'all verified merchants without filter');
select throws_like($$select * from public.map_merchants('spaceship')$$, 'Invalid search%', 'unknown category rejected');
select throws_like($$select * from public.map_merchants(null, repeat('x', 61))$$, 'Invalid search%', 'over-long search rejected');
reset role;
select pg_temp.act('d1000000-0000-0000-0000-00000000000d');
select is((select count(*) from public.map_merchants('vet') where distance_km is null and not is_demo), 2::bigint, 'merchant search works without sharing (no distance)');
reset role;

select * from finish();
rollback;
