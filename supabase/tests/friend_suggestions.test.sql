-- 046: friend requests from a public post, suggestions with pets and likes.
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
create function pg_temp.id(c text) returns uuid language sql immutable as
  $$select ('a0000000-0000-0000-0000-00000000000' || c)::uuid$$;
create function pg_temp.names() returns text language sql as
  $$select coalesce(string_agg(display_name, ',' order by n), '') from public.friend_suggestions() with ordinality
      as t(user_id, display_name, avatar_path, pets, likes, shared, n)$$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A = me (dog). B public dog post. C public cat post. D friends-only post.
-- E public post, hidden. F blocked me. 1 public post without a pet.
insert into auth.users(id, email) select pg_temp.id(c), c || '@example.test'
  from unnest(array['a','b','c','d','e','f','1']) c;
insert into public.profiles(id, display_name) select pg_temp.id(c), upper(c) from unnest(array['a','b','c','d','e','f','1']) c
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set avatar_path = id || '/avatar/1.jpg', bio = 'rahasia';
insert into public.pets(id, owner_id, name, species, photo_path)
select ('b0000000-0000-0000-0000-00000000000' || c)::uuid, pg_temp.id(c), 'Pet ' || c, s, pg_temp.id(c) || '/pets/1.jpg'
  from (values ('a','Dog'),('b','Dog'),('c','Cat'),('d','Dog'),('e','Dog'),('f','Dog')) v(c, s);
insert into public.pets(owner_id, name, species, photo_path)
  values (pg_temp.id('b'), 'Rahasia', 'Bird', pg_temp.id('b') || '/pets/2.jpg');
insert into public.pet_posts(owner_id, pet_id, kind, media_path, visibility, created_at, hidden_at)
select pg_temp.id(c), case when c <> '1' then ('b0000000-0000-0000-0000-00000000000' || c)::uuid end, 'photo',
       pg_temp.id(c) || '/p/1.jpg', v, now() - h * interval '1 hour', case when c = 'e' then now() end
  from (values ('b','public',9),('c','public',1),('d','friends',1),('e','public',1),('f','public',1),('1','public',1)) t(c, v, h);
insert into public.blocks(blocker, blocked) values (pg_temp.id('f'), pg_temp.id('a'));
insert into public.feed_preferences(user_id, species, preference) values
  (pg_temp.id('b'), 'Fish', 1), (pg_temp.id('b'), 'Reptile', -1), (pg_temp.id('d'), 'Dog', 1);

select ok(not has_function_privilege('anon', f, 'execute'), 'anon cannot call ' || f)
  from unnest(array['public.my_suggest_pets()', 'public.set_suggest_pets(boolean,text)', 'public.can_read_suggested_photo(text)',
    'public.request_connection(uuid)', 'public.closed_profile(uuid)', 'public.friend_suggestions(int)']) f;
select ok(not has_function_privilege('authenticated', 'private.open_to_requests(uuid,uuid)', 'execute'), 'helper not callable');

-- Suggestions without any opt-in: public posts only.
select pg_temp.act(pg_temp.id('a'));
select is(pg_temp.names(), 'B,C', 'same animal first; no friends-only, hidden, blocked or petless posts');
select results_eq($$select avatar_path, pets, likes, shared from public.friend_suggestions(1)$$,
  $$select null::text, jsonb_build_array(jsonb_build_object('name', 'Pet b', 'species', 'Dog',
      'cover_path', pg_temp.id('b') || '/p/1.jpg')), '{}'::text[], '{Dog}'::text[]$$,
  'only the pet in the public post, no profile photo, pet photo or favourite animals');
select is((select shared from public.friend_suggestions() where display_name = 'C'), '{}'::text[], 'nothing in common');
select ok(not public.can_read_suggested_photo(pg_temp.id('b') || '/avatar/1.jpg'), 'profile photo closed');
select public.set_feed_preferences('{}', '{Cat}');
select is(pg_temp.names(), 'B', 'disliked animals are left out');
select public.set_feed_preferences('{Cat}', '{}');
select is(pg_temp.names(), 'C,B', 'liked animals first');

-- Closed profile and request from a public post.
select throws_like($$select * from public.owner_profile(pg_temp.id('b'))$$, 'Profile not available%', 'profile closed');
select is((select display_name || ':' || connection from public.closed_profile(pg_temp.id('b'))), 'B:none', 'name and button');
select is((select count(*)::int from unnest(array['a','d','e','f']) c, public.closed_profile(pg_temp.id(c))), 0,
  'nothing for myself, friends-only, hidden or blocked');
select throws_like(format('select public.request_connection(%L)', pg_temp.id(c)), 'Profile not available%', 'no request to ' || c)
  from unnest(array['d','e','f']) c;
select is(public.request_connection(pg_temp.id('1')), 'pending', 'a poster without a pet can be asked');
select is(public.request_connection(pg_temp.id('b')), 'pending', 'request sent');
select is((select connection from public.closed_profile(pg_temp.id('b'))), 'pending_sent', 'shown as sent');
select throws_like($$select * from public.owner_profile(pg_temp.id('b'))$$, 'Profile not available%', 'still closed while pending');
select is(pg_temp.names(), 'C', 'no longer suggested');
select pg_temp.act(pg_temp.id('b'));
select is((select connection from public.closed_profile(pg_temp.id('a'))), null, 'A has nothing public');
select is(pg_temp.names(), 'F,C', 'the receiver does not get the sender as a suggestion');
select public.respond_connection(pg_temp.id('a'), false);
select pg_temp.act(pg_temp.id('a'));
select is((select connection from public.closed_profile(pg_temp.id('b'))), 'pending_sent', 'a decline is not revealed');
select is(pg_temp.names(), 'C', 'nor suggested again');

-- Opt-in.
select pg_temp.act(pg_temp.id('d'));
select is(public.my_suggest_pets(), false, 'off by default');
select throws_like($$select public.set_suggest_pets(true, ' ')$$, 'Invalid choice%', 'consent version required');
select lives_ok($$select public.set_suggest_pets(true, 'v')$$, 'D opts in');
select lives_ok($$select public.set_suggest_pets(true, 'v')$$, 'again: no change');
select is(public.my_suggest_pets(), true, 'on');
select pg_temp.act(pg_temp.id('a'));
select results_eq($$select avatar_path, pets, likes, shared from public.friend_suggestions() where display_name = 'D'$$,
  $$select pg_temp.id('d') || '/avatar/1.jpg', jsonb_build_array(jsonb_build_object('name', 'Pet d', 'species', 'Dog',
      'photo_path', pg_temp.id('d') || '/pets/1.jpg')), '{Dog}'::text[], '{Dog}'::text[]$$,
  'photo, pets and likes, but not the friends-only post');
select ok(public.can_read_suggested_photo(pg_temp.id('d') || '/avatar/1.jpg'), 'profile photo open');
select ok(public.can_read_suggested_photo(pg_temp.id('d') || '/pets/1.jpg'), 'pet photo open');
select ok(not public.can_read_suggested_photo(pg_temp.id('d') || '/pets/9.jpg'), 'other files closed');
select throws_like($$select * from public.owner_profile(pg_temp.id('d'))$$, 'Profile not available%', 'profile still closed');
select is(public.request_connection(pg_temp.id('d')), 'pending', 'can be asked');
reset role;
select is((select count(*)::int from private.consent_log where purpose = 'friend_suggestions'), 1, 'consent recorded once');
insert into public.blocks(blocker, blocked) values (pg_temp.id('d'), pg_temp.id('a'));
select pg_temp.act(pg_temp.id('a'));
select ok(not public.can_read_suggested_photo(pg_temp.id('d') || '/avatar/1.jpg'), 'blocked: photo closed');

reset role;
update private.settings set value = 1 where key = 'max_friend_suggestions_per_hour';
delete from private.rate_events;
select pg_temp.act(pg_temp.id('a'));
select lives_ok($$select * from public.friend_suggestions()$$, 'first request');
select throws_ok($$select * from public.friend_suggestions()$$, null, null, 'limit reached');

select * from finish();
rollback;
