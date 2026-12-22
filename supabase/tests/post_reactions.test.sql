-- 0.7.0 reactions on pet posts (migration 019).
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

-- A = owner; B, E = friends; C = stranger; D = blocked by A.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'), ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'), ('d0000000-0000-0000-0000-00000000000d', 'd@example.test'),
  ('e0000000-0000-0000-0000-00000000000e', 'e@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'), ('b0000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c0000000-0000-0000-0000-00000000000c', 'Cici'), ('d0000000-0000-0000-0000-00000000000d', 'Dodi'),
  ('e0000000-0000-0000-0000-00000000000e', 'Eka')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(id, owner_id, name, species) values
  ('aa000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-00000000000a', 'Mochi', 'Cat');
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted'),
  ('e0000000-0000-0000-0000-00000000000e', 'a0000000-0000-0000-0000-00000000000a', 'accepted');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d');
-- Posts inserted directly (upload checks are covered in pet_posts.test.sql).
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, visibility) values
  ('f1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a1',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/1.jpg', 'friends'),
  ('f2000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a1',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/2.jpg', 'public');

select ok(not has_function_privilege('anon', 'public.react_post(uuid,text)', 'execute'), 'anon cannot react');
select ok(not has_table_privilege('authenticated', 'public.pet_post_likes', 'select'), 'reaction rows not readable directly');

-- Friend reacts, changes, removes.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is(public.react_post('f1000000-0000-0000-0000-000000000001', 'wow'), 'wow', 'friend reacts Kagum');
select is(public.react_post('f1000000-0000-0000-0000-000000000001', 'cute'), 'cute', 'friend changes to Gemas');
select is((select count(*) from public.post_reaction_summary(array['f1000000-0000-0000-0000-000000000001'::uuid])), 1::bigint,
  'still one reaction per person');
select is((select mine from public.post_reaction_summary(array['f1000000-0000-0000-0000-000000000001'::uuid]) where reaction = 'cute'), true,
  'my reaction is marked');
select is((select like_count from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where id = 'f1000000-0000-0000-0000-000000000001'),
  1::bigint, 'like_count counts reactions (old apps keep working)');
select throws_like($$select public.react_post('f1000000-0000-0000-0000-000000000001', 'angry')$$, 'Invalid reaction%', 'unknown reaction refused');
select is(public.react_post('f1000000-0000-0000-0000-000000000001', null), null, 'reaction removed');
select is((select count(*) from public.post_reaction_summary(array['f1000000-0000-0000-0000-000000000001'::uuid])), 0::bigint, 'nothing left');
-- Old button still works: toggle_post_like adds 'love' / removes any reaction.
select is(public.toggle_post_like('f1000000-0000-0000-0000-000000000001'), true, 'old like button adds a reaction');
select is((select reaction from public.post_reaction_summary(array['f1000000-0000-0000-0000-000000000001'::uuid])), 'love', 'as love');
select lives_ok($$select public.react_post('f1000000-0000-0000-0000-000000000001', 'haha')$$, 'change to Lucu');
select is(public.toggle_post_like('f1000000-0000-0000-0000-000000000001'), false, 'old button removes any reaction');
select lives_ok($$select public.react_post('f1000000-0000-0000-0000-000000000001', 'wow')$$, 'Kagum again');
select throws_like($$select * from public.post_reactors('f1000000-0000-0000-0000-000000000001')$$, 'Post not found%', 'only the owner sees who reacted');
reset role;
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select lives_ok($$select public.react_post('f1000000-0000-0000-0000-000000000001', 'wow')$$, 'second friend Kagum');
select is((select n from public.post_reaction_summary(array['f1000000-0000-0000-0000-000000000001'::uuid]) where reaction = 'wow'), 2::bigint, 'counted per reaction');
reset role;

-- Stranger: not on friends-only posts, yes on public ones; blocked: never.
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_like($$select public.react_post('f1000000-0000-0000-0000-000000000001', 'love')$$, 'Post not found%', 'stranger cannot react to friends-only post');
select is((select count(*) from public.post_reaction_summary(array['f1000000-0000-0000-0000-000000000001'::uuid])), 0::bigint,
  'stranger cannot read counts of a post they cannot see');
select is(public.react_post('f2000000-0000-0000-0000-000000000002', 'paw'), 'paw', 'stranger reacts to a public post');
select throws_like($$select * from public.post_reaction_summary(array_fill('f2000000-0000-0000-0000-000000000002'::uuid, array[61]))$$,
  'Too many posts%', 'summary limited to 60 posts');
reset role;
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select throws_like($$select public.react_post('f2000000-0000-0000-0000-000000000002', 'love')$$, 'Post not found%', 'blocked user cannot react');
reset role;

-- Owner sees who reacted, without blocked users.
insert into public.pet_post_likes(post_id, user_id, reaction) values
  ('f1000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-00000000000d', 'sad');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select set_eq($$select display_name, reaction from public.post_reactors('f1000000-0000-0000-0000-000000000001')$$,
  $$values ('Budi'::text, 'wow'::text), ('Eka', 'wow')$$, 'owner sees reactors (blocked user hidden)');
select is((select likes from public.profile_post_stats('a0000000-0000-0000-0000-00000000000a')), 4::bigint, 'profile stats count all reactions');
reset role;

select * from finish();
rollback;
