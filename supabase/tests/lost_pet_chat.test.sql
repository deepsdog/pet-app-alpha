-- 044: chat on lost-pet announcements, no phone numbers.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.id(x text) returns uuid language sql immutable as $$
  select (x || '4400000-0000-0000-0000-000000000001')::uuid $$;
create function pg_temp.act(x text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.id(x), 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.put(p_name text, p_size bigint default 1000, p_mime text default 'image/jpeg', p_age interval default '0')
returns void language sql security definer as $$
  insert into storage.objects(bucket_id, name, metadata, created_at)
  values ('lost-pets', p_name, jsonb_build_object('size', p_size, 'mimetype', p_mime), now() - p_age) $$;
create function pg_temp.msg(b text) returns uuid language sql security definer as $$
  select id from public.lost_pet_messages where body = b $$;
create function pg_temp.unread(x text) returns int language sql security definer as $$
  select count(*)::int from public.notifications where user_id = pg_temp.id(x) and kind = 'lost_chat' and read_at is null $$;
create function pg_temp.queued(x text) returns int language sql security definer as $$
  select count(*)::int from private.push_outbox where user_id = pg_temp.id(x) and kind = 'lost_chat' $$;
create function pg_temp.settle() returns void language sql security definer as $$
  update public.lost_pet_messages set created_at = created_at - interval '1 minute' $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- a: owner. b, c: strangers. d: blocked by a. e: blocked by b. 1, 2, 3: trusted reporters.
insert into auth.users(id, email) select pg_temp.id(x), x || '44@example.test' from unnest(array['a','b','c','d','e','1','2','3']) x;
insert into public.profiles(id, display_name) select pg_temp.id(x), 'User ' || x from unnest(array['a','b','c','d','e','1','2','3']) x
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set created_at = now() - interval '30 days';
insert into public.pets(id, owner_id, name, species) values (pg_temp.id('f'), pg_temp.id('a'), 'Bruno', 'Dog');
insert into public.pets(owner_id, name, species) select pg_temp.id(x), 'Pet ' || x, 'Cat' from unnest(array['1','2','3']) x;
insert into public.blocks(blocker, blocked) values (pg_temp.id('a'), pg_temp.id('d')), (pg_temp.id('b'), pg_temp.id('e'));

select ok(not has_function_privilege('anon', f, 'execute'), 'anon: ' || f) from unnest(array[
  'public.send_lost_pet_message(uuid,text,text,double precision,double precision)', 'public.lost_pet_messages(uuid,int,timestamptz)',
  'public.delete_lost_pet_message(uuid)', 'public.report_lost_pet_message(uuid,text)']) f;
select ok(not has_function_privilege('authenticated', 'public.admin_orphan_lost_media(int)', 'execute'), 'clients cannot list orphans');
select ok(not has_table_privilege('authenticated', 'public.lost_pet_messages', 'select,insert,update,delete'), 'no direct table access');

select pg_temp.act('a');
select lives_ok($$select public.create_lost_pet_alert(pg_temp.id('f'), -6.177, 106.999, 'Harapan Indah', now(), null, '081234567890')$$, 'an older app may still send a number');
reset role;
select set_config('t.alert', (select id::text from public.lost_pet_alerts where owner_id = pg_temp.id('a')), false);
create function pg_temp.alert() returns uuid language sql as $$ select current_setting('t.alert')::uuid $$;
grant execute on function pg_temp.alert() to authenticated;

-- A number saved before 044.
select is((select contact_phone from public.lost_pet_alerts where id = pg_temp.alert()), null, 'number not stored');
alter table public.lost_pet_alerts disable trigger drop_phone;
update public.lost_pet_alerts set contact_phone = '081234567890' where id = pg_temp.alert();
alter table public.lost_pet_alerts enable trigger drop_phone;
select pg_temp.act('b');
select is((select contact_phone from public.lost_pets_near()), null, 'old number not in the list');
select is((select contact_phone from public.lost_pet_alert(pg_temp.alert())), null, 'old number not on the page');
select pg_temp.act('a');
select is((select contact_phone from public.lost_pet_alert(pg_temp.alert())), null, 'nor for the owner');
select public.register_push_device('device-owner-44', 'android', 'id');

-- Sending.
select pg_temp.act('b');
select lives_ok($$select public.send_lost_pet_message(pg_temp.alert(), '  tadi lewat sini ')$$, 'a stranger writes');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), '  ')$$, 'Message must be%', 'empty refused');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), repeat('x', 1001))$$, 'Message must be%', 'too long refused');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), 'x', null, -6.1, null)$$, 'Invalid coordinates%', 'half a location refused');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), 'x', null, 91, 0)$$, 'Invalid coordinates%', 'impossible location refused');
select throws_ok($$select public.send_lost_pet_message(pg_temp.alert(), 'kontol')$$, null, null, 'bad words refused');
select throws_like($$select public.send_lost_pet_message(gen_random_uuid(), 'x')$$, 'Announcement not found%', 'unknown announcement');
select pg_temp.settle();
select lives_ok($$select public.send_lost_pet_message(pg_temp.alert(), 'lokasi', null, -6.1951234, 106.8331987)$$, 'location shared');
select is((select lat::text || ',' || lng::text from public.lost_pet_messages(pg_temp.alert()) where body = 'lokasi'), '-6.1951,106.8332', 'location rounded to ~11 m');
select pg_temp.settle();
select pg_temp.act('d');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), 'x')$$, 'Announcement not found%', 'blocked user cannot write');
select throws_like($$select * from public.lost_pet_messages(pg_temp.alert())$$, 'Announcement not found%', 'blocked user cannot read');

-- Notifications: owner and participants, one row per chat.
select is(pg_temp.unread('a'), 1, 'owner told once');
select is(pg_temp.queued('a'), 1, 'one phone alert');
select is(pg_temp.unread('b'), 0, 'not the author');
select pg_temp.act('a');
select is((select kind || ':' || pet_name || ':' || events from public.my_notifications() where kind = 'lost_chat'), 'lost_chat:Bruno:2', 'listed with the pet and count');
select results_eq($$select body from public.lost_pet_messages(pg_temp.alert())$$, array['tadi lewat sini', 'lokasi'], 'owner reads, oldest first');
select is(pg_temp.unread('a'), 0, 'reading the chat reads the notification');
select lives_ok($$select public.send_lost_pet_message(pg_temp.alert(), 'terima kasih')$$, 'owner answers');
select pg_temp.settle();
select is(pg_temp.unread('b'), 1, 'participant told');
select is(pg_temp.unread('c'), 0, 'reader who never wrote is not');
select ok((select by_owner and not mine and not can_delete from (select pg_temp.act('b')) z, public.lost_pet_messages(pg_temp.alert()) where body = 'terima kasih'), 'owner is marked');
select is((select count(*)::int from public.lost_pet_messages(pg_temp.alert(), 1)), 1, 'limit');
select is((select body from public.lost_pet_messages(pg_temp.alert(), 1, (select created_at from public.lost_pet_messages(pg_temp.alert(), 1)))), 'lokasi', 'older page');
select pg_temp.act('e');
select results_eq($$select body from public.lost_pet_messages(pg_temp.alert())$$, array['terima kasih'], 'messages of a blocked user are not shown');

-- Photos.
select pg_temp.act('b');
select ok(public.can_upload_lost_media(pg_temp.id('b') || '/m/1.jpg'), 'may upload a chat photo');
select ok(not public.can_upload_lost_media(pg_temp.id('a') || '/m/1.jpg'), 'not into another folder');
select ok(not public.can_upload_lost_media(pg_temp.id('b') || '/x/1.jpg'), 'not into another kind');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), '', pg_temp.id('b') || '/m/none.jpg')$$, 'Upload not found%', 'must be uploaded');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), '', pg_temp.id('a') || '/m/1.jpg')$$, 'Invalid file%', 'own file only');
select pg_temp.put(pg_temp.id('b') || '/m/1.jpg');
select pg_temp.put(pg_temp.id('b') || '/m/2.png', 1000, 'image/png');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), '', pg_temp.id('b') || '/m/2.png')$$, 'Photo must be JPEG%', 'JPEG only');
select pg_temp.act('c');
select ok(not public.can_read_lost_media(pg_temp.id('b') || '/m/1.jpg'), 'not readable before it is sent');
select pg_temp.act('b');
select lives_ok($$select public.send_lost_pet_message(pg_temp.alert(), 'foto', pg_temp.id('b') || '/m/1.jpg')$$, 'photo sent');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), '', pg_temp.id('b') || '/m/1.jpg')$$, 'Invalid file%', 'a photo is used once');
select pg_temp.put(pg_temp.id('b') || '/m/' || n || '.jpg') from generate_series(3, 4) n;
select ok(not public.can_upload_lost_media(pg_temp.id('b') || '/m/9.jpg'), 'few unattached files');
select ok(public.can_upload_lost_media(pg_temp.id('b') || '/l/9.jpg'), 'announcement photos are counted apart');
select pg_temp.act('c');
select ok(public.can_read_lost_media(pg_temp.id('b') || '/m/1.jpg'), 'readable once sent');
select pg_temp.act('d');
select ok(not public.can_read_lost_media(pg_temp.id('b') || '/m/1.jpg'), 'not for who is blocked by the owner');
select pg_temp.act('e');
select ok(not public.can_read_lost_media(pg_temp.id('b') || '/m/1.jpg'), 'not for who is blocked by the sender');
reset role;
delete from storage.objects where name like pg_temp.id('b') || '/m/%' and name not like '%/1.jpg';
update private.settings set value = 0 where key = 'max_lost_chat_storage_mb_total';
select pg_temp.act('c');
select ok(not public.can_upload_lost_media(pg_temp.id('c') || '/m/1.jpg'), 'total storage limited');
reset role;
update private.settings set value = 100 where key = 'max_lost_chat_storage_mb_total';

-- Report and delete.
select pg_temp.act('b');
select throws_like($$select public.report_lost_pet_message(pg_temp.msg('foto'), 'spam')$$, 'Invalid target%', 'not my own');
select pg_temp.act('1'); select public.report_lost_pet_message(pg_temp.msg('foto'), 'spam');
select public.report_lost_pet_message(pg_temp.msg('foto'), 'spam lagi');
select pg_temp.act('2'); select public.report_lost_pet_message(pg_temp.msg('foto'), 'spam');
select pg_temp.act('c'); select public.report_lost_pet_message(pg_temp.msg('foto'), 'akun tanpa hewan');
select is((select count(*)::int from public.lost_pet_messages(pg_temp.alert()) where body = 'foto'), 1, 'two trusted reporters are not enough');
select pg_temp.act('3'); select public.report_lost_pet_message(pg_temp.msg('foto'), 'spam');
select is((select count(*)::int from public.lost_pet_messages(pg_temp.alert()) where body = 'foto'), 0, 'hidden after three');
select ok(not public.can_read_lost_media(pg_temp.id('b') || '/m/1.jpg'), 'and its photo');
select pg_temp.act('b');
select ok((select hidden from public.lost_pet_messages(pg_temp.alert()) where body = 'foto'), 'the author sees it as hidden');
select results_eq($$select public.delete_lost_pet_message(pg_temp.msg('foto'))$$, array[pg_temp.id('b') || '/m/1.jpg'], 'own photo path to remove');
select throws_like($$select public.delete_lost_pet_message(pg_temp.msg('terima kasih'))$$, 'Message not found%', 'cannot delete the owner''s message');
select pg_temp.act('a');
select lives_ok($$select public.delete_lost_pet_message(pg_temp.msg('lokasi'))$$, 'pet owner deletes any message');

-- Found: closed for others, read only for the owner; the edit erases the number.
select public.update_lost_pet_alert(pg_temp.alert(), 'Harapan Indah', null, null);
select public.resolve_lost_pet_alert(pg_temp.alert(), 'found');
select throws_like($$select public.send_lost_pet_message(pg_temp.alert(), 'x')$$, 'Announcement is closed%', 'closed: nobody writes');
select ok((select count(*) > 0 from public.lost_pet_messages(pg_temp.alert())), 'owner still reads');
select pg_temp.act('b');
select throws_like($$select * from public.lost_pet_messages(pg_temp.alert())$$, 'Announcement not found%', 'others do not');
reset role;
select is((select contact_phone from public.lost_pet_alerts where id = pg_temp.alert()), null, 'old number erased by the edit');

-- Files of nobody go with the daily cleanup.
update storage.objects set created_at = now() - interval '2 days' where name = pg_temp.id('b') || '/m/1.jpg';
select ok(pg_temp.id('b') || '/m/1.jpg' in (select public.admin_orphan_lost_media()), 'orphan listed');
delete from public.profiles where id = pg_temp.id('a');
select is((select count(*)::int from public.lost_pet_messages where alert_id = pg_temp.alert()), 0, 'chat deleted with the announcement');

select * from finish();
rollback;
