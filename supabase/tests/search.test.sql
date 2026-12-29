-- 033 search: people (opt-in), pets, posts; friend requests from search.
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

-- A = owner; B = friend; C = stranger; D = blocked by A; E = sent A a request.
insert into auth.users(id, email) select ('a0000000-0000-0000-0000-00000000000' || c)::uuid, c || '@example.test'
  from unnest(array['a','b','c','d','e']) c;
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana Lestari'), ('a0000000-0000-0000-0000-00000000000b', 'Budi 50%'),
  ('a0000000-0000-0000-0000-00000000000c', 'Cici'), ('a0000000-0000-0000-0000-00000000000d', 'Dodi'),
  ('a0000000-0000-0000-0000-00000000000e', 'Eka')
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set avatar_path = id || '/avatar/1.jpg';
insert into public.pets(id, owner_id, name, species, breed, photo_path) values
  ('aa000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-00000000000a', 'Mochi', 'Cat', 'Persia', 'a0000000-0000-0000-0000-00000000000a/pets/1.jpg'),
  ('aa000000-0000-0000-0000-0000000000a2', 'a0000000-0000-0000-0000-00000000000a', 'Mochila', 'Dog', 'Pug', null),
  ('aa000000-0000-0000-0000-0000000000a3', 'a0000000-0000-0000-0000-00000000000a', 'Mochito', 'Bird', 'Parkit', null);
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'a0000000-0000-0000-0000-00000000000b', 'accepted'),
  ('a0000000-0000-0000-0000-00000000000e', 'a0000000-0000-0000-0000-00000000000a', 'pending');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'a0000000-0000-0000-0000-00000000000d');
-- 1 public (cat), 2 friends-only (dog), 3 public but hidden (bird).
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, visibility, caption, created_at, hidden_at) values
  ('f1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a1',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/1.jpg', 'public', 'Mandi pagi 100% wangi', now() - interval '3 hours', null),
  ('f2000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a2',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/2.jpg', 'friends', 'Jalan pagi', now() - interval '2 hours', null),
  ('f3000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a3',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/3.jpg', 'public', 'Bernyanyi pagi', now() - interval '1 hour', now());

create function pg_temp.posts(q text) returns text language sql as
  $$select coalesce(string_agg(left(id::text, 2), ',' order by id), '') from public.search_posts(q)$$;
create function pg_temp.pets(q text) returns text language sql as
  $$select coalesce(string_agg(pet_name, ',' order by pet_name), '') from public.search_pets(q)$$;
create function pg_temp.people(q text) returns text language sql as
  $$select coalesce(string_agg(display_name || ':' || status, ',' order by display_name), '') from public.search_people(q)$$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- Privileges.
select ok(not has_function_privilege('anon', f, 'execute'), 'anon cannot call ' || f)
  from unnest(array['public.search_people(text,int)', 'public.search_pets(text,int)', 'public.search_posts(text,timestamptz,int)',
    'public.set_name_searchable(boolean,text)', 'public.can_read_search_avatar(text)', 'public.request_connection(uuid)']) f;
select ok(not has_function_privilege('authenticated', 'private.post_findable(uuid,uuid,text,timestamptz)', 'execute'), 'helper not callable');

-- Posts.
select pg_temp.act('a0000000-0000-0000-0000-00000000000b');
select is(pg_temp.posts('PAGI'), 'f1,f2', 'friend: public + friends-only, not hidden');
select is(pg_temp.posts('anjing pagi'), 'f2', 'species word + caption word');
select is(pg_temp.posts('kuc'), 'f1', 'beginning of a species word');
select is(pg_temp.posts('dog'), 'f2', 'English species word');
select is(pg_temp.posts('mochi mandi'), 'f1', 'pet name + caption');
select is(pg_temp.posts('100%'), 'f1', 'percent sign is a normal character');
select is(pg_temp.posts('%%'), '', 'no wildcard');
select is(pg_temp.posts('persia'), '', 'breed is not matched for posts');
select is((select count(*) from public.search_posts('pagi', now() - interval '150 minutes')), 1::bigint, 'paging with before');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.posts('pagi'), 'f1', 'stranger: public only');
select is(pg_temp.posts('anjing'), '', 'stranger: no friends-only post by species');
select pg_temp.act('a0000000-0000-0000-0000-00000000000e');
select is(pg_temp.posts('pagi'), 'f1', 'pending request: public only');
select pg_temp.act('a0000000-0000-0000-0000-00000000000d');
select is(pg_temp.posts('pagi'), '', 'blocked: nothing');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(pg_temp.posts('pagi'), 'f1,f2,f3', 'owner: also the own hidden post');
select throws_like($$select * from public.search_posts('a')$$, 'Type 2-60%', 'too short');
select throws_like($$select * from public.search_posts(null)$$, 'Type 2-60%', 'null');
select throws_like($$select * from public.search_pets(repeat('a', 61))$$, 'Type 2-60%', 'too long');
select is(pg_temp.posts('# #'), '', 'only hash signs find nothing');

-- Pets.
select is(pg_temp.pets('moch'), 'Mochi,Mochila,Mochito', 'owner: all own pets');
select pg_temp.act('a0000000-0000-0000-0000-00000000000b');
select is(pg_temp.pets('moch'), 'Mochi,Mochila,Mochito', 'friend: all pets');
select is(pg_temp.pets('persia'), 'Mochi', 'friend: by breed');
select is((select photo_path from public.search_pets('persia')), 'a0000000-0000-0000-0000-00000000000a/pets/1.jpg', 'friend gets the pet photo');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.pets('moch'), 'Mochi', 'stranger: only the pet with a visible public post');
select is(pg_temp.pets('persia'), '', 'stranger: breed is not searchable');
select results_eq($$select photo_path, cover_path from public.search_pets('mochi')$$,
  $$values (null::text, 'a0000000-0000-0000-0000-00000000000a/p/1.jpg')$$, 'stranger gets the public post, not the profile photo');
select pg_temp.act('a0000000-0000-0000-0000-00000000000d');
select is(pg_temp.pets('moch'), '', 'blocked: no pets');

-- People: opt-in.
select pg_temp.act('a0000000-0000-0000-0000-00000000000b');
select is(pg_temp.people('lestari ana'), 'Ana Lestari:accepted', 'friend found without opt-in');
select is(pg_temp.people('budi'), '', 'not myself');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.people('ana'), '', 'stranger does not find a person without opt-in, even with public posts');
select throws_like($$select public.request_connection('a0000000-0000-0000-0000-00000000000d')$$, 'Profile not available%', 'nor asks to connect without a public post (046)');
select ok(not public.can_read_search_avatar('a0000000-0000-0000-0000-00000000000a/avatar/1.jpg'), 'avatar closed');
select pg_temp.act('a0000000-0000-0000-0000-00000000000e');
select is(pg_temp.people('ana'), '', 'pending request does not make a person findable');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.set_name_searchable(true, '')$$, 'Invalid choice%', 'consent version required');
select lives_ok($$select public.set_name_searchable(true, 'v')$$, 'A opts in');
select lives_ok($$select public.set_name_searchable(true, 'v')$$, 'again: no change');
reset role;
select is((select count(*) from private.consent_log where purpose = 'name_search'), 1::bigint, 'consent recorded once');
select pg_temp.act('a0000000-0000-0000-0000-00000000000d');
select is(pg_temp.people('ana'), '', 'blocked person never finds A');
select ok(not public.can_read_search_avatar('a0000000-0000-0000-0000-00000000000a/avatar/1.jpg'), 'nor the avatar');
select throws_like($$select public.request_connection('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'nor connects');
select pg_temp.act('a0000000-0000-0000-0000-00000000000e');
select is(pg_temp.people('ana'), 'Ana Lestari:pending_sent', 'status of my request');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.people('ana'), 'Ana Lestari:none', 'findable after opt-in');
select ok(public.can_read_search_avatar('a0000000-0000-0000-0000-00000000000a/avatar/1.jpg'), 'avatar readable');
select ok(not public.can_read_search_avatar('a0000000-0000-0000-0000-00000000000a/pets/1.jpg'), 'pet photo still closed');

-- A request from search opens nothing until accepted.
select is(public.request_connection('a0000000-0000-0000-0000-00000000000a'), 'pending', 'request sent');
select is(pg_temp.people('ana'), 'Ana Lestari:pending_sent', 'shown as sent');
select throws_like($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'profile closed while pending');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 1::bigint, 'public post only while pending');
select pg_temp.act('a0000000-0000-0000-0000-00000000000e');
select lives_ok($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000a')$$, 'other requests behave as before');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000c')$$, 'receiver may look at the sender');
select public.respond_connection('a0000000-0000-0000-0000-00000000000c', true);
select public.set_name_searchable(false, 'v');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select lives_ok($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000a')$$, 'open after accepting');
select is(pg_temp.posts('pagi'), 'f1,f2', 'and friends-only posts are found');
select pg_temp.act('a0000000-0000-0000-0000-00000000000d');
select is(pg_temp.people('eka'), '', 'nobody without opt-in');

-- Rate limit.
reset role;
update private.settings set value = 1 where key = 'max_app_search_per_hour';
delete from private.rate_events;
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select lives_ok($$select * from public.search_pets('mochi')$$, 'first request');
select throws_ok($$select * from public.search_posts('mochi')$$, null, null, 'limit reached');

select * from finish();
rollback;
