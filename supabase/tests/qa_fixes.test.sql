-- pgTAP tests for migration 008 (QA fixes of 2026-12-10).
-- Run: supabase test db   (everything is rolled back)
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.h(v text) returns text language sql as $$ select encode(sha256(convert_to(v, 'UTF8')), 'hex') $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- O: owner, B: troll, C: member, D: searcher
insert into auth.users(id, email, email_confirmed_at) values
  ('a1000000-0000-0000-0000-000000000001', 'owner@x.test', now()),
  ('b2000000-0000-0000-0000-000000000002', 'troll@x.test', now()),
  ('c3000000-0000-0000-0000-000000000003', 'member@x.test', now()),
  ('d4000000-0000-0000-0000-000000000004', 'search@x.test', now());
insert into public.profiles(id, display_name, contact_discoverable) values
  ('a1000000-0000-0000-0000-000000000001', 'Owner', false),
  ('b2000000-0000-0000-0000-000000000002', 'Troll', false),
  ('c3000000-0000-0000-0000-000000000003', 'Member', true),
  ('d4000000-0000-0000-0000-000000000004', 'Searcher', false)
  on conflict (id) do update set display_name = excluded.display_name, contact_discoverable = excluded.contact_discoverable;

create temp table ids(k text primary key, id uuid);
grant all on ids to authenticated;

-- 1. Bans (H1)
select pg_temp.act('a1000000-0000-0000-0000-000000000001');
insert into ids select 'c', public.create_community('Pecinta Kucing Jakarta', 'Halo');
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select lives_ok($$select public.join_community((select id from ids where k = 'c'))$$, 'troll joins');
select lives_ok($$select public.send_community_message((select id from ids where k = 'c'), 'spam')$$, 'troll posts');
select pg_temp.act('c3000000-0000-0000-0000-000000000003');
select lives_ok($$select public.join_community((select id from ids where k = 'c'))$$, 'member joins');
select is((select count(*)::int from public.community_member_list((select id from ids where k = 'c'))), 3, 'member sees 3 members');
select is((select role from public.community_member_list((select id from ids where k = 'c')) limit 1), 'owner', 'owner listed first');
select throws_ok($$select public.remove_community_member((select id from ids where k = 'c'), 'b2000000-0000-0000-0000-000000000002')$$,
  null, 'non-owner cannot remove');
select is((select count(*)::int from public.community_ban_list((select id from ids where k = 'c'))), 0, 'non-owner sees no ban list');

select pg_temp.act('a1000000-0000-0000-0000-000000000001');
select lives_ok($$select public.remove_community_member((select id from ids where k = 'c'), 'b2000000-0000-0000-0000-000000000002')$$, 'owner removes troll');
select is((select count(*)::int from public.community_ban_list((select id from ids where k = 'c'))), 1, 'troll on ban list');
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select throws_like($$select public.join_community((select id from ids where k = 'c'))$$, '%not available%', 'banned user cannot rejoin');
select is((select count(*)::int from public.community_messages((select id from ids where k = 'c'), 100)), 0, 'banned user reads nothing');
select is((select count(*)::int from public.community_member_list((select id from ids where k = 'c'))), 0, 'banned user sees no members');
select pg_temp.act('a1000000-0000-0000-0000-000000000001');
select lives_ok($$select public.unban_community_member((select id from ids where k = 'c'), 'b2000000-0000-0000-0000-000000000002')$$, 'owner lifts ban');
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select lives_ok($$select public.join_community((select id from ids where k = 'c'))$$, 'unbanned user can rejoin');
select pg_temp.act('a1000000-0000-0000-0000-000000000001');
select lives_ok($$select public.remove_community_member((select id from ids where k = 'c'), 'b2000000-0000-0000-0000-000000000002', false)$$, 'remove without ban');
select pg_temp.act('b2000000-0000-0000-0000-000000000002');
select lives_ok($$select public.join_community((select id from ids where k = 'c'))$$, 'removed-not-banned user can rejoin');
select ok(not has_table_privilege('authenticated', 'public.community_bans', 'select'), 'ban table not readable directly');

-- 2. Deletion feed (M2)
select pg_temp.act('c3000000-0000-0000-0000-000000000003');
insert into ids select 'p', public.send_community_message((select id from ids where k = 'c'), 'hapus saya');
select pg_temp.act('a1000000-0000-0000-0000-000000000001');
select lives_ok($$select public.delete_community_message((select id from ids where k = 'p'))$$, 'owner deletes message');
select pg_temp.act('c3000000-0000-0000-0000-000000000003');
select is((select count(*)::int from public.community_post_deletions where post_id = (select id from ids where k = 'p')), 1, 'member sees deletion event');
select pg_temp.act('d4000000-0000-0000-0000-000000000004');
select is((select count(*)::int from public.community_post_deletions), 0, 'non-member sees no deletion events');
select throws_ok($$select public.delete_community_message((select id from ids where k = 'p'))$$, null, 'already deleted: not allowed');

-- 3. Single search has its own limit (M4)
select pg_temp.act('d4000000-0000-0000-0000-000000000004');
select is((select display_name from public.find_contact(array[pg_temp.h('member@x.test')])), 'Member', 'find_contact finds a discoverable user');
select throws_ok($$select * from public.find_contact(array[pg_temp.h('a@x.test'), pg_temp.h('b@x.test'), pg_temp.h('c@x.test')])$$, null, 'find_contact takes at most 2 hashes');
reset role;
select is((select count(*)::int from private.rate_events where user_id = 'd4000000-0000-0000-0000-000000000004' and action = 'contact_lookup'), 0,
  'single search does not use the contact-sync limit');
select pg_temp.act('d4000000-0000-0000-0000-000000000004');
select lives_ok($$select count(*) from generate_series(1, 29) g, lateral public.find_contact(array[pg_temp.h('x' || g || '@x.test')]) f$$, '29 more searches allowed (30/day)');
select throws_like($$select * from public.find_contact(array[pg_temp.h('one-more@x.test')])$$, '%Rate limit%', '31st search limited');
select is((select count(*)::int from public.match_contacts(array[pg_temp.h('member@x.test')])), 1, 'contact sync still works after searches');

-- 4. Reserved and lookalike names (L1, L2)
select pg_temp.act('d4000000-0000-0000-0000-000000000004');
select throws_ok($$update public.profiles set display_name = 'Admin Kumpaw' where id = auth.uid()$$, '23514', null, 'staff name rejected');
select throws_ok($$update public.profiles set display_name = 'A.d.m.i.n' where id = auth.uid()$$, '23514', null, 'dotted staff name rejected');
select throws_ok($$update public.profiles set display_name = 'K u m p a w' where id = auth.uid()$$, '23514', null, 'spaced brand name rejected');
select lives_ok($$update public.profiles set display_name = 'Klub Badminton Rina' where id = auth.uid()$$, 'ordinary name containing "admin" allowed');
select throws_like($$select public.create_community('Pecinta   Kucing  Jakarta', '')$$, '%already used%', 'lookalike community name rejected');
select throws_like($$select public.create_community('Official Kumpaw', '')$$, '%not allowed%', 'staff community name rejected');
insert into ids select 'b', public.create_community('  Anabul   Bekasi ', null);
select is((select name from public.communities where id = (select id from ids where k = 'b')), 'Anabul Bekasi', 'spaces collapsed');

-- 5. Owner deletes account: community passes to the longest-standing member (L5)
reset role;
delete from auth.users where id = 'a1000000-0000-0000-0000-000000000001';
select is((select owner from public.communities where id = (select id from ids where k = 'c')),
  'c3000000-0000-0000-0000-000000000003'::uuid, 'community handed to oldest member');
select is((select role from public.community_members where community_id = (select id from ids where k = 'c')
            and user_id = 'c3000000-0000-0000-0000-000000000003'), 'owner', 'heir has owner role');

select * from finish();
rollback;
