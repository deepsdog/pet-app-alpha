-- 029 favourite animals: preferences and ranked feeds.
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

-- A = viewer (no pets); B = friend; C = stranger; D = blocked by A.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'), ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'), ('d0000000-0000-0000-0000-00000000000d', 'd@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'), ('b0000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c0000000-0000-0000-0000-00000000000c', 'Cici'), ('d0000000-0000-0000-0000-00000000000d', 'Dodi')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d');

-- Species.
select lives_ok($$insert into public.pets(id, owner_id, name, species) values
  ('bb000000-0000-0000-0000-0000000000b1', 'b0000000-0000-0000-0000-00000000000b', 'BCat', 'Cat'),
  ('bb000000-0000-0000-0000-0000000000b2', 'b0000000-0000-0000-0000-00000000000b', 'BHog', 'Hedgehog'),
  ('cc000000-0000-0000-0000-0000000000c1', 'c0000000-0000-0000-0000-00000000000c', 'CDog', 'Dog'),
  ('cc000000-0000-0000-0000-0000000000c2', 'c0000000-0000-0000-0000-00000000000c', 'CTurtle', 'Turtle'),
  ('cc000000-0000-0000-0000-0000000000c3', 'c0000000-0000-0000-0000-00000000000c', 'CCat', 'Cat'),
  ('dd000000-0000-0000-0000-0000000000d1', 'd0000000-0000-0000-0000-00000000000d', 'DTurtle', 'Turtle')$$,
  'hedgehogs and turtles are accepted');
select throws_ok($$insert into public.pets(owner_id, name, species) values
  ('b0000000-0000-0000-0000-00000000000b', 'X', 'Dragon')$$, '23514', null, 'unknown animal refused');
select ok(bool_and(pg_get_constraintdef(c.oid) like '%''' || s || '''%'), 'constraint and known_species() agree')
  from pg_constraint c, unnest(private.known_species()) s where c.conname = 'pets_species_known';

insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, visibility, created_at)
select ('f' || n || '000000-0000-0000-0000-000000000000')::uuid, o::uuid, p::uuid, 'photo', o || '/p/' || n || '.jpg', v, now() - h * interval '1 hour'
  from (values
    (1, 'b0000000-0000-0000-0000-00000000000b', 'bb000000-0000-0000-0000-0000000000b1', 'friends', 2),   -- cat
    (2, 'b0000000-0000-0000-0000-00000000000b', 'bb000000-0000-0000-0000-0000000000b2', 'friends', 10),  -- hedgehog
    (3, 'c0000000-0000-0000-0000-00000000000c', 'cc000000-0000-0000-0000-0000000000c1', 'public', 1),    -- dog
    (4, 'c0000000-0000-0000-0000-00000000000c', 'cc000000-0000-0000-0000-0000000000c2', 'public', 30),   -- turtle
    (5, 'c0000000-0000-0000-0000-00000000000c', 'cc000000-0000-0000-0000-0000000000c3', 'public', 5),    -- cat
    (6, 'c0000000-0000-0000-0000-00000000000c', 'cc000000-0000-0000-0000-0000000000c2', 'public', 200),  -- old turtle
    (7, 'd0000000-0000-0000-0000-00000000000d', 'dd000000-0000-0000-0000-0000000000d1', 'public', 1),    -- blocked
    (8, 'c0000000-0000-0000-0000-00000000000c', 'cc000000-0000-0000-0000-0000000000c2', 'friends', 1)    -- not my friend
  ) t(n, o, p, v, h);

-- Variety per owner (032) is tested in feed_engagement.test.sql.
update private.settings set value = 0 where key = 'feed_owner_gap_hours';

create function pg_temp.feed(scope text, seen uuid[] default '{}', lim int default 20) returns text language sql as $$
  select coalesce(string_agg(substr(r.id::text, 2, 1), ',' order by r.ordinality), '')
    from public.ranked_feed(scope, seen, lim) with ordinality r
$$;

-- Privileges.
select ok(not has_table_privilege('authenticated', 'public.feed_preferences', 'select'), 'preferences not readable directly');
select ok(not has_function_privilege('anon', f, 'execute'), 'anon cannot call ' || f)
  from unnest(array['public.my_feed_preferences()', 'public.set_feed_preferences(text[],text[])', 'public.ranked_feed(text,uuid[],int)']) f;
select ok(not has_function_privilege('authenticated', 'private.species_interest(uuid)', 'execute'), 'interest of others not callable');

-- Not chosen: newest first.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.my_feed_preferences()), 0::bigint, 'nothing chosen yet');
select is(pg_temp.feed('explore'), '3,5,4,6', 'explore newest first; no blocked, no friends-only posts');
select is(pg_temp.feed('friends'), '1,2', 'friends newest first');

-- Liked and disliked.
select lives_ok($$select public.set_feed_preferences(array['Turtle','Hedgehog'], array['Dog'])$$, 'choose');
select results_eq($$select species, preference::int from public.my_feed_preferences() where preference <> 0 order by 1$$,
  $$values ('Dog', -1), ('Hedgehog', 1), ('Turtle', 1)$$, 'choice stored');
select is((select count(*) from public.my_feed_preferences()), 11::bigint, 'the rest is stored as normal');
select is(pg_temp.feed('explore'), '4,5,6', 'turtle first, dog gone, an old turtle does not beat a new cat');
select is(pg_temp.feed('friends'), '2,1', 'friend''s hedgehog first');
select is(pg_temp.feed('explore', array[]::uuid[], 1), '4', 'page 1');
select is(pg_temp.feed('explore', array['f4000000-0000-0000-0000-000000000000'::uuid], 1), '5', 'page 2 skips what was seen');
select is(pg_temp.feed('explore', null, null), '4,5,6', 'null arguments use the defaults');
select is((select count(*) from public.explore_posts()), 4::bigint, 'older app versions: unchanged');

-- Disliking everything a friend posts, own posts stay.
select lives_ok($$select public.set_feed_preferences('{}', array['Cat','Hedgehog'])$$, 'dislike');
select is(pg_temp.feed('friends'), '', 'disliked animals hidden in the friends feed');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.my_feed_preferences()), 0::bigint, 'my choice does not affect others');
select lives_ok($$select public.set_feed_preferences('{}', array['Cat'])$$, 'B dislikes cats');
select is(pg_temp.feed('friends'), '1,2', 'own posts always stay');

-- Bad input.
select throws_like($$select public.set_feed_preferences(array['Dragon'], '{}')$$, 'Invalid choice%', 'unknown animal');
select throws_like($$select public.set_feed_preferences(array['Cat'], array['Cat'])$$, 'Invalid choice%', 'liked and disliked');
select throws_like($$select public.set_feed_preferences(array[null]::text[], '{}')$$, 'Invalid choice%', 'null animal');
select throws_like($$select public.set_feed_preferences('{}', array(select species from public.my_feed_preferences()))$$,
  'Keep at least one%', 'not everything');
select throws_like($$select * from public.ranked_feed('all')$$, 'Invalid search%', 'unknown scope');

-- Learned interest and popularity, without a choice.
reset role;
delete from public.feed_preferences;
insert into public.pets(owner_id, name, species) values ('a0000000-0000-0000-0000-00000000000a', 'ACat', 'Cat');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(pg_temp.feed('explore'), '5,3,4,6', 'my own pet''s species gets a small head start');
reset role;
insert into public.pet_post_likes(post_id, user_id) values
  ('f3000000-0000-0000-0000-000000000000', 'b0000000-0000-0000-0000-00000000000b'),
  ('f3000000-0000-0000-0000-000000000000', 'c0000000-0000-0000-0000-00000000000c'),
  ('f3000000-0000-0000-0000-000000000000', 'd0000000-0000-0000-0000-00000000000d');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(pg_temp.feed('explore'), '3,5,4,6', 'a popular post moves up');
reset role;
insert into public.pet_post_likes(post_id, user_id) values
  ('f6000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000a');
select is((select round(weight, 4) from private.species_interest('a0000000-0000-0000-0000-00000000000a') where species = 'Turtle'),
  round(1.0 / 60, 4), 'one reaction counts little');
select is((select max(weight) <= 1.0 / 3 from private.species_interest('a0000000-0000-0000-0000-00000000000a')), true,
  'learned interest stays below a third of a like');

-- Anonymous users; account deletion removes the choice.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$select public.set_feed_preferences(array['Cat'], '{}')$$, 'B chooses');
reset role;
delete from auth.users where id = 'b0000000-0000-0000-0000-00000000000b';
select is((select count(*) from public.feed_preferences), 0::bigint, 'removed with the account');
select * from finish();
rollback;
