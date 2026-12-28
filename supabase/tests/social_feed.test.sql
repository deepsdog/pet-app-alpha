-- 027 saved posts, comment replies/likes, hashtags, Activity.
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

-- A = owner; B, E = friends of A; C = stranger; D = blocked by A.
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
  ('e0000000-0000-0000-0000-00000000000e', 'a0000000-0000-0000-0000-00000000000a', 'accepted'),
  ('c0000000-0000-0000-0000-00000000000c', 'a0000000-0000-0000-0000-00000000000a', 'pending');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d');
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, visibility, caption, created_at) values
  ('f1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a1',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/1.jpg', 'friends', 'Pagi #KucingLucu #kucinglucu #x', now() - interval '2 hours'),
  ('f2000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-00000000000a', 'aa000000-0000-0000-0000-0000000000a1',
   'photo', 'a0000000-0000-0000-0000-00000000000a/p/2.jpg', 'public', 'Sore #kucinglucu dan #grooming_2', now() - interval '1 hour');

-- Privileges.
select ok(not has_table_privilege('authenticated', 'public.' || t, 'select'), t || ' not readable directly')
  from unnest(array['pet_post_saves', 'pet_post_comment_likes', 'pet_post_tags', 'activity_seen']) t;
select ok(not has_function_privilege('anon', f, 'execute'), 'anon cannot call ' || f)
  from unnest(array['public.posts_by_tag(text,timestamptz,int)', 'public.toggle_post_save(uuid)', 'public.saved_posts(timestamptz,int)',
    'public.post_comments(uuid)', 'public.add_post_comment(uuid,text,uuid)', 'public.toggle_comment_like(uuid)',
    'public.my_activity(timestamptz,int)', 'public.activity_unseen()', 'public.pet_post(uuid)', 'public.post_extras(uuid[])']) f;
select ok(not has_function_privilege('authenticated', 'private.activity_rows(uuid)', 'execute'), 'activity of others not callable');

-- Hashtags.
select results_eq($$select tag from public.pet_post_tags where post_id = 'f1000000-0000-0000-0000-000000000001'$$,
  array['kucinglucu'], 'lower case, once, 1-letter tag ignored');
select is((select count(*) from private.caption_tags(repeat('#aa ', 3) || (select string_agg('#tag' || i, ' ') from generate_series(1, 30) i))),
  10::bigint, 'at most 10 tags per post');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.posts_by_tag('#KucingLucu')), 2::bigint, 'friend finds friends-only and public post');
select is((select count(*) from public.posts_by_tag('kucing')), 0::bigint, 'whole tag only');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select results_eq($$select id from public.posts_by_tag('kucinglucu')$$, array['f2000000-0000-0000-0000-000000000002'::uuid],
  'stranger (even with a pending request) only finds the public post');
select results_eq($$select tag, posts from public.search_post_tags()$$,
  $$values ('grooming_2', 1::bigint), ('kucinglucu', 1::bigint)$$, 'popular tags count public posts only');
select results_eq($$select tag from public.search_post_tags('#Groom')$$, array['grooming_2'], 'prefix search');
select is((select count(*) from public.search_post_tags('%')), 0::bigint, 'no wildcard');
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select is((select count(*) from public.posts_by_tag('kucinglucu')), 0::bigint, 'blocked user finds nothing');
select is((select count(*) from public.search_post_tags()), 0::bigint, 'nor its tags');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.update_pet_post('f2000000-0000-0000-0000-000000000002', 'Sore #mandi')$$, 'edit caption');
select is((select count(*) from public.posts_by_tag('grooming_2')), 0::bigint, 'old tag gone after edit');
select is((select count(*) from public.posts_by_tag('mandi')), 1::bigint, 'new tag found');

-- Saved posts.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is(public.toggle_post_save('f1000000-0000-0000-0000-000000000001'), true, 'friend saves');
select is((select count(*) from public.saved_posts()), 1::bigint, 'in my saved list');
select is((select saved from public.post_extras(array['f1000000-0000-0000-0000-000000000001'::uuid])), true, 'marked as saved');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.saved_posts()), 0::bigint, 'owner does not see saves of others');
select is((select saved from public.post_extras(array['f1000000-0000-0000-0000-000000000001'::uuid])), false, 'saves are private');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
reset role;
delete from public.connections where sender = 'c0000000-0000-0000-0000-00000000000c';
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_like($$select public.toggle_post_save('f1000000-0000-0000-0000-000000000001')$$, 'Post not found%', 'stranger cannot save a friends-only post');
select throws_like($$select * from public.pet_post('f1000000-0000-0000-0000-000000000001')$$, 'Post not found%', 'nor open it by id');
select is((select count(*) from public.post_extras(array['f1000000-0000-0000-0000-000000000001'::uuid])), 0::bigint, 'nor its extras');
select is((select id from public.pet_post('f2000000-0000-0000-0000-000000000002')), 'f2000000-0000-0000-0000-000000000002'::uuid, 'public post by id');
select is(public.toggle_post_save('f2000000-0000-0000-0000-000000000002'), true, 'stranger saves a public post');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select public.update_pet_post('f2000000-0000-0000-0000-000000000002', 'Sore #mandi', 'friends');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.saved_posts()), 0::bigint, 'no longer public: gone from the saved list');
select is(public.toggle_post_save('f2000000-0000-0000-0000-000000000002'), false, 'can still be unsaved');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select public.update_pet_post('f2000000-0000-0000-0000-000000000002', 'Sore #mandi', 'public');

-- Comments: replies and likes.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
create temp table ids(k text primary key, id uuid);
grant all on ids to authenticated;
insert into ids select 'root', public.add_post_comment('f2000000-0000-0000-0000-000000000002', 'Lucu');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
insert into ids select 'reply', public.add_post_comment('f2000000-0000-0000-0000-000000000002', 'Setuju', (select id from ids where k = 'root'));
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
insert into ids select 'reply2', public.add_post_comment('f2000000-0000-0000-0000-000000000002', 'Makasih', (select id from ids where k = 'reply'));
select is((select parent_id from public.post_comments('f2000000-0000-0000-0000-000000000002') where body = 'Makasih'),
  (select id from ids where k = 'root'), 'reply to a reply joins the same thread');
select throws_like(format($$select public.add_post_comment('f1000000-0000-0000-0000-000000000001', 'x', %L)$$, (select id from ids where k = 'root')),
  'Comment not found%', 'parent must be on the same post');
select is((select comment_author || ': ' || comment_body from public.post_extras(array['f2000000-0000-0000-0000-000000000002'::uuid])),
  'Budi: Lucu', 'preview shows the newest top-level comment');
select is(public.toggle_comment_like((select id from ids where k = 'root')), true, 'like a comment');
select is((select like_count || ' ' || liked_by_me from public.post_comments('f2000000-0000-0000-0000-000000000002') where body = 'Lucu'), '1 true', 'counted');
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select throws_like(format('select public.toggle_comment_like(%L)', (select id from ids where k = 'root')), 'Comment not found%', 'blocked by the owner: cannot like');
-- E blocks B: B's comment and the replies below it disappear for E.
reset role;
insert into public.blocks(blocker, blocked) values ('e0000000-0000-0000-0000-00000000000e', 'b0000000-0000-0000-0000-00000000000b');
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select is((select count(*) from public.post_comments('f2000000-0000-0000-0000-000000000002')), 0::bigint, 'thread of a blocked user hidden');
select throws_like(format($$select public.add_post_comment('f2000000-0000-0000-0000-000000000002', 'x', %L)$$, (select id from ids where k = 'root')),
  'Comment not found%', 'cannot reply to a blocked user');

-- Activity. Owner A: comment by B, reply by C (to B, on A's post), reaction by B.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select public.react_post('f1000000-0000-0000-0000-000000000001', 'wow');
select results_eq($$select kind, actor_name from public.my_activity() order by 1, 2$$,
  $$values ('comment_like', 'Ana'), ('reply', 'Ana'), ('reply', 'Cici')$$, 'B: replies and a comment like');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select results_eq($$select kind, actor_name, reaction from public.my_activity() order by 1, 2$$,
  $$values ('comment', 'Budi', null), ('comment', 'Cici', null), ('reaction', 'Budi', 'wow')$$, 'A: comments and a reaction, own actions left out');
select is(public.activity_unseen(), 3, 'three new');
reset role;
insert into public.activity_seen values ('a0000000-0000-0000-0000-00000000000a', now() + interval '1 second')
  on conflict (user_id) do update set seen_at = excluded.seen_at;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(public.activity_unseen(), 0, 'none after opening');
select is((select bool_or(is_new) from public.my_activity()), false, 'rows no longer new');
select lives_ok('select public.mark_activity_seen()', 'mark as seen');
reset role;
insert into public.blocks(blocker, blocked) values ('b0000000-0000-0000-0000-00000000000b', 'a0000000-0000-0000-0000-00000000000a');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.my_activity() where actor_name = 'Budi'), 0::bigint, 'blocked user leaves the list');

-- Account deletion removes everything.
reset role;
delete from auth.users where id in ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.pet_post_saves) + (select count(*) from public.pet_post_comment_likes)
        + (select count(*) from public.pet_post_tags) + (select count(*) from public.activity_seen), 0::bigint, 'nothing left after account deletion');
select * from finish();
rollback;
