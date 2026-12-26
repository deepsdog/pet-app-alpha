-- 0.6.2 (migration 015): upload limits in the storage policy and trusted
-- reporters. Reproduces the QA findings of 2026-12-12.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- The animal check of 028 has its own test (photo_animal_check.test.sql).
update private.settings set value = 0 where key = 'post_photo_check';

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
-- Upload as the current user (goes through the storage INSERT policy).
create function pg_temp.up(p_name text, p_size bigint default 1000000, p_mime text default 'image/jpeg') returns void
language sql as $$
  insert into storage.objects(bucket_id, name, metadata)
  values ('pet-posts', p_name, jsonb_build_object('size', p_size, 'mimetype', p_mime))
$$;
create function pg_temp.milo() returns uuid language sql security definer as $f$
  select id from public.pet_posts where caption = 'Milo' limit 1 $f$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A = owner; S1, S2 = brand-new accounts; T1, T2, T3 = older accounts with pets; X = stranger.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('51000000-0000-0000-0000-000000000001', 's1@example.test'),
  ('52000000-0000-0000-0000-000000000002', 's2@example.test'),
  ('71000000-0000-0000-0000-000000000001', 't1@example.test'),
  ('72000000-0000-0000-0000-000000000002', 't2@example.test'),
  ('73000000-0000-0000-0000-000000000003', 't3@example.test'),
  ('90000000-0000-0000-0000-000000000009', 'x@example.test');
insert into public.profiles(id, display_name, created_at) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana', now() - interval '30 days'),
  ('51000000-0000-0000-0000-000000000001', 'Sybil Satu', now()),
  ('52000000-0000-0000-0000-000000000002', 'Sybil Dua', now()),
  ('71000000-0000-0000-0000-000000000001', 'Tia', now() - interval '10 days'),
  ('72000000-0000-0000-0000-000000000002', 'Tono', now() - interval '10 days'),
  ('73000000-0000-0000-0000-000000000003', 'Tari', now() - interval '10 days'),
  ('90000000-0000-0000-0000-000000000009', 'Xena', now() - interval '10 days')
  on conflict (id) do update set display_name = excluded.display_name, created_at = excluded.created_at;
insert into public.pets(owner_id, name, species) values
  ('a0000000-0000-0000-0000-00000000000a', 'Milo', 'Dog'),
  ('51000000-0000-0000-0000-000000000001', 'S', 'Cat'),
  ('52000000-0000-0000-0000-000000000002', 'S', 'Cat'),
  ('71000000-0000-0000-0000-000000000001', 'T1', 'Cat'),
  ('72000000-0000-0000-0000-000000000002', 'T2', 'Dog'),
  ('73000000-0000-0000-0000-000000000003', 'T3', 'Dog');
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', '71000000-0000-0000-0000-000000000001', 'accepted');

select ok(not has_function_privilege('authenticated', 'public.admin_orphan_post_media(int)', 'execute'), 'users cannot list all leftovers');
select ok(has_function_privilege('service_role', 'public.admin_orphan_post_media(int)', 'execute'), 'service role can');

-- 1. QA repro: direct uploads without posts stop at post_pending_max (6).
select pg_temp.act('51000000-0000-0000-0000-000000000001');
select lives_ok($$select pg_temp.up('51000000-0000-0000-0000-000000000001/p/junk' || g || '.mp4', 20971520, 'video/mp4') from generate_series(1, 6) g$$,
  'six unattached uploads allowed');
select throws_like($$select pg_temp.up('51000000-0000-0000-0000-000000000001/p/junk7.mp4', 20971520, 'video/mp4')$$,
  '%row-level security%', 'seventh unattached upload refused');
select throws_like($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/p/x.jpg')$$, '%row-level security%', 'upload into someone else''s folder refused');
select throws_like($$select pg_temp.up('51000000-0000-0000-0000-000000000001/x/x.jpg')$$, '%row-level security%', 'only p/ and t/ folders');
reset role;
select is((select count(*) from storage.objects where name like '51000000%'), 6::bigint, 'at most 120 MB of leftovers per account instead of unlimited');

-- 2. Attaching a file to a post frees a pending slot.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/p/' || g || '.jpg') from generate_series(1, 6) g$$, 'owner uploads 6');
select throws_like($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/p/7.jpg')$$, '%row-level security%', 'pending limit reached');
select lives_ok($$select public.create_pet_post((select id from public.pets where name = 'Milo'), 'photo',
  'a0000000-0000-0000-0000-00000000000a/p/1.jpg', null, 'Milo', null, 'public')$$, 'post created from an upload');
select lives_ok($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/p/7.jpg')$$, 'slot freed after posting');
reset role;

-- 3. Hourly upload limit and budgets count every file in the bucket.
update private.settings set value = 100 where key = 'post_pending_max';
update private.settings set value = 7 where key = 'post_uploads_per_hour';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select pg_temp.up('a0000000-0000-0000-0000-00000000000a/p/8.jpg')$$, '%row-level security%', 'more than 7 uploads per hour refused');
reset role;
update private.settings set value = 1000 where key = 'post_uploads_per_hour';
update private.settings set value = 5 where key = 'max_post_storage_mb_user';
select pg_temp.act('72000000-0000-0000-0000-000000000002');
select lives_ok($$select pg_temp.up('72000000-0000-0000-0000-000000000002/p/a.mp4', 6000000, 'video/mp4')$$, 'first file under the account budget');
select throws_like($$select pg_temp.up('72000000-0000-0000-0000-000000000002/p/b.jpg')$$, '%row-level security%', 'account budget counts unattached files');
reset role;
update private.settings set value = 150 where key = 'max_post_storage_mb_user';
update private.settings set value = 1 where key = 'max_post_storage_mb_total';
select pg_temp.act('73000000-0000-0000-0000-000000000003');
select throws_like($$select pg_temp.up('73000000-0000-0000-0000-000000000003/p/c.jpg')$$, '%row-level security%', 'project budget counts every file');
reset role;
update private.settings set value = 700 where key = 'max_post_storage_mb_total';

-- 4. Leftovers older than a day are listed for the cleanup function.
update storage.objects set created_at = now() - interval '2 days' where name like '51000000%';
set local role service_role;
select is((select count(*) from public.admin_orphan_post_media()), 6::bigint, 'cleanup lists the old leftovers');
reset role;

-- 5. Reports: two brand-new accounts no longer hide a public post.
select pg_temp.act('51000000-0000-0000-0000-000000000001');
select lives_ok($$select public.report_pet_post(pg_temp.milo(), 'spam')$$, 'new account reports');
reset role;
select pg_temp.act('52000000-0000-0000-0000-000000000002');
select lives_ok($$select public.report_pet_post(pg_temp.milo(), 'nudity')$$, 'second new account reports');
reset role;
select is((select hidden_at from public.pet_posts where caption = 'Milo'), null, 'QA repro: 2 new accounts cannot hide the post');
select is((select reports - trusted_reports from private.pet_posts_review where caption = 'Milo'), 2::bigint, 'reports still in the admin queue');
select pg_temp.act('71000000-0000-0000-0000-000000000001');
select lives_ok($$select public.report_pet_post(pg_temp.milo(), 'spam')$$, 'trusted report 1');
reset role;
select pg_temp.act('72000000-0000-0000-0000-000000000002');
select lives_ok($$select public.report_pet_post(pg_temp.milo(), 'other')$$, 'trusted report 2');
reset role;
select is((select hidden_at from public.pet_posts where caption = 'Milo'), null, '2 trusted spam/other reports: still visible');
select pg_temp.act('73000000-0000-0000-0000-000000000003');
select lives_ok($$select public.report_pet_post(pg_temp.milo(), 'not_pet')$$, 'trusted report 3');
reset role;
select isnt((select hidden_at from public.pet_posts where caption = 'Milo'), null, '3 trusted reporters hide the post');
update public.pet_posts set hidden_at = null where caption = 'Milo';
delete from public.pet_post_reports;
select pg_temp.act('71000000-0000-0000-0000-000000000001');
select public.report_pet_post(pg_temp.milo(), 'animal_cruelty');
reset role;
select pg_temp.act('72000000-0000-0000-0000-000000000002');
select public.report_pet_post(pg_temp.milo(), 'nudity');
reset role;
select isnt((select hidden_at from public.pet_posts where caption = 'Milo'), null, '2 trusted cruelty/nudity reports hide the post');

-- 6. Friend count only for viewers who may see the profile.
select pg_temp.act('90000000-0000-0000-0000-000000000009');
select is((select friends from public.profile_post_stats('a0000000-0000-0000-0000-00000000000a')), null::bigint, 'stranger does not see the friend count');
reset role;
select pg_temp.act('71000000-0000-0000-0000-000000000001');
select is((select friends from public.profile_post_stats('a0000000-0000-0000-0000-00000000000a')), 1::bigint, 'friend sees the friend count');
reset role;

select * from finish();
rollback;
