-- 032 seen posts, people, variety, learning switch.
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

-- A = viewer; B, E = friends; C, F = strangers.
insert into auth.users(id, email)
select (l || '0000000-0000-0000-0000-00000000000' || l)::uuid, l || '@example.test' from unnest(array['a','b','c','e','f']) l;
insert into public.profiles(id, display_name)
select (l || '0000000-0000-0000-0000-00000000000' || l)::uuid, 'User ' || l from unnest(array['a','b','c','e','f']) l
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted'),
  ('e0000000-0000-0000-0000-00000000000e', 'a0000000-0000-0000-0000-00000000000a', 'accepted');
insert into public.pets(id, owner_id, name, species) values
  ('bb000000-0000-0000-0000-0000000000b1', 'b0000000-0000-0000-0000-00000000000b', 'BCat', 'Cat'),
  ('ee000000-0000-0000-0000-0000000000e1', 'e0000000-0000-0000-0000-00000000000e', 'EDog', 'Dog'),
  ('cc000000-0000-0000-0000-0000000000c1', 'c0000000-0000-0000-0000-00000000000c', 'CDog', 'Dog'),
  ('ff000000-0000-0000-0000-0000000000f1', 'f0000000-0000-0000-0000-00000000000f', 'FBird', 'Bird'),
  ('aa000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-00000000000a', 'AFish', 'Fish');
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, visibility, created_at)
select ('f' || n || '000000-0000-0000-0000-000000000000')::uuid, (o || '0000000-0000-0000-0000-00000000000' || o)::uuid,
       (o || o || '000000-0000-0000-0000-0000000000' || o || '1')::uuid, 'photo',
       o || '0000000-0000-0000-0000-00000000000' || o || '/p/' || n || '.jpg', v, now() - h * interval '1 hour'
  from (values
    (1, 'b', 'friends', 1), (2, 'b', 'friends', 2), (3, 'b', 'friends', 3), (4, 'e', 'friends', 6),
    (5, 'c', 'public', 1), (6, 'c', 'public', 2), (7, 'f', 'public', 5), (8, 'a', 'friends', 50)
  ) t(n, o, v, h);
create function pg_temp.feed(scope text, seen uuid[] default '{}', lim int default 20) returns text language sql as $$
  select coalesce(string_agg(substr(r.id::text, 2, 1), ',' order by r.ordinality), '')
    from public.ranked_feed(scope, seen, lim) with ordinality r
$$;
create function pg_temp.p(n int) returns uuid language sql as $$ select ('f' || n || '000000-0000-0000-0000-000000000000')::uuid $$;

select ok(not has_table_privilege('authenticated', 'public.' || t, 'select'), t || ' not readable directly')
  from unnest(array['pet_post_views', 'feed_learning']) t;
select ok(not has_function_privilege('anon', f, 'execute'), 'anon cannot call ' || f)
  from unnest(array['public.my_feed_learning()', 'public.set_feed_learning(boolean)', 'public.record_post_views(uuid[],int[])', 'public.ranked_feed(text,uuid[],int)']) f;
select ok(not has_function_privilege('authenticated', f, 'execute'), f || ' not callable')
  from unnest(array['private.owner_interest(uuid)', 'private.species_interest(uuid)', 'private.feed_learns(uuid)']) f;

-- Variety: B's 2nd and 3rd post make room for E.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(pg_temp.feed('friends'), '1,4,2,3,8', 'other owners come in between');
select is(pg_temp.feed('explore'), '5,7,6', 'also in Jelajah');

-- Seen posts move back.
select lives_ok($$select public.record_post_views(array[pg_temp.p(1), pg_temp.p(1), pg_temp.p(8), gen_random_uuid()], array[3, 500, 9, 5])$$, 'report views');
reset role;
select results_eq($$select post_id, seconds from public.pet_post_views$$, $$values (pg_temp.p(1), 123)$$,
  'added up and capped; own and unknown posts ignored');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(pg_temp.feed('friends'), '2,4,3,8,1', 'the seen post goes to the end');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select public.record_post_views(array[pg_temp.p(1)], array[30])$$, 'stranger reports a friends-only post');
reset role;
select is((select count(*) from public.pet_post_views), 1::bigint, 'but nothing is stored');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.record_post_views(array[pg_temp.p(1)], array[1, 2])$$, 'Too many posts%', 'lengths must match');
select throws_like($$select public.record_post_views(array_fill(pg_temp.p(1), array[51]), array_fill(1, array[51]))$$, 'Too many posts%', 'at most 50');

-- People and long views; a chosen animal still wins.
reset role;
insert into public.pet_post_comments(post_id, author_id, body)
select pg_temp.p(7), 'a0000000-0000-0000-0000-00000000000a', 'Lucu ' || i from generate_series(1, 10) i;
delete from public.pet_post_comments; -- popularity of 7 must not matter below
insert into public.pet_post_likes(post_id, user_id) values (pg_temp.p(4), 'a0000000-0000-0000-0000-00000000000a');
select is((select round(weight, 4) from private.owner_interest('a0000000-0000-0000-0000-00000000000a')), round(1 / 30.0, 4), 'one reaction to E');
select is((select weight > 0 from private.species_interest('a0000000-0000-0000-0000-00000000000a') where species = 'Cat'), true, 'long view of a cat counts');
select ok((select max(weight) from private.species_interest('a0000000-0000-0000-0000-00000000000a'))
  + (select max(weight) from private.owner_interest('a0000000-0000-0000-0000-00000000000a')) < 1, 'learned < chosen');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.set_feed_preferences(array['Bird'], array['Cat'])$$, 'choose');
select is(pg_temp.feed('explore'), '7,5,6', 'liked bird first');
select is(pg_temp.feed('friends'), '4,8', 'disliked cat stays hidden');
select lives_ok($$select public.set_feed_preferences('{}', '{}')$$, 'reset choice');

-- Switch.
select is(public.my_feed_learning(), true, 'on by default');
select lives_ok($$select public.set_feed_learning(false)$$, 'switch off');
select is(public.my_feed_learning(), false, 'off');
select lives_ok($$select public.record_post_views(array[pg_temp.p(2)], array[30])$$, 'reports are ignored');
select throws_like($$select public.set_feed_learning(null)$$, 'Invalid choice%', 'null refused');
reset role;
select is((select count(*) from public.pet_post_views where user_id = 'a0000000-0000-0000-0000-00000000000a'), 0::bigint, 'history deleted, nothing new stored');
select is((select sum(weight) from private.species_interest('a0000000-0000-0000-0000-00000000000a')), 0::numeric, 'no learning');
select is((select count(*) from private.owner_interest('a0000000-0000-0000-0000-00000000000a')), 0::bigint, 'no learning about people');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(pg_temp.feed('friends'), '1,4,2,3,8', 'order without history');

-- Old views are purged.
select lives_ok($$select public.set_feed_learning(true)$$, 'switch on');
reset role;
insert into public.pet_post_views(user_id, post_id, seconds, viewed_at) values
  ('e0000000-0000-0000-0000-00000000000e', pg_temp.p(5), 9, now() - interval '61 days');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.record_post_views(array[pg_temp.p(5)], array[4])$$, 'next report');
reset role;
select is((select count(*) from public.pet_post_views), 1::bigint, 'older than 60 days removed');
select * from finish();
rollback;
