-- 0.6.3 lost-pet announcements (migration 016): creation checks, location
-- privacy, who sees (everyone since 043, never blocked), sightings, reports/auto-hide,
-- found/closed, expiry, storage policy, purge, account deletion.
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
create function pg_temp.obj(p_name text, p_size bigint, p_mime text, p_age interval default '0') returns void
language sql as $$
  insert into storage.objects(bucket_id, name, metadata, created_at)
  values ('lost-pets', p_name, jsonb_build_object('size', p_size, 'mimetype', p_mime), now() - p_age)
$$;
create function pg_temp.alert(pet_name text) returns uuid language sql security definer as $$
  select a.id from public.lost_pet_alerts a join public.pets x on x.id = a.pet_id
   where x.name = pet_name order by a.created_at desc limit 1 $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
-- Test accounts are new: count every reporter as trusted unless a test says otherwise.
update private.settings set value = 0 where key in ('report_trust_min_days', 'report_trust_require_pet');

-- A = owner (Menteng); B = A's friend far away (Surabaya); C = stranger 3 km
-- away; D = blocked by A, near; E = stranger 30 km away; F, G = extra reporters.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('d0000000-0000-0000-0000-00000000000d', 'd@example.test'),
  ('e0000000-0000-0000-0000-00000000000e', 'e@example.test'),
  ('f0000000-0000-0000-0000-00000000000f', 'f@example.test'),
  ('90000000-0000-0000-0000-000000000009', 'g@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'), ('b0000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c0000000-0000-0000-0000-00000000000c', 'Cici'), ('d0000000-0000-0000-0000-00000000000d', 'Dodi'),
  ('e0000000-0000-0000-0000-00000000000e', 'Eka'), ('f0000000-0000-0000-0000-00000000000f', 'Fani'),
  ('90000000-0000-0000-0000-000000000009', 'Gita')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(id, owner_id, name, species, breed) values
  ('aa000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-00000000000a', 'Mochi', 'Cat', 'Persia'),
  ('aa000000-0000-0000-0000-0000000000a2', 'a0000000-0000-0000-0000-00000000000a', 'Bobo', 'Dog', null),
  ('aa000000-0000-0000-0000-0000000000a3', 'a0000000-0000-0000-0000-00000000000a', 'Kiki', 'Bird', null),
  ('aa000000-0000-0000-0000-0000000000a4', 'a0000000-0000-0000-0000-00000000000a', 'Lulu', 'Rabbit', null),
  ('bb000000-0000-0000-0000-0000000000b1', 'b0000000-0000-0000-0000-00000000000b', 'Bruno', 'Dog', null);
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted');
insert into public.blocks(blocker, blocked) values
  ('a0000000-0000-0000-0000-00000000000a', 'd0000000-0000-0000-0000-00000000000d');

select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/l/1.jpg', 300000, 'image/jpeg');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/l/big.jpg', 5000000, 'image/jpeg');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/l/png.jpg', 1000, 'image/png');
select pg_temp.obj('a0000000-0000-0000-0000-00000000000a/l/old-orphan.jpg', 1000, 'image/jpeg', '2 hours');

-- 0. Closed by default.
select ok(not has_table_privilege('authenticated', 'public.lost_pet_alerts', 'select'), 'alerts not readable directly');
select ok(not has_table_privilege('authenticated', 'public.lost_pet_alerts', 'insert'), 'alerts not writable directly');
select ok(not has_table_privilege('authenticated', 'public.lost_pet_sightings', 'select'), 'sightings not readable directly');
select ok(not has_table_privilege('authenticated', 'public.lost_pet_reports', 'select'), 'reports not readable directly');
select ok(not has_function_privilege('anon', 'public.lost_pets_near(double precision,double precision)', 'execute'), 'anon cannot list');
select ok(not has_function_privilege('anon', 'public.create_lost_pet_alert(uuid,double precision,double precision,text,timestamptz,text,text,text)', 'execute'), 'anon cannot announce');
select ok(not has_function_privilege('authenticated', 'private.can_see_lost(uuid,uuid)', 'execute'), 'private helper not callable');
select is((select public from storage.buckets where id = 'lost-pets'), false, 'bucket is private');
select is((select allowed_mime_types from storage.buckets where id = 'lost-pets'), array['image/jpeg'], 'bucket accepts JPEG only');
select is((select count(*)::int from pg_trigger where tgname = 'tolak_kata_kasar'
            and tgrelid in ('public.lost_pet_alerts'::regclass, 'public.lost_pet_sightings'::regclass)), 2,
  'kata-kasar triggers on announcements and sightings (017)');

-- 0b. Direct uploads to the bucket are limited (pending files, own folder).
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select ok(public.can_upload_lost_media('b0000000-0000-0000-0000-00000000000b/l/1.jpg'), 'upload to own folder allowed');
select ok(not public.can_upload_lost_media('a0000000-0000-0000-0000-00000000000a/l/1.jpg'), 'upload to someone else''s folder refused');
select ok(not public.can_upload_lost_media('b0000000-0000-0000-0000-00000000000b/x/1.jpg'), 'upload outside /l/ refused');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select ok(not public.can_upload_lost_media('a0000000-0000-0000-0000-00000000000a/l/9.jpg'), 'refused with 3+ unattached photos');
reset role;
update private.settings set value = 1 where key = 'lost_uploads_per_hour';
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select pg_temp.obj('b0000000-0000-0000-0000-00000000000b/l/fresh.jpg', 1000, 'image/jpeg');
select ok(not public.can_upload_lost_media('b0000000-0000-0000-0000-00000000000b/l/2.jpg'), 'uploads per hour limited');
reset role;
update private.settings set value = 6 where key = 'lost_uploads_per_hour';
delete from storage.objects where name = 'b0000000-0000-0000-0000-00000000000b/l/fresh.jpg';

-- 1. Creating: checks.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a1', -6.19573, 106.83241,
  '  Dekat Taman Suropati, Menteng ', now() - interval '3 hours', 'Kucing putih, kalung merah', '0812-3456-7890',
  'a0000000-0000-0000-0000-00000000000a/l/1.jpg')$$, 'announcement created');
select is((select area_text from public.lost_pets_near() where pet_name = 'Mochi'), 'Dekat Taman Suropati, Menteng', 'area text trimmed');
select is((select contact_phone from public.lost_pets_near() where pet_name = 'Mochi'), null, 'a phone number from an older app is dropped (044)');
select is((select round(area_lat::numeric, 6) from public.lost_pets_near() where pet_name = 'Mochi'), -6.195, 'latitude snapped to ~220 m cell centre');
select is((select round(area_lng::numeric, 6) from public.lost_pets_near() where pet_name = 'Mochi'), 106.833, 'longitude snapped to ~220 m cell centre');
select ok((select is_mine from public.lost_pets_near() where pet_name = 'Mochi'), 'owner sees it as own');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a1', -6.2, 106.8, 'Menteng', now())$$,
  'This pet already has an active announcement%', 'one active announcement per pet');
select throws_like($$select public.create_lost_pet_alert('bb000000-0000-0000-0000-0000000000b1', -6.2, 106.8, 'Menteng', now())$$,
  'Choose one of your pets%', 'cannot announce someone else''s pet');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', null, null, 'Menteng', now())$$,
  'Choose where the pet was last seen%', 'location required');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, ' x ', now())$$,
  'Describe the area%', 'area text required');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now() - interval '40 days')$$,
  'Last-seen time must be within%', 'last-seen time max 30 days ago');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now() + interval '1 day')$$,
  'Last-seen time must be within%', 'last-seen time not in the future');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), repeat('x', 501))$$,
  'Description max 500%', 'description max 500');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), null, 'call me')$$,
  'Invalid phone number%', 'phone must be a number');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), null, null,
  'b0000000-0000-0000-0000-00000000000b/l/x.jpg')$$, 'Invalid file%', 'photo outside own folder refused');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), null, null,
  'a0000000-0000-0000-0000-00000000000a/l/missing.jpg')$$, 'Upload not found%', 'photo must be uploaded');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), null, null,
  'a0000000-0000-0000-0000-00000000000a/l/big.jpg')$$, 'Photo must be JPEG up to 3 MB%', 'photo > 3 MB refused');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), null, null,
  'a0000000-0000-0000-0000-00000000000a/l/png.jpg')$$, 'Photo must be JPEG up to 3 MB%', 'non-JPEG refused');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.2, 106.8, 'Menteng', now(), null, null,
  'a0000000-0000-0000-0000-00000000000a/l/1.jpg')$$, 'Invalid file%', 'photo of another announcement refused');
select lives_ok($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a2', -6.19, 106.83, 'Cikini', now())$$, 'second pet announced');
select lives_ok($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a3', -6.19, 106.83, 'Cikini', now())$$, 'third pet announced');
select throws_like($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a4', -6.19, 106.83, 'Cikini', now())$$,
  'Too many active announcements%', 'max 3 active announcements');
reset role;

-- 2. Who sees.
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');   -- ~3 km away (Senen)
select is((select count(*) from public.lost_pets_near(-6.1767, 106.8445) where owner_name = 'Ana'), 3::bigint, 'stranger 3 km away sees all three');
select is((select distance_km from public.lost_pets_near(-6.1767, 106.8445) where pet_name = 'Mochi'), 3::double precision,
  'distance rounded up to 0.5 km from the ~1 km search cell');
select ok(not (select is_mine from public.lost_pets_near(-6.1767, 106.8445) where pet_name = 'Mochi'), 'not own');
select is((select sighting_count from public.lost_pets_near(-6.1767, 106.8445) where pet_name = 'Mochi'), 0::bigint, 'sighting count only for the owner');
select is((select count(*) from public.lost_pets_near()), 3::bigint, 'no search point and no shared area: still listed (043)');
select ok(public.can_read_lost_media('a0000000-0000-0000-0000-00000000000a/l/1.jpg'), 'nearby user may load the photo');
select ok(not public.can_read_lost_media('a0000000-0000-0000-0000-00000000000a/l/big.jpg'), 'unused upload not readable');
select is((select pet_name from public.lost_pet_alert(pg_temp.alert('Mochi'))), 'Mochi', 'detail opens');
select throws_like($$select * from public.lost_pets_near(-6.2, null)$$, 'Invalid coordinates%', 'half a coordinate refused');
reset role;
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');   -- Bogor, ~45 km
select is((select count(*) from public.lost_pets_near(-6.5950, 106.8166)), 3::bigint, 'stranger 45 km away sees them too (043)');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');   -- friend in Surabaya
select is((select count(*) from public.lost_pets_near(-7.2575, 112.7521)), 3::bigint, 'friend sees them at any distance');
select ok((select is_friend from public.lost_pets_near(-7.2575, 112.7521) where pet_name = 'Mochi'), 'marked as friend');
select is((select count(*) from public.lost_pets_near()), 3::bigint, 'friend sees them without a location');
reset role;
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');   -- blocked, nearby
select is((select count(*) from public.lost_pets_near(-6.1957, 106.8324)), 0::bigint, 'blocked user sees none');
select throws_like($$select * from public.lost_pet_alert(pg_temp.alert('Mochi'))$$, 'Announcement not found%', 'blocked user cannot open');
select ok(not public.can_read_lost_media('a0000000-0000-0000-0000-00000000000a/l/1.jpg'), 'blocked user cannot load the photo');
select throws_like($$select public.add_lost_pet_sighting(pg_temp.alert('Mochi'), 'lihat')$$, 'Announcement not found%', 'blocked user cannot send a sighting');
reset role;
-- Shared map area is used when no device location is given.
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select public.publish_discovery(-6.1767, 106.8445);
select is((select count(*) from public.lost_pets_near() where owner_name = 'Ana'), 3::bigint, 'shared map area used as search point');
reset role;
-- The owner's own shared map position is never revealed.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select public.publish_discovery(-6.30123, 106.70123);
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select round(area_lat::numeric, 6) from public.lost_pets_near() where pet_name = 'Mochi'), -6.195,
  'only the announced area is returned, not the owner''s map position');
reset role;

-- 3. Sightings.
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select public.add_lost_pet_sighting(pg_temp.alert('Mochi'), ' Lihat kucing putih di warung ', -6.19234, 106.83456, '+62 811 222 333')$$, 'sighting sent');
select throws_like($$select public.add_lost_pet_sighting(pg_temp.alert('Mochi'), '   ')$$, 'Note 1-300%', 'empty note refused');
select throws_like($$select * from public.lost_pet_sightings(pg_temp.alert('Mochi'))$$, 'Announcement not found%', 'only the owner reads sightings');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select note from public.lost_pet_sightings(pg_temp.alert('Mochi'))), 'Lihat kucing putih di warung', 'owner reads the sighting');
select is((select contact_phone from public.lost_pet_sightings(pg_temp.alert('Mochi'))), null, 'reporter number dropped (044)');
select is((select round(lat::numeric, 6) from public.lost_pet_sightings(pg_temp.alert('Mochi'))), -6.1925, 'sighting location snapped to ~110 m');
select is((select reporter_name from public.lost_pet_sightings(pg_temp.alert('Mochi'))), 'Cici', 'reporter named');
select is((select sighting_count from public.lost_pets_near() where pet_name = 'Mochi'), 1::bigint, 'owner sees the sighting count');
select throws_like($$select public.add_lost_pet_sighting(pg_temp.alert('Mochi'), 'saya sendiri')$$, 'Invalid target%', 'owner cannot report a sighting');
select lives_ok($$select public.update_lost_pet_alert(pg_temp.alert('Mochi'), 'Taman Suropati', 'Kalung merah, takut orang', '')$$, 'owner edits texts');
select is((select contact_phone from public.lost_pets_near() where pet_name = 'Mochi'), null, 'contact removed');
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_like($$select public.update_lost_pet_alert(pg_temp.alert('Mochi'), 'xxx', null, null)$$, 'Announcement not found%', 'others cannot edit');
select throws_like($$select public.resolve_lost_pet_alert(pg_temp.alert('Mochi'), 'found')$$, 'Announcement not found%', 'others cannot resolve');
select throws_like($$select public.delete_lost_pet_alert(pg_temp.alert('Mochi'))$$, 'Announcement not found%', 'others cannot delete');
reset role;

-- 4. Reports and auto-hide (3 trusted reporters).
update private.settings set value = 1 where key = 'report_trust_require_pet';  -- C, F, G have no pet
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select lives_ok($$select public.report_lost_pet_alert(pg_temp.alert('Kiki'), 'fake')$$, 'report 1');
select throws_like($$select public.report_lost_pet_alert(pg_temp.alert('Kiki'), 'boring')$$, 'Choose a reason%', 'unknown reason refused');
reset role;
select pg_temp.act('f0000000-0000-0000-0000-00000000000f');
select lives_ok($$select public.report_lost_pet_alert(pg_temp.alert('Kiki'), 'spam', 'iklan')$$, 'report 2');
reset role;
select is((select hidden_at from public.lost_pet_alerts where id = pg_temp.alert('Kiki')), null, 'still visible after 2 reports');
select pg_temp.act('90000000-0000-0000-0000-000000000009');
select lives_ok($$select public.report_lost_pet_alert(pg_temp.alert('Kiki'), 'fake')$$, 'report 3');
reset role;
select is((select hidden_at from public.lost_pet_alerts where id = pg_temp.alert('Kiki')), null,
  'untrusted reporters (no pet) do not hide it');
update private.settings set value = 0 where key = 'report_trust_require_pet';
select pg_temp.act('90000000-0000-0000-0000-000000000009');
select lives_ok($$select public.report_lost_pet_alert(pg_temp.alert('Kiki'), 'fake', 'tebusan')$$, 'report 3 updated');
reset role;
select isnt((select hidden_at from public.lost_pet_alerts where id = pg_temp.alert('Kiki')), null, 'hidden after 3 trusted reporters');
select is((select count(*) from public.reports where reason like '[lost pet %'), 4::bigint, 'reports also go to the admin report list');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.lost_pets_near(-6.1767, 106.8445) where pet_name = 'Kiki'), 0::bigint, 'hidden announcement gone for others');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select ok((select hidden from public.lost_pets_near() where pet_name = 'Kiki'), 'owner sees it as hidden');
reset role;

-- 5. Found / closed / expiry.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.resolve_lost_pet_alert(pg_temp.alert('Bobo'), 'found')$$, 'marked found');
select throws_like($$select public.resolve_lost_pet_alert(pg_temp.alert('Bobo'), 'found')$$, 'Announcement not found%', 'cannot resolve twice');
select throws_like($$select public.resolve_lost_pet_alert(pg_temp.alert('Mochi'), 'maybe')$$, 'Invalid choice%', 'unknown outcome refused');
select is((select status from public.lost_pets_near() where pet_name = 'Bobo'), 'found', 'owner still sees it as found');
select lives_ok($$select public.create_lost_pet_alert('aa000000-0000-0000-0000-0000000000a4', -6.19, 106.83, 'Cikini', now())$$,
  'a found announcement frees an active slot');
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.lost_pets_near(-6.1767, 106.8445) where pet_name = 'Bobo'), 0::bigint, 'found announcement gone for others');
select throws_like($$select public.add_lost_pet_sighting(pg_temp.alert('Bobo'), 'lihat')$$, 'Announcement not found%', 'no sightings after found');
reset role;
update public.lost_pet_alerts set expires_at = now() - interval '1 day' where id = pg_temp.alert('Lulu');
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.lost_pets_near(-6.1767, 106.8445) where pet_name = 'Lulu'), 0::bigint, 'expired announcement gone for others');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.extend_lost_pet_alert(pg_temp.alert('Lulu'))$$, 'owner extends');
reset role;
select ok((select expires_at > now() + interval '29 days' from public.lost_pet_alerts where id = pg_temp.alert('Lulu')), 'extended by 30 days');

-- 6. Purge, delete, orphans.
update public.lost_pet_alerts set resolved_at = now() - interval '31 days' where id = pg_temp.alert('Bobo');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select count(*) from public.lost_pets_near() where pet_name = 'Bobo'), 0::bigint, 'found announcement purged after 30 days');
select is((select count(*)::int from public.my_orphan_lost_media()), 1, 'old unused upload listed as orphan');
select is((select public.delete_lost_pet_alert(pg_temp.alert('Mochi'))), 'a0000000-0000-0000-0000-00000000000a/l/1.jpg', 'delete returns the photo path');
reset role;
select is((select count(*) from public.lost_pet_sightings), 0::bigint, 'sightings deleted with the announcement');

-- 7. Rate limit and account deletion.
update private.settings set value = 2 where key = 'max_lost_search_per_hour';  -- E searched once in part 2
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select lives_ok($$select * from public.lost_pets_near(-6.5950, 106.8166)$$, 'second search');
select throws_like($$select * from public.lost_pets_near(-6.5950, 106.8166)$$, 'Rate limit reached%', 'searches rate limited');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select public.delete_my_account();
reset role;
select is((select count(*) from public.lost_pet_alerts), 0::bigint, 'announcements deleted with the account');
select is((select count(*) from public.lost_pet_reports), 0::bigint, 'reports deleted with the announcements');

select * from finish();
rollback;
