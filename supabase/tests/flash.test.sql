-- 0.6.5 (migration 018): Flash (quick camera photos for friends, gone after
-- opening or 24 h) and the profile grid filters.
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
create function pg_temp.up(p_name text, p_size bigint default 300000, p_mime text default 'image/jpeg') returns void
language sql as $$
  insert into storage.objects(bucket_id, name, metadata)
  values ('flash', p_name, jsonb_build_object('size', p_size, 'mimetype', p_mime))
$$;
-- Can the current user read the file (storage SELECT policy)?
create function pg_temp.can_read(p_name text) returns boolean language sql as $$
  select exists (select 1 from storage.objects o where o.bucket_id = 'flash' and o.name = p_name)
$$;
create function pg_temp.fid(cap text) returns uuid language sql security definer as $f$
  select id from public.flashes where caption = cap limit 1 $f$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A = owner; B, C = friends; X = stranger; K = friend who is blocked by A.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('90000000-0000-0000-0000-000000000009', 'x@example.test'),
  ('d0000000-0000-0000-0000-00000000000d', 'k@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'),
  ('b0000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c0000000-0000-0000-0000-00000000000c', 'Cici'),
  ('90000000-0000-0000-0000-000000000009', 'Xena'),
  ('d0000000-0000-0000-0000-00000000000d', 'Koko')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted'),
  ('c0000000-0000-0000-0000-00000000000c', 'a0000000-0000-0000-0000-00000000000a', 'accepted'),
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d', 'accepted'),
  ('a0000000-0000-0000-0000-00000000000a', '90000000-0000-0000-0000-000000000009', 'pending');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d');

-- 0. Structure and privileges
select has_table('public', 'flashes', 'flashes table');
select has_table('public', 'flash_views', 'flash_views table');
select has_table('public', 'flash_mutes', 'flash_mutes table');
select ok((select not public from storage.buckets where id = 'flash'), 'flash bucket is private');
select is((select file_size_limit from storage.buckets where id = 'flash'), 1048576::bigint, '1 MB per Flash photo');
select is((select allowed_mime_types from storage.buckets where id = 'flash'), array['image/jpeg'], 'JPEG only');
select ok(not has_table_privilege('authenticated', 'public.flashes', 'select'), 'no direct table reads');
select ok(not has_table_privilege('authenticated', 'public.flash_views', 'insert'), 'no direct view inserts');
select ok(not has_function_privilege('anon', 'public.create_flash(text, text)', 'execute'), 'anon cannot send Flash');
select ok(not has_function_privilege('authenticated', 'public.admin_flash_cleanup(int)', 'execute'), 'users cannot run the global cleanup');
select ok(has_function_privilege('service_role', 'public.admin_flash_cleanup(int)', 'execute'), 'service role can');

-- 1. Upload rules (storage INSERT policy)
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/f/1.jpg')$$, 'owner uploads into own f/ folder');
select throws_like($$select pg_temp.up('b0000000-0000-0000-0000-00000000000b/f/1.jpg')$$, '%row-level security%', 'not into someone else''s folder');
select throws_like($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/p/1.jpg')$$, '%row-level security%', 'only the f/ folder');
select lives_ok($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/f/2.jpg')$$, 'second pending file');
select lives_ok($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/f/3.jpg')$$, 'third pending file');
select throws_like($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/f/4.jpg')$$, '%row-level security%', 'fourth unattached file refused (flash_pending_max 3)');

-- 2. Sending
select throws_like($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/nope.jpg', null)$$, '%Upload not found%', 'file must exist');
select throws_like($$select public.create_flash('b0000000-0000-0000-0000-00000000000b/f/1.jpg', null)$$, '%Invalid file%', 'only own files');
select throws_like($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/1.jpg', repeat('x', 101))$$, '%max 100%', 'caption max 100');
select throws_like($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/1.jpg', 'dasar anjing')$$, '%kata kasar%', 'profanity filter on captions');
select lives_ok($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/1.jpg', 'Satu')$$, 'Flash sent');
select throws_like($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/1.jpg', 'Lagi')$$, '%already sent%', 'same file only once');
select lives_ok($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/2.jpg', 'Dua')$$, 'second Flash');
select lives_ok($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/f/4.jpg')$$, 'pending slot freed after sending');
select ok((select expires_at between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute'
             from public.my_flashes() where caption = 'Satu'), 'expires after 24 h');
select is((select count(*) from public.my_flashes()), 2::bigint, 'owner archive lists both');
select ok(pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/1.jpg'), 'owner can read own file');
reset role;

-- Too large / not JPEG (inserted as service, then attached by the owner).
insert into storage.objects(bucket_id, name, metadata) values
  ('flash', 'a0000000-0000-0000-0000-00000000000a/f/big.jpg', '{"size": 2000000, "mimetype": "image/jpeg"}'),
  ('flash', 'a0000000-0000-0000-0000-00000000000a/f/v.mp4', '{"size": 2000, "mimetype": "video/mp4"}');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/big.jpg', null)$$, '%too large%', 'max 1 MB');
select throws_like($$select public.create_flash('a0000000-0000-0000-0000-00000000000a/f/v.mp4', null)$$, '%JPEG%', 'photos only');
reset role;
delete from storage.objects where name in ('a0000000-0000-0000-0000-00000000000a/f/big.jpg', 'a0000000-0000-0000-0000-00000000000a/f/v.mp4');

-- 3. Who sees it (same transaction = same now(): make "Satu" older)
update public.flashes set created_at = created_at - interval '1 minute' where caption = 'Satu';
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select unseen from public.flash_tray() where owner_id = 'a0000000-0000-0000-0000-00000000000a'), 2::bigint, 'friend B sees 2 new Flash in the tray');
select is((select owner_name from public.flash_tray() limit 1), 'Ana', 'tray shows the owner name');
select is((select count(*) from public.friend_flashes('a0000000-0000-0000-0000-00000000000a')), 2::bigint, 'friend lists them');
select is((select caption from public.friend_flashes('a0000000-0000-0000-0000-00000000000a') limit 1), 'Satu', 'oldest first');
select ok(pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/1.jpg'), 'friend may load the photo before opening');
select is((select unseen from public.flash_status('a0000000-0000-0000-0000-00000000000a')), 2::bigint, 'profile ring: 2 unseen');
select pg_temp.act('90000000-0000-0000-0000-000000000009');
select is((select count(*) from public.flash_tray()), 0::bigint, 'stranger (pending request) sees nothing');
select is((select count(*) from public.friend_flashes('a0000000-0000-0000-0000-00000000000a')), 0::bigint, 'stranger cannot list');
select ok(not pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/1.jpg'), 'stranger cannot load the file');
select throws_like($$select public.open_flash(pg_temp.fid('Satu'))$$, '%not available%', 'stranger cannot open');
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select is((select count(*) from public.flash_tray()), 0::bigint, 'blocked friend sees nothing');
select ok(not pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/1.jpg'), 'blocked friend cannot load the file');
select throws_like($$select public.open_flash(pg_temp.fid('Satu'))$$, '%not available%', 'blocked friend cannot open');

-- 4. Opening: gone after viewing
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is(public.open_flash(pg_temp.fid('Satu')), 'a0000000-0000-0000-0000-00000000000a/f/1.jpg', 'open returns the file path');
select ok(pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/1.jpg'), 'still loadable during the grace period');
select is((select count(*) from public.friend_flashes('a0000000-0000-0000-0000-00000000000a')), 1::bigint, 'opened Flash leaves the list');
select is((select unseen from public.flash_tray()), 1::bigint, 'tray count drops');
select lives_ok($$select public.open_flash(pg_temp.fid('Satu'))$$, 'reopening within the grace period is fine (picture still loading)');
select throws_like($$select public.react_flash(pg_temp.fid('Dua'), 'love')$$, '%Open the Flash first%', 'cannot react before opening');
select lives_ok($$select public.react_flash(pg_temp.fid('Satu'), 'love')$$, 'react with love');
select throws_like($$select public.react_flash(pg_temp.fid('Satu'), 'angry')$$, '%Invalid reaction%', 'only the five reactions');
reset role;
update public.flash_views set viewed_at = now() - interval '11 minutes';
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select ok(not pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/1.jpg'), 'after the grace period the file is gone for the friend');
select throws_like($$select public.open_flash(pg_temp.fid('Satu'))$$, '%already seen%', 'cannot open again');
select ok(pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/2.jpg'), 'unopened one still loadable');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select unseen from public.flash_tray()), 2::bigint, 'friend C still has both (views are per friend)');

-- 5. Owner: viewers and reactions
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select views from public.my_flashes() where caption = 'Satu'), 1::bigint, 'owner sees 1 view');
select is((select reactions from public.my_flashes() where caption = 'Satu'), 1::bigint, 'and 1 reaction');
select is((select display_name || ':' || reaction from public.flash_viewers(pg_temp.fid('Satu'))), 'Budi:love', 'who saw it and how they reacted');
select is((select count(*) from public.flash_tray()), 0::bigint, 'own Flash not in own tray');
select throws_like($$select public.open_flash(pg_temp.fid('Satu'))$$, '%not available%', 'owner does not "open" own Flash');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_like($$select * from public.flash_viewers(pg_temp.fid('Satu'))$$, '%not found%', 'only the owner sees viewers');
select throws_like($$select public.delete_flash(pg_temp.fid('Dua'))$$, '%not found%', 'friend cannot delete');

-- 6. Mute
select lives_ok($$select public.set_flash_mute('a0000000-0000-0000-0000-00000000000a', true)$$, 'B mutes A');
select is((select count(*) from public.flash_tray()), 0::bigint, 'muted friend leaves the tray');
select ok((select muted from public.flash_status('a0000000-0000-0000-0000-00000000000a')), 'status says muted');
select lives_ok($$select public.set_flash_mute('a0000000-0000-0000-0000-00000000000a', false)$$, 'unmute');
select is((select count(*) from public.flash_tray()), 1::bigint, 'back in the tray');
select throws_like($$select public.set_flash_mute('b0000000-0000-0000-0000-00000000000b', true)$$, '%Invalid target%', 'cannot mute yourself');

-- 7. Expiry after 24 h; archive and cleanup
reset role;
update public.flashes set created_at = now() - interval '25 hours', expires_at = now() - interval '1 hour' where caption = 'Dua';
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select unseen from public.flash_tray()), 1::bigint, 'expired Flash no longer shown');
select ok(not pg_temp.can_read('a0000000-0000-0000-0000-00000000000a/f/2.jpg'), 'expired file not loadable for friends');
select throws_like($$select public.open_flash(pg_temp.fid('Dua'))$$, '%not available%', 'expired cannot be opened');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.my_flashes()), 2::bigint, 'still in the owner''s archive');
select is((select count(*) from public.my_flash_cleanup()), 0::bigint, 'nothing to clean yet (4.jpg is younger than 1 h)');
reset role;
update public.flashes set created_at = now() - interval '8 days', expires_at = now() - interval '7 days' where caption = 'Dua';
update storage.objects set created_at = now() - interval '2 hours' where name = 'a0000000-0000-0000-0000-00000000000a/f/4.jpg';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select set_eq($$select * from public.my_flash_cleanup()$$,
  array['a0000000-0000-0000-0000-00000000000a/f/2.jpg', 'a0000000-0000-0000-0000-00000000000a/f/4.jpg'],
  'cleanup returns the archived-out Flash and leftovers older than 1 h (3.jpg is new: may still be sending)');
select is((select count(*) from public.my_flashes()), 1::bigint, 'archived-out Flash row deleted');
reset role;
-- Global cleanup (service role)
insert into storage.objects(bucket_id, name, metadata, created_at) values
  ('flash', 'b0000000-0000-0000-0000-00000000000b/f/old.jpg', '{"size": 1000, "mimetype": "image/jpeg"}', now() - interval '2 days');
set local role service_role;
select ok('b0000000-0000-0000-0000-00000000000b/f/old.jpg' in (select * from public.admin_flash_cleanup(100)), 'global cleanup lists other users'' leftovers');
reset role;

-- 8. Delete (unsend)
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(public.delete_flash(pg_temp.fid('Satu')), 'a0000000-0000-0000-0000-00000000000a/f/1.jpg', 'owner deletes, gets the path back');
select is((select count(*) from public.my_flashes()), 0::bigint, 'gone from the archive');
reset role;
select is((select count(*) from public.flash_views), 0::bigint, 'views deleted with it');

-- 9. Budgets
update private.settings set value = 0 where key = 'max_flash_storage_mb_total';
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_like($$select pg_temp.up('c0000000-0000-0000-0000-00000000000c/f/1.jpg')$$, '%row-level security%', 'project budget full: upload refused');
reset role;
update private.settings set value = 100 where key = 'max_flash_storage_mb_total';
update private.settings set value = 0 where key = 'max_flash_storage_mb_user';
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_like($$select pg_temp.up('c0000000-0000-0000-0000-00000000000c/f/1.jpg')$$, '%row-level security%', 'account budget full: upload refused');
reset role;
update private.settings set value = 30 where key = 'max_flash_storage_mb_user';
update private.settings set value = 1 where key = 'max_flash_per_day';
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select pg_temp.up('c0000000-0000-0000-0000-00000000000c/f/1.jpg')$$, 'upload');
select lives_ok($$select pg_temp.up('c0000000-0000-0000-0000-00000000000c/f/2.jpg')$$, 'upload');
select lives_ok($$select public.create_flash('c0000000-0000-0000-0000-00000000000c/f/1.jpg', null)$$, 'first Flash of the day');
select throws_like($$select public.create_flash('c0000000-0000-0000-0000-00000000000c/f/2.jpg', null)$$, '%Rate limit%', 'daily limit');
reset role;

-- 10. Profile grid filters (pet "sorotan" circles, videos tab)
insert into public.pets(id, owner_id, name, species) values
  ('e1000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-00000000000a', 'Milo', 'Dog'),
  ('e2000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-00000000000a', 'Kiki', 'Cat');
insert into public.pet_posts(owner_id, pet_id, kind, media_path, visibility) values
  ('a0000000-0000-0000-0000-00000000000a', 'e1000000-0000-0000-0000-000000000001', 'photo', 'a0000000-0000-0000-0000-00000000000a/p/1.jpg', 'public'),
  ('a0000000-0000-0000-0000-00000000000a', 'e1000000-0000-0000-0000-000000000001', 'video', 'a0000000-0000-0000-0000-00000000000a/p/2.mp4', 'public'),
  ('a0000000-0000-0000-0000-00000000000a', 'e2000000-0000-0000-0000-000000000002', 'photo', 'a0000000-0000-0000-0000-00000000000a/p/3.jpg', 'public');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a')), 3::bigint, 'old call (3 args) still works');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a', null, 30, 'e1000000-0000-0000-0000-000000000001')), 2::bigint, 'filter by pet');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a', only_kind => 'video')), 1::bigint, 'videos only');
select is((select count(*) from public.profile_posts('a0000000-0000-0000-0000-00000000000a', null, 30, 'e2000000-0000-0000-0000-000000000002', 'video')), 0::bigint, 'both filters');
reset role;

-- 11. Account deletion removes Flash rows
delete from public.profiles where id = 'c0000000-0000-0000-0000-00000000000c';
select is((select count(*) from public.flashes where owner_id = 'c0000000-0000-0000-0000-00000000000c'), 0::bigint, 'Flash rows deleted with the account');

select * from finish();
rollback;
