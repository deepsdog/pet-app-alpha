-- pgTAP tests for migration 004 (profiles, showcase photos, friends, chat).
-- Run: supabase test db   (everything is rolled back)
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- Tests in this file check the 100 m rule with 1-2 strangers and repeated shares;
-- k-anonymity and the anti-teleport limit (013) are covered in map_privacy.test.sql.
update private.settings set value = 1 where key = 'stranger_min_group';
update private.settings set value = 100000 where key = 'max_jump_km';

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A, B, E share within ~100 m in Jakarta (0.5.5 stranger radius); C shares in Surabaya; D does not share.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'), ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'), ('d0000000-0000-0000-0000-00000000000d', 'd@example.test'),
  ('e0000000-0000-0000-0000-00000000000e', 'e@example.test');
insert into public.profiles(id, display_name, bio) values
  ('a0000000-0000-0000-0000-00000000000a', 'Owner A', 'Golden lover'), ('b0000000-0000-0000-0000-00000000000b', 'Owner B', null),
  ('c0000000-0000-0000-0000-00000000000c', 'Owner C', null), ('d0000000-0000-0000-0000-00000000000d', 'Owner D', null),
  ('e0000000-0000-0000-0000-00000000000e', 'Owner E', null)
  on conflict (id) do update set display_name = excluded.display_name, bio = excluded.bio;
insert into public.pets(owner_id, name, species, bio, photo_path) values
  ('a0000000-0000-0000-0000-00000000000a', 'Milo', 'Dog', 'Loves fetch', 'a0000000-0000-0000-0000-00000000000a/pets/milo.jpg');
insert into storage.objects(bucket_id, name, owner) values
  ('pet-media', 'a0000000-0000-0000-0000-00000000000a/pets/milo.jpg', 'a0000000-0000-0000-0000-00000000000a');
update private.settings set value = 1 where key = 'k_min_owners_per_cell';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.publish_discovery(-6.1754, 106.8272);
select pg_temp.act('b0000000-0000-0000-0000-00000000000b'); select public.publish_discovery(-6.1758, 106.8275);
select pg_temp.act('e0000000-0000-0000-0000-00000000000e'); select public.publish_discovery(-6.1751, 106.8269);
select pg_temp.act('c0000000-0000-0000-0000-00000000000c'); select public.publish_discovery(-7.2575, 112.7521);
reset role;

-- 1. Privileges
select ok(not has_function_privilege('anon', 'public.send_message(uuid,text)', 'execute'), 'anon cannot send messages');
select ok(not has_function_privilege('anon', 'public.owner_profile(uuid)', 'execute'), 'anon cannot view profiles');
select ok(not has_table_privilege('authenticated', 'public.messages', 'insert'), 'messages written only via send_message');
select ok(not has_table_privilege('authenticated', 'public.connections', 'insert'), 'connections written only via RPC');
select is((select public from storage.buckets where id = 'pet-media'), false, 'photo bucket is private');

-- 2. Owner profile and pet showcase visibility
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select pets -> 0 ->> 'name' from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'Milo', 'nearby sharer sees showcase');
select is((select bio from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'Golden lover', 'nearby sharer sees owner bio');
select ok((select not (to_jsonb(p) ?| array['latitude','longitude','cell_center']) from public.owner_profile('a0000000-0000-0000-0000-00000000000a') p), 'profile contains no location fields');
select is((select count(*) from storage.objects where name like 'a0000000-0000-0000-0000-00000000000a/%'), 1::bigint, 'nearby sharer can read photo');
reset role;
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_like($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'far-away user cannot view profile');
select is((select count(*) from storage.objects where name like 'a0000000-0000-0000-0000-00000000000a/%'), 0::bigint, 'far-away user cannot read photo');
select throws_like($$select public.request_connection('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'far-away user cannot send friend request');
reset role;
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select throws_like($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'user not sharing cannot view profile');
reset role;

-- 3. Media path rules
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$insert into storage.objects(bucket_id, name) values ('pet-media', 'b0000000-0000-0000-0000-00000000000b/pets/luna.jpg')$$, 'upload into own folder allowed');
select throws_ok($$insert into storage.objects(bucket_id, name) values ('pet-media', 'a0000000-0000-0000-0000-00000000000a/pets/fake.jpg')$$, '42501', null, 'upload into another owner''s folder denied');
select throws_ok($$insert into public.pets(owner_id, name, species, photo_path) values (auth.uid(), 'Luna', 'Cat', 'a0000000-0000-0000-0000-00000000000a/pets/milo.jpg')$$, '23514', null, 'pet photo must be in own folder');
select throws_ok($$update public.profiles set bio = repeat('x', 301) where id = auth.uid()$$, '23514', null, 'bio limited to 300 characters');

-- 4. Friend request flow and chat gate
select is(public.request_connection('a0000000-0000-0000-0000-00000000000a'), 'pending', 'B requests A');
select is((select status from public.my_connections() where other_id = 'a0000000-0000-0000-0000-00000000000a'), 'pending_sent', 'B sees pending_sent');
select throws_like($$select public.send_message('a0000000-0000-0000-0000-00000000000a', 'hi')$$, 'Chat available only between friends%', 'no chat before acceptance');
select throws_ok($$insert into public.messages(sender, receiver, body) values (auth.uid(), 'a0000000-0000-0000-0000-00000000000a', 'x')$$, '42501', null, 'direct message insert denied');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select status from public.my_connections() where other_id = 'b0000000-0000-0000-0000-00000000000b'), 'pending_received', 'A sees pending_received');
select lives_ok($$select public.respond_connection('b0000000-0000-0000-0000-00000000000b', true)$$, 'A accepts');
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$select public.send_message('a0000000-0000-0000-0000-00000000000a', '  Halo A!  ')$$, 'friends can chat');
select throws_like($$select public.send_message('a0000000-0000-0000-0000-00000000000a', repeat('x', 4001))$$, 'Message must be%', 'message length limited');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is((select body from public.messages where sender = 'b0000000-0000-0000-0000-00000000000b'), 'Halo A!', 'receiver reads trimmed message');
select is((select unread from public.my_connections() where other_id = 'b0000000-0000-0000-0000-00000000000b'), 1::bigint, 'unread count');
select public.mark_read('b0000000-0000-0000-0000-00000000000b');
select is((select unread from public.my_connections() where other_id = 'b0000000-0000-0000-0000-00000000000b'), 0::bigint, 'mark_read clears unread');
select public.hide_discovery();
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select display_name from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'Owner A', 'friends still see profile after hide');
reset role;
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select is((select count(*) from public.messages), 0::bigint, 'third party cannot read the conversation');
reset role;

-- 5. Decline does not reveal itself
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.publish_discovery(-6.1754, 106.8272);
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select is(public.request_connection('a0000000-0000-0000-0000-00000000000a'), 'pending', 'E requests A');
reset role;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.respond_connection('e0000000-0000-0000-0000-00000000000e', false);
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select is(public.request_connection('a0000000-0000-0000-0000-00000000000a'), 'pending', 'declined request still looks pending to E');
select is((select count(*) from public.my_connections() where other_id = 'a0000000-0000-0000-0000-00000000000a'), 0::bigint, 'declined request not listed');
select throws_like($$select public.send_message('a0000000-0000-0000-0000-00000000000a', 'hi')$$, 'Chat available only between friends%', 'declined user cannot chat');
reset role;

-- 6. Block ends friendship, chat and profile access; history kept
select pg_temp.act('a0000000-0000-0000-0000-00000000000a'); select public.block_user('b0000000-0000-0000-0000-00000000000b');
reset role;
select is((select count(*) from public.connections where 'b0000000-0000-0000-0000-00000000000b' in (sender, receiver)), 0::bigint, 'block removes friendship');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select throws_like($$select public.send_message('a0000000-0000-0000-0000-00000000000a', 'hi')$$, 'Chat available only between friends%', 'blocked user cannot send');
select throws_like($$select * from public.owner_profile('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'blocked user cannot view profile');
select is((select count(*) from storage.objects where name like 'a0000000-0000-0000-0000-00000000000a/%'), 0::bigint, 'blocked user cannot read photo');
select throws_like($$select public.request_connection('a0000000-0000-0000-0000-00000000000a')$$, 'Profile not available%', 'blocked user cannot re-request');
select is((select count(*) from public.messages), 1::bigint, 'conversation history kept as evidence');
reset role;

-- 7. Message rate limit
update private.settings set value = 1 where key = 'max_messages_per_hour';
insert into public.connections(sender, receiver, status) values ('e0000000-0000-0000-0000-00000000000e', 'c0000000-0000-0000-0000-00000000000c', 'accepted');
select pg_temp.act('e0000000-0000-0000-0000-00000000000e');
select lives_ok($$select public.send_message('c0000000-0000-0000-0000-00000000000c', 'one')$$, 'message within limit');
select throws_like($$select public.send_message('c0000000-0000-0000-0000-00000000000c', 'two')$$, 'Rate limit reached%', 'message rate limit enforced');
reset role;

select * from finish();
rollback;
