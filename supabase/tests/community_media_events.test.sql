-- Photos, videos, announcements, meet-ups, polls, pins, album, admins and
-- rules in communities (migration 040).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.id(x text) returns uuid language sql immutable as $$
  select (x || '3900000-0000-0000-0000-000000000001')::uuid $$;
create function pg_temp.act(x text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.id(x), 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.cid() returns uuid language sql security definer as $$
  select id from public.communities where name = 'Kumpul Bareng' $$;
create function pg_temp.ev(t text) returns uuid language sql security definer as $$
  select id from public.community_events where title = t and community_id = pg_temp.cid() $$;
create function pg_temp.post(b text) returns uuid language sql security definer as $$
  select id from public.community_posts where body = b order by created_at desc limit 1 $$;
create function pg_temp.poll(q text) returns uuid language sql security definer as $$
  select id from public.community_polls where question = q $$;
create function pg_temp.opt(q text, l text) returns uuid language sql security definer as $$
  select o.id from public.community_poll_options o join public.community_polls p on p.id = o.poll_id
   where p.question = q and o.label = l $$;
create function pg_temp.f(x text, n text) returns text language sql immutable as $$
  select pg_temp.id(x)::text || '/' || n $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- a owner, b/c/d members (trusted reporters), e outsider, f new member
insert into auth.users(id, email, created_at)
  select pg_temp.id(x), x || '39@example.test', now() - interval '30 days' from unnest(array['a','b','c','d','e','f']) x;
insert into public.profiles(id, display_name) select pg_temp.id(x), 'User ' || x from unnest(array['a','b','c','d','e','f']) x
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set created_at = now() - interval '30 days' where id::text like '_3900000%';
insert into public.pets(owner_id, name, species) select pg_temp.id(x), 'Pet', 'Cat' from unnest(array['b','c','d']) x;
insert into storage.objects(bucket_id, name, metadata) values
  ('community-media', pg_temp.f('b','c/1.jpg'), '{"size": 1000, "mimetype": "image/jpeg"}'),
  ('community-media', pg_temp.f('b','c/big.jpg'), '{"size": 9000000, "mimetype": "image/jpeg"}'),
  ('community-media', pg_temp.f('b','c/2.mp4'), '{"size": 5000, "mimetype": "video/mp4"}'),
  ('community-media', pg_temp.f('b','t/2.jpg'), '{"size": 500, "mimetype": "image/jpeg"}'),
  ('community-media', pg_temp.f('c','c/1.jpg'), '{"size": 1000, "mimetype": "image/jpeg"}');

select ok(not has_function_privilege('anon', p.oid, 'execute'), 'anon cannot run ' || p.proname)
  from pg_proc p where p.pronamespace = 'public'::regnamespace
   and p.proname in ('send_community_post','community_feed','create_community_event','answer_community_event',
     'community_event_list','community_event_guests','create_community_poll','vote_community_poll','community_poll_list',
     'pin_community_message','set_community_admin','set_community_rules','can_read_community_media','list_communities');
select ok(not has_function_privilege('authenticated', 'public.admin_orphan_community_media(int)', 'execute'), 'cleanup list is server only');
select ok(not has_table_privilege('authenticated', 'public.' || t, 'select'), 'no direct read of ' || t)
  from unnest(array['community_events','community_event_answers','community_polls','community_poll_options','community_poll_votes']) t;

select pg_temp.act('a');
select lives_ok($$select public.create_community('Kumpul Bareng', null)$$, 'A creates a community');
select pg_temp.act('b'); select public.join_community(pg_temp.cid());
select pg_temp.act('c'); select public.join_community(pg_temp.cid());
select pg_temp.act('d'); select public.join_community(pg_temp.cid());
select pg_temp.act('f'); select public.join_community(pg_temp.cid());

-- Photo and video
select pg_temp.act('b');
select throws_like($$select public.send_community_post(pg_temp.cid(), '')$$, 'Message must be%', 'empty message');
select throws_like($$select public.send_community_post(pg_temp.cid(), '', false, 'photo', pg_temp.f('b','c/none.jpg'))$$, 'Upload not found%', 'file must exist');
select throws_like($$select public.send_community_post(pg_temp.cid(), '', false, 'photo', pg_temp.f('b','c/big.jpg'))$$, 'Photo must be JPEG%', 'photo too large');
select throws_like($$select public.send_community_post(pg_temp.cid(), '', false, 'photo', pg_temp.f('b','c/2.mp4'))$$, 'Photo must be JPEG%', 'a video is no photo');
select throws_like($$select public.send_community_post(pg_temp.cid(), '', false, 'photo', pg_temp.f('c','c/1.jpg'))$$, 'Invalid file%', 'file of somebody else');
select throws_like($$select public.send_community_post(pg_temp.cid(), 'x', false, 'video', pg_temp.f('b','c/2.mp4'), null, 90)$$, 'Video too long%', 'long video');
select lives_ok($$select public.send_community_post(pg_temp.cid(), '', false, 'photo', pg_temp.f('b','c/1.jpg'))$$, 'photo without text');
select lives_ok($$select public.send_community_post(pg_temp.cid(), 'Main bola', false, 'video', pg_temp.f('b','c/2.mp4'), pg_temp.f('b','t/2.jpg'), 12)$$, 'video with cover');
select throws_like($$select public.send_community_post(pg_temp.cid(), '', false, 'photo', pg_temp.f('b','c/1.jpg'))$$, 'Invalid file%', 'a file is sent once');
select throws_like($$select public.send_community_post(pg_temp.cid(), 'halo', true)$$, 'Only the owner or an admin%', 'member cannot announce');
select is((select count(*) from public.community_feed(pg_temp.cid(), 50, 'media')), 2::bigint, 'album has both');
select is((select body from public.community_messages(pg_temp.cid(), 50) where body like '🎬%'), '🎬 Main bola', 'older apps get a text');

select pg_temp.act('c');
select is((select count(*) from storage.objects where bucket_id = 'community-media' and name like pg_temp.id('b')::text || '%'), 3::bigint, 'members read sent files and the cover, not the unsent one');
select pg_temp.act('e');
select is((select count(*) from storage.objects where bucket_id = 'community-media'), 0::bigint, 'an outsider reads no file');
select is((select count(*) from public.community_feed(pg_temp.cid())), 0::bigint, 'nor messages');
select ok(not public.can_upload_community_media(pg_temp.f('e','c/9.jpg')), 'nor uploads without a community');
select throws_like($$select public.send_community_post(pg_temp.cid(), 'halo')$$, 'Join the community%', 'nor sends');
select pg_temp.act('c');
select ok(public.can_upload_community_media(pg_temp.f('c','c/9.jpg')), 'a member uploads to the own folder');
select ok(not public.can_upload_community_media(pg_temp.f('b','c/9.jpg')), 'not to another folder');
select ok(not public.can_upload_community_media(pg_temp.f('c','x/9.jpg')), 'only c and t');

-- Admins, announcements, pins, rules
select throws_like($$select public.set_community_admin(pg_temp.cid(), pg_temp.id('c'), true)$$, 'Only the owner%', 'a member cannot appoint');
select throws_like($$select public.pin_community_message(pg_temp.post('Main bola'), true)$$, 'Only the owner or an admin%', 'a member cannot pin');
select throws_like($$select public.delete_community_message(pg_temp.post('Main bola'))$$, 'Not allowed%', 'a member cannot delete for others');
select throws_like($$select public.set_community_rules(pg_temp.cid(), 'x')$$, 'Only the owner or an admin%', 'a member cannot write rules');
select pg_temp.act('a');
select throws_like($$select public.set_community_admin(pg_temp.cid(), pg_temp.id('e'), true)$$, 'Invalid target%', 'only members become admin');
select lives_ok($$select public.set_community_admin(pg_temp.cid(), pg_temp.id('b'), true)$$, 'B is admin');
select lives_ok($$select public.set_community_admin(pg_temp.cid(), pg_temp.id('d'), true)$$, 'D is admin');
select lives_ok($$select public.send_community_post(pg_temp.cid(), 'Dari pemilik', true)$$, 'owner announces');
select pg_temp.act('b');
select ok((select is_admin and not is_owner from public.list_communities('Kumpul Bareng')), 'the list says admin');
select lives_ok($$select public.set_community_rules(pg_temp.cid(), 'Sopan.')$$, 'admin writes the rules');
select lives_ok($$select public.send_community_post(pg_temp.cid(), 'Dari admin', true)$$, 'admin announces');
select is((select count(*) from public.community_feed(pg_temp.cid(), 50, 'announcement')), 2::bigint, 'announcement list');
select throws_like($$select public.delete_community_message(pg_temp.post('Dari pemilik'))$$, 'Not allowed%', 'admin cannot delete the owner''s message');
select throws_like($$select public.remove_community_member(pg_temp.cid(), pg_temp.id('a'))$$, 'Invalid target%', 'admin cannot remove the owner');
select throws_like($$select public.remove_community_member(pg_temp.cid(), pg_temp.id('d'))$$, 'Invalid target%', 'nor another admin');
select throws_like($$select public.set_community_admin(pg_temp.cid(), pg_temp.id('c'), true)$$, 'Only the owner%', 'nor appoint admins');
select lives_ok(format('select public.pin_community_message(pg_temp.post(%L), true)', x), 'pin ' || x) from unnest(array['Main bola','Dari pemilik','Dari admin']) x;
select public.send_community_post(pg_temp.cid(), 'Pesan keempat');
select public.pin_community_message(pg_temp.post('Pesan keempat'), true);
select results_eq($$select body from public.community_feed(pg_temp.cid(), 50, 'pinned') order by 1$$, array['Dari admin','Dari pemilik','Pesan keempat'], 'at most three pins, the oldest goes');
select pg_temp.act('e');
select is((select rules from public.list_communities('Kumpul Bareng')), 'Sopan.', 'rules are readable before joining');

-- Meet-ups
select pg_temp.act('c');
select throws_like($$select public.create_community_event(pg_temp.cid(), 'Kopdar', 'Taman', now() - interval '1 hour')$$, 'Choose a time in the future%', 'not in the past');
select throws_like($$select public.create_community_event(pg_temp.cid(), 'Kopdar', 'Taman', now() + interval '1 day', now())$$, 'The end must be%', 'end after start');
select lives_ok($$select public.create_community_event(pg_temp.cid(), 'Kopdar', 'Taman Tebet', now() + interval '1 day')$$, 'any member invites');
select is((select going from public.community_event_list(pg_temp.cid())), 1::bigint, 'who invites is coming');
select ok((select event_id is not null from public.community_feed(pg_temp.cid()) where body = 'Kopdar'), 'the invitation is in the chat');
select pg_temp.act('f');
select throws_like($$select public.update_community_event(pg_temp.ev('Kopdar'), 'Lain', 'Taman', now() + interval '2 days')$$, 'Not allowed%', 'only the creator edits');
select throws_like($$select public.cancel_community_event(pg_temp.ev('Kopdar'))$$, 'Not allowed%', 'a member cannot cancel');
select lives_ok($$select public.answer_community_event(pg_temp.ev('Kopdar'), 'going')$$, 'F is coming');
select lives_ok($$select public.answer_community_event(pg_temp.ev('Kopdar'), 'maybe')$$, 'F changes the answer');
select results_eq($$select going, maybe, my_answer from public.community_event_list(pg_temp.cid())$$, $$values (1::bigint, 1::bigint, 'maybe')$$, 'counted once');
select is((select count(*) from public.community_event_guests(pg_temp.ev('Kopdar'))), 2::bigint, 'guest list');
select pg_temp.act('e');
select is((select count(*) from public.community_event_list(pg_temp.cid())), 0::bigint, 'an outsider sees no meet-up');
select throws_like($$select public.answer_community_event(pg_temp.ev('Kopdar'), 'going')$$, 'Meet-up not found%', 'nor answers');
select throws_like($$select public.community_event_guests(pg_temp.ev('Kopdar'))$$, 'Meet-up not found%', 'nor sees guests');
select pg_temp.act('c');
select public.update_community_event(pg_temp.ev('Kopdar'), 'Kopdar', 'Taman Langsat', now() + interval '2 days');
select ok((select moved from public.community_event_list(pg_temp.cid())), 'moved is marked');
select is((select count(*) from public.community_feed(pg_temp.cid()) where event_id is not null), 1::bigint, 'one message per meet-up');
select pg_temp.act('f'); select public.leave_community(pg_temp.cid());
select pg_temp.act('c');
select is((select maybe from public.community_event_list(pg_temp.cid())), 0::bigint, 'who leaves is not counted');
select pg_temp.act('b');
select lives_ok($$select public.cancel_community_event(pg_temp.ev('Kopdar'))$$, 'an admin cancels');
select throws_like($$select public.answer_community_event(pg_temp.ev('Kopdar'), 'going')$$, 'This meet-up is over%', 'no answers after that');

-- Polls
select pg_temp.act('c');
select throws_like($$select public.create_community_poll(pg_temp.cid(), 'Kapan kumpul?', array['Sabtu', ' sabtu '])$$, 'Give 2-10%', 'choices must differ');
select lives_ok($$select public.create_community_poll(pg_temp.cid(), 'Kapan kumpul?', array['Sabtu', 'Minggu', ''])$$, 'any member starts a poll');
select lives_ok($$select public.create_community_poll(pg_temp.cid(), 'Di mana?', array['Tebet', 'Kemang'], true)$$, 'multiple choice');
select throws_like($$select public.vote_community_poll(pg_temp.poll('Kapan kumpul?'), array[pg_temp.opt('Kapan kumpul?','Sabtu'), pg_temp.opt('Kapan kumpul?','Minggu')])$$, 'Invalid value%', 'one choice only');
select throws_like($$select public.vote_community_poll(pg_temp.poll('Kapan kumpul?'), array[pg_temp.opt('Di mana?','Tebet')])$$, 'Invalid value%', 'choice of another poll');
select public.vote_community_poll(pg_temp.poll('Kapan kumpul?'), array[pg_temp.opt('Kapan kumpul?','Sabtu')]);
select public.vote_community_poll(pg_temp.poll('Kapan kumpul?'), array[pg_temp.opt('Kapan kumpul?','Minggu')]);
select public.vote_community_poll(pg_temp.poll('Di mana?'), array[pg_temp.opt('Di mana?','Tebet'), pg_temp.opt('Di mana?','Kemang')]);
select results_eq($$select o ->> 'label', (o ->> 'votes')::int, (o ->> 'mine')::boolean from public.community_poll_list(array[pg_temp.poll('Kapan kumpul?')]) p, jsonb_array_elements(p.options) o$$,
  $$values ('Sabtu', 0, false), ('Minggu', 1, true)$$, 'a new vote replaces the old one');
select is((select voters from public.community_poll_list(array[pg_temp.poll('Di mana?')])), 1::bigint, 'people, not ticks');
select pg_temp.act('e');
select is((select count(*) from public.community_poll_list(array[pg_temp.poll('Di mana?')])), 0::bigint, 'an outsider sees no poll');
select throws_like($$select public.vote_community_poll(pg_temp.poll('Di mana?'), array[pg_temp.opt('Di mana?','Tebet')])$$, 'Poll not found%', 'nor votes');
select pg_temp.act('d');
select lives_ok($$select public.close_community_poll(pg_temp.poll('Kapan kumpul?'))$$, 'an admin closes it');
select throws_like($$select public.vote_community_poll(pg_temp.poll('Kapan kumpul?'), array[pg_temp.opt('Kapan kumpul?','Sabtu')])$$, 'This poll is closed%', 'closed');
select lives_ok($$select public.delete_community_message(pg_temp.post('Kapan kumpul?'))$$, 'an admin deletes the message');
select is(pg_temp.poll('Kapan kumpul?'), null, 'the poll goes with it');

-- Reports hide media
select pg_temp.act('a'); select public.report_community_message(pg_temp.post('Di mana?'), 'Spam');
select pg_temp.act('b'); select public.report_community_message(pg_temp.post('Di mana?'), 'Spam');
select pg_temp.act('d'); select public.report_community_message(pg_temp.post('Di mana?'), 'Spam');
select isnt((select count(*) from public.community_feed(pg_temp.cid()) where body = 'Di mana?'), 0::bigint, 'two trusted reporters (A has no pet) do not hide it');
select pg_temp.act('c');
select public.report_community_message(pg_temp.post('Main bola'), 'Spam');
select pg_temp.act('d'); select public.report_community_message(pg_temp.post('Main bola'), 'Spam');
reset role;
insert into public.pets(owner_id, name, species) values (pg_temp.id('a'), 'Pet', 'Dog');
select pg_temp.act('a'); select public.report_community_message(pg_temp.post('Main bola'), 'Spam');
select is((select count(*) from public.community_feed(pg_temp.cid()) where body = 'Main bola'), 0::bigint, 'three trusted reporters hide a video');
select ok(not public.can_read_community_media(pg_temp.f('b','c/2.mp4')), 'and its file');
select pg_temp.act('b');
select ok((select hidden from public.community_feed(pg_temp.cid()) where body = 'Main bola'), 'the author sees that it is hidden');

-- Blocked people
select public.block_user(pg_temp.id('c'));
select pg_temp.act('c');
select is((select count(*) from public.community_feed(pg_temp.cid(), 50, 'media')), 0::bigint, 'blocked: no photos');
select ok(not public.can_read_community_media(pg_temp.f('b','c/1.jpg')), 'blocked: no files');

-- Handover prefers an admin
reset role;
delete from auth.users where id = pg_temp.id('a');
select is((select role from public.community_members where community_id = pg_temp.cid() and user_id = pg_temp.id('b')), 'owner', 'an admin inherits the community');
select is((select count(*) from public.admin_orphan_community_media()), 0::bigint, 'recent files are kept');

select * from finish();
rollback;
