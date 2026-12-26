-- 0.6.1 pet photo/video posts (migration 014): who can see, upload checks,
-- quota, likes, comments, reports/auto-hide, storage policies, deletion.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- The animal check of 028 has its own test (photo_animal_check.test.sql).
update private.settings set value = 0 where key = 'post_photo_check';
-- Report trust (015) is covered in post_upload_limits.test.sql; here every
-- test account counts as a trusted reporter.
update private.settings set value = 0 where key in ('report_trust_min_days', 'report_trust_require_pet');

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.obj(p_name text, p_size bigint, p_mime text, p_age interval default '0') returns void
language sql as $$
  insert into storage.objects(bucket_id, name, metadata, created_at)
  values ('pet-posts', p_name, jsonb_build_object('size', p_size, 'mimetype', p_mime), now() - p_age)
$$;
create function pg_temp.post(k text) returns uuid language sql security definer as $$
  select id from public.pet_posts where kind = k order by created_at limit 1 $$;
create function pg_temp.post_cap(c text) returns uuid language sql security definer as $$
  select id from public.pet_posts where caption = c limit 1 $$;
create function pg_temp.comment1() returns uuid language sql security definer as $$
  select id from public.pet_post_comments limit 1 $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A = owner; B, E, F = A's friends; C = stranger; D = blocked by A.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('d0000000-0000-0000-0000-00000000000d', 'd@example.test'),
  ('e0000000-0000-0000-0000-00000000000e', 'e@example.test'),
  ('f0000000-0000-0000-0000-00000000000f', 'f@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'), ('b0000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c0000000-0000-0000-0000-00000000000c', 'Cici'), ('d0000000-0000-0000-0000-00000000000d', 'Dodi'),
  ('e0000000-0000-0000-0000-00000000000e', 'Eka'), ('f0000000-0000-0000-0000-00000000000f', 'Fani')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(id, owner_id, name, species) values
  ('aa000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-00000000000a', 'Mochi', 'Cat'),
  ('bb000000-0000-0000-0000-0000000000b1', 'b0000000-0000-0000-0000-00000000000b', 'Bruno', 'Dog');
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted'),
  ('e0000000-0000-0000-0000-00000000000e', 'a0000000-0000-0000-0000-00000000000a', 'accepted'),
  ('a0000000-0000-0000-0000-00000000000a', 'f0000000-0000-0000-0000-00000000000f', 'accepted');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d');

-- Files "uploaded" through the Storage API (metadata as Supabase stores it).
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/1.jpg', 400000, 'image/jpeg');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/2.mp4', 9000000, 'video/mp4');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/t/2.jpg', 60000, 'image/jpeg');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/big.jpg', 5000000, 'image/jpeg');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/huge.mp4', 30000000, 'video/mp4');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/fake.jpg', 300000, 'video/mp4');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/3.mp4', 5000000, 'video/mp4');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/old-orphan.jpg', 1000, 'image/jpeg', '2 hours');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/new-orphan.jpg', 1000, 'image/jpeg');

-- 0. Direct table access is closed; anon cannot call the RPCs.
select ok(not has_table_privilege('authenticated', 'public.pet_posts', 'select'), 'pet_posts not readable directly');
select ok(not has_table_privilege('authenticated', 'public.pet_posts', 'insert'), 'pet_posts not writable directly');
select ok(not has_table_privilege('authenticated', 'public.pet_post_reports', 'select'), 'reports not readable directly');
select ok(not has_function_privilege('anon', 'public.create_pet_post(uuid,text,text,text,text,numeric,text)', 'execute'), 'anon cannot post');
select ok(not has_function_privilege('anon', 'public.profile_posts(uuid,timestamptz,integer,uuid,text)', 'execute'), 'anon cannot read posts'); -- 5 args since 018
select ok(not has_function_privilege('authenticated', 'private.can_see_post(uuid,uuid)', 'execute'), 'private helper not callable');
select is((select public from storage.buckets where id = 'pet-posts'), false, 'bucket is private');
select is((select file_size_limit from storage.buckets where id = 'pet-posts'), 20971520::bigint, 'bucket max file 20 MB');

-- 1. Creating posts: checks.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/1.jpg', null, '  Mochi tidur  ')$$, 'photo post created');
select is((select caption from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 'Mochi tidur', 'caption trimmed');
select lives_ok($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'video',
  'a0000000-0000-0000-0000-00000000000a/p/2.mp4', 'a0000000-0000-0000-0000-00000000000a/t/2.jpg', 'Lari', 12)$$,
  'video post with cover created');
select throws_like($$select public.create_pet_post('bb000000-0000-0000-0000-0000000000b1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/3.mp4')$$, 'Choose one of your pets%', 'cannot tag someone else''s pet');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'b0000000-0000-0000-0000-00000000000b/p/x.jpg')$$, 'Invalid file%', 'path outside own folder refused');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/missing.jpg')$$, 'Upload not found%', 'file must really be uploaded');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/fake.jpg')$$, 'Photo must be JPEG%', 'photo must be a JPEG');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/big.jpg')$$, 'Photo too large%', 'photo > 3 MB refused');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'video',
  'a0000000-0000-0000-0000-00000000000a/p/huge.mp4')$$, 'Video too large%', 'video > 20 MB refused');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'video',
  'a0000000-0000-0000-0000-00000000000a/p/3.mp4', null, null, 45)$$, 'Video too long%', 'video > 30 s refused');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/1.jpg')$$, 'File already posted%', 'same file cannot be posted twice');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/new-orphan.jpg', null, repeat('x', 501))$$, 'Caption max 500%', 'caption max 500');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'sticker',
  'a0000000-0000-0000-0000-00000000000a/p/new-orphan.jpg')$$, 'Invalid post type%', 'unknown type refused');
reset role;

-- 2. Quota and budget.
update private.settings set value = 9 where key = 'max_post_storage_mb_user';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'video',
  'a0000000-0000-0000-0000-00000000000a/p/3.mp4', null, null, 10)$$, 'Your storage for posts is full%', 'per-account quota enforced');
reset role;
update private.settings set value = 150 where key = 'max_post_storage_mb_user';
update private.settings set value = 10 where key = 'max_post_storage_mb_total';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'video',
  'a0000000-0000-0000-0000-00000000000a/p/3.mp4', null, null, 10)$$, 'Kumpaw storage is temporarily full%', 'project budget enforced');
reset role;
update private.settings set value = 700 where key = 'max_post_storage_mb_total';
update private.settings set value = 1 where key = 'max_video_posts_per_day';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'video',
  'a0000000-0000-0000-0000-00000000000a/p/3.mp4', null, null, 10)$$, 'Rate limit reached%', 'video posts per day limited');
reset role;
update private.settings set value = 5 where key = 'max_video_posts_per_day';
select is((select sum(size_bytes) from public.pet_posts), 9460000::numeric, 'sizes taken from storage metadata (photo + video + cover)');

-- 3. Who can see.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 2::bigint, 'friend sees the grid');
select is((select pet_name from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where kind = 'photo'), 'Mochi', 'post tagged with pet');
select is((select posts from public.profile_post_stats('a0000000-0000-0000-0000-00000000000a')), 2::bigint, 'post count');
select is((select friends from public.profile_post_stats('a0000000-0000-0000-0000-00000000000a')), 3::bigint, 'friend count');
select is((select count(*) from public.pet_feed() where owner_name = 'Ana'), 2::bigint, 'friend''s feed shows the posts');
select ok(public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/2.mp4'), 'friend may download the video');
select ok(public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/t/2.jpg'), 'friend may download the cover');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/3.mp4'), 'unposted file not readable by others');
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 0::bigint, 'stranger far away sees no friends-only posts');
select is((select posts from public.profile_post_stats('a0000000-0000-0000-0000-00000000000a')), 0::bigint, 'stranger stats count nothing hidden from them');
select is((select count(*) from public.explore_posts()), 0::bigint, 'nothing public yet');
select is((select count(*) from public.pet_feed() where owner_name = 'Ana'), 0::bigint, 'stranger feed empty');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/1.jpg'), 'stranger cannot download');
select throws_like($$select public.toggle_post_like(pg_temp.post('photo'))$$, 'Post not found%', 'stranger cannot like');
select throws_like($$select public.add_post_comment(pg_temp.post('photo'), 'hai')$$, 'Post not found%', 'stranger cannot comment');
reset role;
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select throws_like($$select * from public.profile_posts('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'blocked user cannot see');
select is((select count(*) from public.explore_posts()), 0::bigint, 'blocked user: nothing in Jelajah');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/1.jpg'), 'blocked user cannot download');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', 'b0000000-0000-0000-0000-00000000000b', 'role', 'authenticated', 'is_anonymous', true)::text, true);
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/1.jpg'), 'anonymous session cannot download');

-- 3b. Public posts ("Jelajah").
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/p/pub.jpg', 200000, 'image/jpeg');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/pub.jpg', null, null, null, 'everyone')$$, 'Invalid visibility%', 'unknown visibility refused');
select lives_ok($$select public.create_pet_post('aa000000-0000-0000-0000-0000000000a1', 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/pub.jpg', null, 'Halo semua', null, 'public')$$, 'public post created');
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select caption from public.explore_posts()), 'Halo semua', 'stranger sees the public post in Jelajah');
select is((select visibility from public.explore_posts()), 'public', 'visibility returned');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 1::bigint, 'stranger sees only the public post on the profile');
select ok(public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/pub.jpg'), 'stranger may download the public photo');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/1.jpg'), 'but not the friends-only photo');
select lives_ok($$select public.toggle_post_like(pg_temp.post_cap('Halo semua'))$$, 'stranger can like a public post');
select lives_ok($$select public.add_post_comment(pg_temp.post_cap('Halo semua'), 'Gemas!')$$, 'stranger can comment on a public post');
reset role;
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/pub.jpg'), 'blocked user cannot download the public photo');
select throws_like($$select public.toggle_post_like(pg_temp.post_cap('Halo semua'))$$, 'Post not found%', 'blocked user cannot like a public post');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.pet_feed() where owner_name = 'Ana'), 3::bigint, 'friend feed has friends-only and public posts');
reset role;
-- Owner switches it back to friends only.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.update_pet_post(pg_temp.post_cap('Halo semua'), 'Halo semua', 'friends')$$, 'owner makes it friends-only');
select throws_like($$select public.update_pet_post(pg_temp.post_cap('Halo semua'), 'x', 'world')$$, 'Invalid visibility%', 'bad visibility on update refused');
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.explore_posts()), 0::bigint, 'gone from Jelajah');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/pub.jpg'), 'stranger can no longer download');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.update_pet_post(pg_temp.post_cap('Halo semua'), 'Halo semua', 'public')$$, 'public again');
reset role;
-- Public posts hide after 2 reporters.
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select public.report_pet_post(pg_temp.post_cap('Halo semua'), 'not_pet')$$, 'public report 1');
reset role;
select is((select hidden_at from public.pet_posts where caption = 'Halo semua'), null, 'one report: still visible');
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select lives_ok($$select public.report_pet_post(pg_temp.post_cap('Halo semua'), 'spam')$$, 'public report 2');
reset role;
select is((select hidden_at from public.pet_posts where caption = 'Halo semua'), null, '2 spam/not-pet reports: still visible (015)');
select pg_temp.act('f0000000-0000-0000-0000-00000000000f');
select lives_ok($$select public.report_pet_post(pg_temp.post_cap('Halo semua'), 'spam')$$, 'public report 3');
reset role;
select isnt((select hidden_at from public.pet_posts where caption = 'Halo semua'), null, 'public post hidden after 3 reporters');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.explore_posts()), 0::bigint, 'hidden public post gone from Jelajah');
reset role;
-- Remove it so later counts stay as before.
delete from public.pet_posts where caption = 'Halo semua';
delete from public.pet_post_reports;
delete from public.reports;
delete from private.rate_events where action = 'report';

-- 4. Storage write policies.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_like($$insert into storage.objects(bucket_id, name) values ('pet-posts', 'a0000000-0000-0000-0000-00000000000a/p/evil.jpg')$$,
  '%row-level security%', 'cannot upload into another account''s folder');
select throws_like($$insert into storage.objects(bucket_id, name) values ('pet-posts', 'b0000000-0000-0000-0000-00000000000b/x/evil.jpg')$$,
  '%row-level security%', 'only p/ and t/ subfolders');
select lives_ok($$insert into storage.objects(bucket_id, name) values ('pet-posts', 'b0000000-0000-0000-0000-00000000000b/p/ok.jpg')$$,
  'own folder upload allowed');
reset role;

-- 5. Likes and comments.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is(public.toggle_post_like(pg_temp.post('photo')), true, 'like');
select is((select like_count from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where kind = 'photo'), 1::bigint, 'like counted');
select is((select liked_by_me from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where kind = 'photo'), true, 'liked_by_me');
select is(public.toggle_post_like(pg_temp.post('photo')), false, 'unlike');
select is(public.toggle_post_like(pg_temp.post('photo')), true, 'like again');
select lives_ok($$select public.add_post_comment(pg_temp.post('photo'), '  Lucu banget!  ')$$, 'friend comments');
select throws_like($$select public.add_post_comment(pg_temp.post('photo'), '   ')$$, 'Comment 1-300%', 'empty comment refused');
select is((select comment_count from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where kind = 'photo'), 1::bigint, 'comment counted');
select is((select body from public.post_comments(pg_temp.post('photo'))), 'Lucu banget!', 'comment trimmed');
reset role;
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select is((select can_delete from public.post_comments(pg_temp.post('photo'))), false, 'others cannot delete the comment');
select throws_like($$select public.delete_post_comment(pg_temp.comment1())$$, 'Comment not found%', 'third person cannot delete');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select can_delete from public.post_comments(pg_temp.post('photo'))), true, 'post owner can delete comments');
select lives_ok($$select public.delete_post_comment((select c.id from public.post_comments(pg_temp.post('photo')) c limit 1))$$, 'post owner deletes comment');
select is((select comment_count from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where kind = 'photo'), 0::bigint, 'comment gone');
select lives_ok($$select public.update_pet_post(pg_temp.post('photo'), 'Mochi bangun')$$, 'owner edits caption');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_like($$select public.update_pet_post(pg_temp.post('photo'), 'hack')$$, 'Post not found%', 'others cannot edit');
select throws_like($$select public.delete_pet_post(pg_temp.post('photo'))$$, 'Post not found%', 'others cannot delete');
reset role;

-- 6. Reports: pets-only rule, auto-hide after 3 reporters.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.report_pet_post(pg_temp.post('photo'), 'not_pet')$$, 'Invalid target%', 'cannot report own post');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_like($$select public.report_pet_post(pg_temp.post('photo'), 'boring')$$, 'Choose a reason%', 'category required');
select lives_ok($$select public.report_pet_post(pg_temp.post('photo'), 'not_pet', 'foto mobil')$$, 'report: not a pet');
select lives_ok($$select public.report_pet_post(pg_temp.post('photo'), 'not_pet')$$, 'same reporter again counts once');
reset role;
select is((select count(*) from public.pet_post_reports), 1::bigint, 'one reporter recorded');
select is((select count(*) from public.reports where reason like '[pet post %] not_pet%'), 2::bigint, 'also in the general report log');
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select lives_ok($$select public.report_pet_post(pg_temp.post('photo'), 'not_pet')$$, 'second reporter');
reset role;
select is((select hidden_at from public.pet_posts where kind = 'photo'), null, 'still visible after 2 not_pet reports');
select pg_temp.act('f0000000-0000-0000-0000-00000000000f');
select lives_ok($$select public.report_pet_post(pg_temp.post('photo'), 'spam')$$, 'third reporter');
reset role;
select isnt((select hidden_at from public.pet_posts where kind = 'photo'), null, 'hidden after 3 reporters');
select is((select count(*) from private.pet_posts_review), 1::bigint, 'in the admin review queue');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 1::bigint, 'hidden post gone for friends');
select is((select count(*) from public.pet_feed() where kind = 'photo'), 0::bigint, 'hidden post gone from feed');
select ok(not public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/1.jpg'), 'hidden file not downloadable');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select hidden from public.profile_posts('a0000000-0000-0000-0000-00000000000a') where kind = 'photo'), true, 'owner still sees it, marked hidden');
select ok(public.can_read_post_media('a0000000-0000-0000-0000-00000000000a/p/1.jpg'), 'owner can still open own file');
reset role;
-- Serious categories hide after 2.
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$select public.report_pet_post(pg_temp.post('video'), 'animal_cruelty')$$, 'cruelty report 1');
reset role;
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select lives_ok($$select public.report_pet_post(pg_temp.post('video'), 'animal_cruelty')$$, 'cruelty report 2');
reset role;
select isnt((select hidden_at from public.pet_posts where kind = 'video'), null, 'cruelty/nudity hidden after 2');

-- 7. Delete, orphans, account deletion.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select results_eq($$select * from public.my_orphan_post_media()$$,
  $$values ('a0000000-0000-0000-0000-00000000000a/p/old-orphan.jpg'::text)$$, 'only own unposted files older than 1 h');
select set_eq($$select * from public.delete_pet_post(pg_temp.post('video'))$$,
  $$values ('a0000000-0000-0000-0000-00000000000a/p/2.mp4'::text), ('a0000000-0000-0000-0000-00000000000a/t/2.jpg')$$,
  'delete returns files to remove');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 1::bigint, 'post deleted');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.my_orphan_post_media()), 0::bigint, 'orphan list is per account');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.delete_my_account()$$, 'account deleted');
reset role;
select is((select count(*) from public.pet_posts), 0::bigint, 'posts removed with the account');
select is((select count(*) from public.pet_post_likes), 0::bigint, 'likes removed with the post');
select is((select count(*) from public.pet_post_reports), 0::bigint, 'post reports removed with the post');

select * from finish();
rollback;
