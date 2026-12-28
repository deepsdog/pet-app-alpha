-- "Pengumuman" tab (migration 043): lost pets for every signed-in user with
-- the nearest first, and announcements of joined communities only.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.id(x text) returns uuid language sql immutable as $$
  select (x || '4300000-0000-0000-0000-000000000001')::uuid $$;
create function pg_temp.act(x text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.id(x), 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- a: announces in Bekasi. b: announces in Surabaya, friend of e. c: Jakarta
-- user without friends or a shared area. d: blocked by a. e: friend of b.
insert into auth.users(id, email) select pg_temp.id(x), x || '43@example.test' from unnest(array['a','b','c','d','e']) x;
insert into public.profiles(id, display_name) select pg_temp.id(x), 'User ' || x from unnest(array['a','b','c','d','e']) x
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(id, owner_id, name, species) values
  (pg_temp.id('1'), pg_temp.id('a'), 'Bekasi', 'Dog'), (pg_temp.id('2'), pg_temp.id('b'), 'Surabaya', 'Cat');
insert into public.connections(sender, receiver, status) values (pg_temp.id('b'), pg_temp.id('e'), 'accepted');
insert into public.blocks(blocker, blocked) values (pg_temp.id('a'), pg_temp.id('d'));

select ok(not has_function_privilege('anon', 'public.lost_pets_near(double precision,double precision)', 'execute'), 'anon cannot list lost pets');
select ok(not has_function_privilege('anon', 'public.my_community_announcements(int)', 'execute'), 'anon cannot list announcements');

select pg_temp.act('a');
select lives_ok($$select public.create_lost_pet_alert(pg_temp.id('1'), -6.177, 106.999, 'Harapan Indah', now() - interval '5 hours')$$, 'Bekasi announced');
select pg_temp.act('b');
select lives_ok($$select public.create_lost_pet_alert(pg_temp.id('2'), -7.2575, 112.7521, 'Gubeng', now() - interval '1 hour')$$, 'Surabaya announced');

select pg_temp.act('c');
select results_eq($$select pet_name from public.lost_pets_near()$$, array['Surabaya','Bekasi'], 'no location, no friends: all, newest first');
select is((select count(*) from public.lost_pets_near() where distance_km is null), 2::bigint, 'no distance without a location');
select results_eq($$select pet_name from public.lost_pets_near(-6.18, 106.99)$$, array['Bekasi','Surabaya'], 'near one first although it is older');
select ok((select distance_km <= 10 from public.lost_pets_near(-6.18, 106.99) where pet_name = 'Bekasi'), 'near one within the radius');
select pg_temp.act('e');
select results_eq($$select pet_name from public.lost_pets_near()$$, array['Surabaya','Bekasi'], 'friend first');
select pg_temp.act('d');
select results_eq($$select pet_name from public.lost_pets_near(-6.18, 106.99)$$, array['Surabaya'], 'blocked user still does not see it');
select pg_temp.act('a');
select public.resolve_lost_pet_alert(id, 'found') from public.lost_pets_near() where is_mine;
select pg_temp.act('c');
select results_eq($$select pet_name from public.lost_pets_near()$$, array['Surabaya'], 'found one gone for others');
reset role;

-- Community announcements.
insert into public.communities(id, name, owner) values (pg_temp.id('8'), 'Satu', pg_temp.id('a')), (pg_temp.id('9'), 'Dua', pg_temp.id('b'));
insert into public.community_members(community_id, user_id, role) values
  (pg_temp.id('8'), pg_temp.id('a'), 'owner'), (pg_temp.id('9'), pg_temp.id('b'), 'owner'),
  (pg_temp.id('8'), pg_temp.id('c'), 'member'), (pg_temp.id('9'), pg_temp.id('c'), 'member'),
  (pg_temp.id('8'), pg_temp.id('d'), 'member'), (pg_temp.id('9'), pg_temp.id('e'), 'member')
  on conflict do nothing;
insert into public.community_posts(community_id, author, body, announcement, created_at, hidden_at) values
  (pg_temp.id('8'), pg_temp.id('a'), 'lama', true, now() - interval '2 days', null),
  (pg_temp.id('9'), pg_temp.id('b'), 'baru', true, now() - interval '1 day', null),
  (pg_temp.id('8'), pg_temp.id('a'), 'obrolan', false, now(), null),
  (pg_temp.id('8'), pg_temp.id('a'), 'disembunyikan', true, now(), now());
select pg_temp.act('c');
select results_eq($$select body from public.my_community_announcements()$$, array['baru','lama'], 'both communities, newest first, no chat or hidden ones');
select is((select community_name from public.my_community_announcements(1)), 'Dua', 'community name and limit');
select pg_temp.act('e');
select results_eq($$select body from public.my_community_announcements()$$, array['baru'], 'only joined communities');
select pg_temp.act('d');
select is((select count(*) from public.my_community_announcements()), 0::bigint, 'not from a blocked author');
select pg_temp.act('a');
select results_eq($$select body from public.my_community_announcements()$$, array['disembunyikan','lama'], 'author still sees the hidden one');
reset role;

select * from finish();
rollback;
