-- 023: push notification outbox, devices, preferences. Vault and pg_net are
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

select plan(40);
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
select ok(not has_table_privilege('authenticated', 'public.push_preferences', 'select'), 'preferences table not readable');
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
select results_eq($$ select * from public.my_push_preferences() $$, $$ values (true, true, true, true) $$, 'all on by default');
select public.set_push_preferences(false, true, true, true);
select results_eq($$ select * from public.my_push_preferences() $$, $$ values (false, true, true, true) $$, 'choice stored');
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
select private.push_maintain();
select is((select count(*)::int from private.push_outbox), 0, 'old rows dropped');

-- A broken push setup never blocks chat.
delete from private.push_config;
drop function net.http_post(text, jsonb, jsonb, jsonb, integer);
alter table private.push_outbox drop column ref cascade;
select pg_temp.as_user(4);
select lives_ok($$ select public.send_message(pg_temp.u(1), 'tetap terkirim') $$, 'chat works when push fails');
select is((select count(*)::int from public.messages where body = 'tetap terkirim'), 1, 'message stored');
select * from finish();
rollback;
