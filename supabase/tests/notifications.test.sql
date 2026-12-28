-- 042: list, phone queue, email, choices. Vault and pg_net are
-- replaced by small stand-ins (this database has neither).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
create schema if not exists vault;
create table vault.decrypted_secrets(name text, decrypted_secret text);
create schema if not exists net;
create table net.calls(url text, headers jsonb, body jsonb);
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds integer default 5000)
returns bigint language sql as $$ insert into net.calls values (url, headers, body); select 1::bigint $$;

select plan(90);
insert into auth.users(id, email) select ('00000000-0000-0000-0000-0000000000b' || n)::uuid, 'p' || n || '@example.com' from generate_series(1, 4) n;
insert into public.profiles(id, display_name) select ('00000000-0000-0000-0000-0000000000b' || n)::uuid, 'Orang ' || n from generate_series(1, 4) n
  on conflict (id) do update set display_name = excluded.display_name;
create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000b' || n, 'role', 'authenticated')::text, true) $$;
create function pg_temp.u(n int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000000000b' || n)::uuid $$;
create function pg_temp.waiting(n int, k text) returns int language sql as $$
  select count(*)::int from private.push_outbox where user_id = pg_temp.u(n) and kind = k $$;
insert into public.connections(sender, receiver, status) values (pg_temp.u(1), pg_temp.u(2), 'accepted'), (pg_temp.u(1), pg_temp.u(3), 'accepted');

-- Access
select ok(not has_table_privilege('authenticated', 'public.push_devices', 'select'), 'devices not readable by clients');
select ok(not has_table_privilege('authenticated', 'public.notification_preferences', 'select'), 'preferences table not readable');
select ok(not has_function_privilege('authenticated', 'public.push_claim(text,int)', 'execute'), 'clients cannot claim');
select ok(not has_function_privilege('authenticated', 'public.push_done(text,bigint[],text[])', 'execute'), 'clients cannot finish');
select ok(has_function_privilege('service_role', 'public.push_claim(text,int)', 'execute'), 'service role can claim');
select ok(not has_function_privilege('anon', 'public.register_push_device(text,text,text)', 'execute'), 'anon cannot register');
select ok(not has_function_privilege('authenticated', 'private.push_enqueue(uuid,text,uuid,uuid)', 'execute'), 'clients cannot enqueue');
select set_config('request.jwt.claims', '', true);
select throws_ok($$ select public.register_push_device('device-aaaaaaaa', 'android', 'id') $$, 'Authentication required / Perlu masuk akun');

-- No device yet: nothing is queued.
select pg_temp.as_user(1);
select public.send_message(pg_temp.u(2), 'halo tanpa perangkat');
select is(pg_temp.waiting(2, 'message'), 0, 'no device, nothing queued');

-- Devices
select throws_ok($$ select public.register_push_device('x', 'android', 'id') $$, 'Invalid device / Perangkat tidak valid');
select throws_ok($$ select public.register_push_device('device-aaaaaaaa', 'web', 'id') $$, 'Invalid device / Perangkat tidak valid');
select public.register_push_device('device-one-111', 'android', 'id');
select pg_temp.as_user(2);
select public.register_push_device('device-two-222', 'ios', 'en');
select pg_temp.as_user(3);
select public.register_push_device('device-two-222', 'ios', 'id');
select is((select user_id from public.push_devices where device_id = 'device-two-222'), pg_temp.u(3), 'device follows the last sign-in');
select pg_temp.as_user(2);
select public.unregister_push_device('device-two-222');
select is((select count(*)::int from public.push_devices where device_id = 'device-two-222'), 1, 'cannot remove another account''s device');
select public.register_push_device('device-two-222', 'ios', 'en');
select pg_temp.as_user(3);
select public.register_push_device('device-three-' || n, 'android', 'id') from generate_series(1, 12) n;
select is((select count(*)::int from public.push_devices where user_id = pg_temp.u(3)), 10, 'at most 10 devices per account');
delete from public.push_devices where user_id = pg_temp.u(3) and device_id <> (select min(device_id) from public.push_devices where user_id = pg_temp.u(3));

-- Without the Vault token: queued, but no call.
select pg_temp.as_user(1);
select public.send_message(pg_temp.u(2), 'rahasia satu');
select is(pg_temp.waiting(2, 'message'), 1, 'message queued');
select is((select count(*)::int from net.calls), 0, 'no call without token');
select throws_ok($$ select * from public.push_claim(null, 10) $$, 'forbidden');

insert into vault.decrypted_secrets values ('push_hook_token', 'tok');
select public.send_message(pg_temp.u(2), 'rahasia dua');
select is(pg_temp.waiting(2, 'message'), 1, 'second message joins the waiting one');
select is((select count(*)::int from net.calls where headers ->> 'x-push-token' = 'tok'), 1, 'function called with token');
select ok(not exists (select 1 from net.calls where body::text like '%rahasia%'), 'no message text in the call');
select throws_ok($$ select * from public.push_claim('wrong', 10) $$, 'forbidden');
select throws_ok($$ select public.push_done('wrong', '{}', '{}') $$, 'forbidden');

create temp table c1 as select * from public.push_claim('tok', 10);
select results_eq($$ select device_id, platform, locale, kind, actor_name from c1 $$,
  $$ values ('device-two-222'::text, 'ios'::text, 'en'::text, 'message'::text, 'Orang 1'::text) $$, 'claim returns device and sender name');
select is((select count(*)::int from public.push_claim('tok', 10)), 0, 'claimed rows are locked');
select public.push_done('tok', array(select id from c1), '{}');
select is(pg_temp.waiting(2, 'message'), 0, 'sent rows are deleted');

-- Read in the meantime: dropped.
select public.send_message(pg_temp.u(2), 'dibaca');
select pg_temp.as_user(2);
select public.mark_read(pg_temp.u(1));
select is((select count(*)::int from public.push_claim('tok', 10)), 0, 'read message is not announced');
select is(pg_temp.waiting(2, 'message'), 0, 'and its row is gone');

-- Preferences
select is(public.my_notification_settings() -> 'categories' -> 'chat', '{"app": true, "push": true, "email": false}'::jsonb, 'app and phone on, email off by default');
select public.set_notification_choice('chat', true, false, false);
select is(public.my_notification_settings() -> 'categories' -> 'chat', '{"app": true, "push": false, "email": false}'::jsonb, 'choice stored');
select pg_temp.as_user(1);
select public.send_message(pg_temp.u(2), 'mati');
select is(pg_temp.waiting(2, 'message'), 0, 'chat notifications off');

-- Friend requests
insert into public.connections(sender, receiver, status) values (pg_temp.u(4), pg_temp.u(1), 'pending');
select is(pg_temp.waiting(1, 'friend_request'), 1, 'friend request announced');
select pg_temp.as_user(4);
select public.register_push_device('device-four-444', 'android', 'id');
select pg_temp.as_user(1);
select public.respond_connection(pg_temp.u(4), true);
select is(pg_temp.waiting(4, 'friend_accepted'), 1, 'acceptance announced to the requester');
select is((select count(*)::int from public.push_claim('tok', 10) where kind = 'friend_request'), 0, 'answered request is dropped');

-- Flash: to friends, except who muted the owner
insert into public.flash_mutes(user_id, muted) values (pg_temp.u(2), pg_temp.u(1));
insert into public.flashes(owner_id, media_path, expires_at)
values (pg_temp.u(1), pg_temp.u(1) || '/f/a.jpg', now() + interval '1 day');
select is(pg_temp.waiting(2, 'flash'), 0, 'muted friend gets no Flash alert');
select is(pg_temp.waiting(3, 'flash'), 1, 'other friend gets one');

-- Blocked in the meantime
insert into public.blocks(blocker, blocked) values (pg_temp.u(3), pg_temp.u(1));
select is((select count(*)::int from public.push_claim('tok', 10) where device_id like 'device-three%'), 0, 'nothing from a blocked user');

-- Dead device, old rows
select public.push_done('tok', '{}', array['device-four-444']);
select is((select count(*)::int from public.push_devices where device_id = 'device-four-444'), 0, 'dead device removed');
update private.push_outbox set created_at = now() - interval '7 hours';
select private.notify_maintain();
select is((select count(*)::int from private.push_outbox), 0, 'old rows dropped');


------------------------------------------------------------------------------
-- The list, and new posts, communities and lost pets
------------------------------------------------------------------------------
create function pg_temp.v(n int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000000000c' || n)::uuid $$;
create function pg_temp.login(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000c' || n, 'role', 'authenticated')::text, true) $$;
create function pg_temp.listed(n int, k text) returns int language sql as $$
  select count(*)::int from public.notifications where user_id = pg_temp.v(n) and kind = k $$;
create function pg_temp.queued(n int, k text) returns int language sql as $$
  select count(*)::int from private.push_outbox where user_id = pg_temp.v(n) and kind = k $$;
insert into auth.users(id, email, email_confirmed_at)
  select pg_temp.v(n), 'q' || n || '@example.com', case when n <> 5 then now() end from generate_series(1, 6) n;
insert into public.profiles(id, display_name) select pg_temp.v(n), 'Teman ' || n from generate_series(1, 6) n
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(id, owner_id, name, species) values ('00000000-0000-0000-0000-0000000000d1', pg_temp.v(1), 'Milo', 'Dog');
-- 1 is friends with 2, 3 and 5; 4 and 6 are strangers.
insert into public.connections(sender, receiver, status) values
  (pg_temp.v(1), pg_temp.v(2), 'accepted'), (pg_temp.v(3), pg_temp.v(1), 'accepted'), (pg_temp.v(1), pg_temp.v(5), 'accepted');
insert into public.push_devices(device_id, user_id, platform) select 'phone-number-' || n, pg_temp.v(n), 'android' from generate_series(1, 6) n;

select ok(not has_table_privilege('authenticated', 'public.notifications', 'select'), 'list not readable directly');
select ok(not has_table_privilege('authenticated', 'public.notification_email', 'select'), 'unsubscribe codes not readable');
select ok(not has_function_privilege('authenticated', 'public.email_claim(text,int)', 'execute')
      and not has_function_privilege('authenticated', 'public.email_sender(text)', 'execute')
      and not has_function_privilege('anon', 'public.email_unsubscribe(uuid)', 'execute'), 'email functions are for the server only');
select ok(not has_function_privilege('anon', 'public.my_notifications(timestamptz,int)', 'execute'), 'anon has no list');

-- A friend's post
insert into public.feed_preferences(user_id, species, preference) values (pg_temp.v(3), 'Dog', -1);
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, caption)
  values ('00000000-0000-0000-0000-0000000000e1', pg_temp.v(1), '00000000-0000-0000-0000-0000000000d1', 'photo', pg_temp.v(1) || '/p/a.jpg', 'teks rahasia');
select is(pg_temp.listed(2, 'friend_post'), 1, 'friend sees the new post');
select is(pg_temp.queued(2, 'friend_post'), 1, 'and gets it on the phone');
select is(pg_temp.listed(3, 'friend_post'), 0, 'not for an animal the friend dislikes');
select is(pg_temp.listed(4, 'friend_post'), 0, 'strangers hear nothing');
select is(pg_temp.listed(1, 'friend_post'), 0, 'nor does the owner');
insert into public.pet_posts(id, owner_id, pet_id, kind, media_path, hidden_at, hidden_reason)
  values ('00000000-0000-0000-0000-0000000000e2', pg_temp.v(1), '00000000-0000-0000-0000-0000000000d1', 'photo', pg_temp.v(1) || '/p/b.jpg', now(), 'photo_check');
select is(pg_temp.listed(2, 'friend_post'), 1, 'a photo waiting for its check is not announced');
update public.pet_posts set hidden_at = null, hidden_reason = null where id = '00000000-0000-0000-0000-0000000000e2';
select is(pg_temp.listed(2, 'friend_post'), 2, 'but it is once it passed');
update public.pet_posts set hidden_at = now(), hidden_reason = 'reports' where id = '00000000-0000-0000-0000-0000000000e2';
update public.pet_posts set hidden_at = null, hidden_reason = null where id = '00000000-0000-0000-0000-0000000000e2';
select is((select max(events) from public.notifications where kind = 'friend_post'), 1, 'a post shown again is not announced twice');

select pg_temp.login(2);
select is(public.notifications_unread(), 2, 'two unread');
select results_eq($$ select kind, actor_name, pet_name, detail, is_new from public.my_notifications() where ref::text like '%e1' $$,
  $$ values ('friend_post'::text, 'Teman 1'::text, 'Milo'::text, 'teks rahasia'::text, true) $$, 'list row');
update public.pet_posts set hidden_at = now(), hidden_reason = 'reports' where id = '00000000-0000-0000-0000-0000000000e2';
select is(public.notifications_unread(), 1, 'a hidden post leaves the list');
select public.mark_notifications_read();
select is(public.notifications_unread(), 0, 'all read');
select is((select count(*)::int from public.push_claim('tok', 100) where device_id = 'phone-number-2'), 0, 'read in the app: no phone alert any more');

-- Communities: messages join, announcements stand alone
insert into public.communities(id, owner, name) values ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(1), 'Pecinta Milo');
insert into public.community_members(community_id, user_id, role) values
  ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(1), 'owner') on conflict do nothing;
insert into public.community_members(community_id, user_id, role) values
  ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(2), 'member'), ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(4), 'member');
insert into public.community_posts(community_id, author, body) values ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(1), 'halo 1');
select is(pg_temp.queued(4, 'community_post'), 1, 'member gets a phone alert');
select is(pg_temp.listed(1, 'community_post') + pg_temp.listed(3, 'community_post'), 0, 'not the author, not outsiders');
delete from private.push_outbox;
insert into public.community_posts(community_id, author, body) values ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(2), 'halo 2');
select is((select events from public.notifications where user_id = pg_temp.v(4) and kind = 'community_post'), 2, 'messages are counted together');
update public.notifications set alerted_at = now() - interval '5 minutes' where kind = 'community_post';
delete from private.push_outbox;
insert into public.community_posts(community_id, author, body) values ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(1), 'halo 3');
select is(pg_temp.queued(4, 'community_post'), 0, 'no second alert within 30 minutes');
alter table public.community_posts add column if not exists announcement boolean not null default false;
insert into public.community_posts(community_id, author, body, announcement) values ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(1), 'Kumpul Minggu', true);
select is(pg_temp.queued(4, 'community_announcement'), 1, 'an announcement always alerts');
select results_eq($$ select actor_name, community_name from public.push_claim('tok', 100) where device_id = 'phone-number-4' $$,
  $$ values ('Teman 1'::text, 'Pecinta Milo'::text) $$, 'phone alert carries the community name');
select pg_temp.login(4);
select is((select detail from public.my_notifications() where kind = 'community_announcement'), 'Kumpul Minggu', 'announcement text only in the app');
select public.mark_notifications_read(null, '00000000-0000-0000-0000-0000000000f1');
select is(public.notifications_unread(), 0, 'opening the community reads its news');
delete from public.community_members where user_id = pg_temp.v(4);
select is((select count(*)::int from public.my_notifications()), 0, 'left the community: its news is gone');

-- Choices
select throws_ok($$ select public.set_notification_choice('x', true, true, false) $$, 'Invalid choice / Pilihan tidak valid');
select throws_ok($$ select public.set_notification_choice('chat', true, true, true) $$, 'Invalid choice / Pilihan tidak valid');
select pg_temp.login(5);
select throws_ok($$ select public.set_notification_choice('lost', true, true, true) $$, 'Your account has no confirmed email address / Akun Anda belum punya alamat email terkonfirmasi');
select public.set_notification_choice('lost', false, true, false);
select is(public.my_notification_settings() -> 'categories' -> 'lost', '{"app": false, "push": false, "email": false}'::jsonb, 'off in the app = off everywhere');
select pg_temp.login(3);
select public.set_notification_choice('lost', true, false, true, 'en');
select pg_temp.login(2);
select public.set_notification_choice('community', true, true, true, 'id');

-- Lost pet: friends anywhere, others only near
insert into public.location_preferences(owner_id, visibility) values (pg_temp.v(4), 'approximate'), (pg_temp.v(6), 'approximate')
  on conflict (owner_id) do update set visibility = 'approximate';
insert into public.discovery_cells(owner_id, cell_center, expires_at) values
  (pg_temp.v(4), private.point(-6.2, 106.8), now() + interval '1 day'), (pg_temp.v(6), private.point(-7.8, 110.4), now() + interval '1 day');
insert into private.discovery_positions(owner_id, pos) values (pg_temp.v(4), private.point(-6.2, 106.8)), (pg_temp.v(6), private.point(-7.8, 110.4));
delete from net.calls;
insert into vault.decrypted_secrets values ('resend_api_key', 'kunci');
insert into public.lost_pet_alerts(id, owner_id, pet_id, area, area_text, last_seen_at, description)
  values ('00000000-0000-0000-0000-0000000000a1', pg_temp.v(1), '00000000-0000-0000-0000-0000000000d1', private.point(-6.201, 106.801), 'Tanah Abang', now(), 'catatan rahasia');
select is(pg_temp.listed(2, 'lost_pet') + pg_temp.listed(3, 'lost_pet'), 2, 'friends hear about a lost pet');
select is(pg_temp.listed(4, 'lost_pet'), 1, 'and so does somebody near');
select is(pg_temp.listed(6, 'lost_pet'), 0, 'but not somebody far away');
select is(pg_temp.listed(5, 'lost_pet'), 0, 'nor somebody who turned it off');
select is(pg_temp.queued(3, 'lost_pet'), 0, 'phone off: list and email only');
select is((select count(*)::int from net.calls where url like '%/send-email'), 0, 'no email before a sender is set');
select is((select count(*)::int from public.email_claim('tok')), 0, 'and nothing to claim');
select is((public.my_notification_settings() ->> 'email_ready')::boolean, false, 'the app knows that email is not ready');

-- Email
update private.notify_config set email_from = 'Kumpaw <notifikasi@kumpaw.id>';
insert into public.lost_pet_sightings(alert_id, reporter, note) values ('00000000-0000-0000-0000-0000000000a1', pg_temp.v(4), 'terlihat di taman');
select is((select count(*)::int from net.calls where url like '%/send-email'), 1, 'lost pet: email function called at once');
select is(pg_temp.listed(1, 'sighting'), 1, 'owner hears about the sighting');
insert into public.community_posts(community_id, author, body) values ('00000000-0000-0000-0000-0000000000f1', pg_temp.v(1), 'halo lagi');
select ok((select email_due > now() and extract(hour from email_due at time zone 'UTC') = 11 from public.notifications
            where user_id = pg_temp.v(2) and kind = 'community_post'), 'community news waits for the daily summary');
select throws_ok($$ select * from public.email_claim('wrong') $$, 'forbidden');
create temp table e1 as select * from public.email_claim('tok');
select results_eq($$ select email, locale, items -> 0 ->> 'pet', items -> 0 ->> 'area' from e1 $$,
  $$ values ('q3@example.com'::text, 'en'::text, 'Milo'::text, 'Tanah Abang'::text) $$, 'one email, to the friend who chose it');
select ok(not exists (select 1 from e1 where items::text ~ 'rahasia|halo'), 'no private text in the email');
select is((select count(*)::int from public.email_claim('tok')), 0, 'never twice');
select public.email_failed('tok', (select ids from e1));
select ok((select emailed_at is null and email_due > now() from public.notifications where user_id = pg_temp.v(3) and kind = 'lost_pet'), 'failed: tried again later');
update public.notifications set email_due = now() where email_due is not null;
update private.settings set value = 1 where key = 'notify_email_per_day';
select is((select count(*)::int from public.email_claim('tok')), 0, 'daily limit holds');
update private.settings set value = 90 where key = 'notify_email_per_day';
select is(public.email_unsubscribe((select code from public.notification_email where user_id = pg_temp.v(3))), true, 'unsubscribe without signing in');
select is(public.email_unsubscribe(gen_random_uuid()), false, 'unknown code');
select results_eq($$ select email from public.email_claim('tok') $$, $$ values ('q2@example.com'::text) $$, 'only who still wants email');

-- A broken setup never blocks chat.
delete from private.notify_config;
drop function net.http_post(text, jsonb, jsonb, jsonb, integer);
alter table private.push_outbox drop column ref cascade;
select pg_temp.as_user(4);
select lives_ok($$ select public.send_message(pg_temp.u(1), 'tetap terkirim') $$, 'chat works when push fails');
select is((select count(*)::int from public.messages where body = 'tetap terkirim'), 1, 'message stored');
select * from finish();
rollback;
