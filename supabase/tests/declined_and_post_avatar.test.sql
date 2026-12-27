-- 038: change of mind after a decline; author photo of a public post.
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

-- A = author and decliner; C = stranger who asked; D = blocked by A.
insert into auth.users(id, email) select ('a0000000-0000-0000-0000-00000000000' || c)::uuid, c || '@example.test'
  from unnest(array['a','c','d']) c;
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'), ('a0000000-0000-0000-0000-00000000000c', 'Cici'),
  ('a0000000-0000-0000-0000-00000000000d', 'Dodi')
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set avatar_path = id || '/avatar/1.jpg', name_searchable = false;
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'a0000000-0000-0000-0000-00000000000d');
insert into public.pets(id, owner_id, name, species) values
  ('aa000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-00000000000a', 'Mochi', 'Cat');
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, visibility) values
  ('f1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a1',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/1.jpg', 'friends');
insert into storage.objects(bucket_id, name) values
  ('pet-media', 'a0000000-0000-0000-0000-00000000000a/avatar/1.jpg'),
  ('pet-media', 'a0000000-0000-0000-0000-00000000000a/pets/9.jpg');

create function pg_temp.files() returns bigint language sql as
  $$select count(*) from storage.objects where bucket_id = 'pet-media' and name like 'a0000000-0000-0000-0000-00000000000a/%'$$;
grant execute on all functions in schema pg_temp to anon, authenticated;

select ok(not has_function_privilege('anon', 'public.can_read_post_avatar(text)', 'execute'), 'anon cannot probe photos');

-- Author photo.
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.files(), 0::bigint, 'friends-only post: stranger reads no photo');
reset role;
update public.pet_posts set visibility = 'public';
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.files(), 1::bigint, 'public post: exactly the profile photo');
select pg_temp.act('a0000000-0000-0000-0000-00000000000d');
select is(pg_temp.files(), 0::bigint, 'blocked: no photo');
reset role;
update public.pet_posts set hidden_at = now();
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(pg_temp.files(), 0::bigint, 'hidden post: no photo');

-- Declined requests. Both are findable by name, so profiles stay closed.
reset role;
update public.profiles set name_searchable = true;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000c', 'a0000000-0000-0000-0000-00000000000a', 'declined');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is(public.request_connection('a0000000-0000-0000-0000-00000000000a'), 'pending', 'the declined sender learns nothing');
reset role;
select is((select status from public.connections), 'declined', 'and the decline stands');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(public.request_connection('a0000000-0000-0000-0000-00000000000c'), 'pending', 'the decliner may ask');
reset role;
select results_eq($$select sender, status from public.connections$$,
  $$values ('a0000000-0000-0000-0000-00000000000a'::uuid, 'pending')$$, 'one new request, from the decliner');
select pg_temp.act('a0000000-0000-0000-0000-00000000000c');
select is((select status from public.my_connections()), 'pending_received', 'the other side can answer it');
select lives_ok($$select public.respond_connection('a0000000-0000-0000-0000-00000000000a', true)$$, 'and accept');
select is((select connection from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'accepted', 'friends');
select * from finish();
rollback;
