-- Posts without a pet (045): everybody can post any photo.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'),
  ('b0000000-0000-0000-0000-00000000000b', 'Budi')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted');
insert into public.pets(id, owner_id, name, species) values
  ('c0000000-0000-0000-0000-00000000000c', 'b0000000-0000-0000-0000-00000000000b', 'Milo', 'Dog');

select is(private.setting('post_photo_check'), 0::numeric, 'the animal check is off');

-- Ana has no pet at all.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
insert into storage.objects(bucket_id, name, metadata)
select 'pet-posts', 'a0000000-0000-0000-0000-00000000000a/p/' || n || '.jpg', '{"size": 1000, "mimetype": "image/jpeg"}'
  from unnest(array['1', '2']) n;
select lives_ok($$select public.create_pet_post(null, 'photo', 'a0000000-0000-0000-0000-00000000000a/p/1.jpg', null, 'liburan pantai', null, 'public')$$,
  'a user without a pet can post');
select throws_like($$select public.create_pet_post('c0000000-0000-0000-0000-00000000000c', 'photo', 'a0000000-0000-0000-0000-00000000000a/p/2.jpg')$$,
  'Choose one of your pets%', 'somebody else''s pet still cannot be tagged');
select is((select count(*)::int from public.pet_feed()), 1, 'in the own feed');

-- Budi, a friend who dislikes every other animal.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select public.set_feed_preferences('{Dog}', '{Cat,Other}');
select is((select pet_name || '/' || pet_species from public.ranked_feed('explore')), 'Ana/Other', 'Jelajah shows it with the owner''s name');
select is((select pet_id from public.ranked_feed('friends')), null, 'the friends feed shows it');
select is((select count(*)::int from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 1, 'on the profile');
select is((select count(*)::int from public.search_posts('pantai')), 1, 'found by its caption');
select is((select count(*)::int from public.my_notifications() where kind = 'friend_post'), 1, 'the friend is notified');

select * from finish();
rollback;
