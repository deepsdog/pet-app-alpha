-- pgTAP tests for migration 007 (contact matching, communities).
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
create function pg_temp.h(v text) returns text language sql as $$ select encode(sha256(convert_to(v, 'UTF8')), 'hex') $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- P: searcher. Q: discoverable, verified email. R: discoverable, verified phone.
-- S: NOT discoverable. T: discoverable but email unverified. U: discoverable, blocked by P.
insert into auth.users(id, email, email_confirmed_at, phone, phone_confirmed_at) values
  ('10000000-0000-0000-0000-000000000001', 'p@example.test', now(), null, null),
  ('20000000-0000-0000-0000-000000000002', 'Q.Owner@Example.test', now(), null, null),
  ('30000000-0000-0000-0000-000000000003', 'r@example.test', now(), '6281234567890', now()),
  ('40000000-0000-0000-0000-000000000004', 's@example.test', now(), null, null),
  ('50000000-0000-0000-0000-000000000005', 't@example.test', null, null, null),
  ('60000000-0000-0000-0000-000000000006', 'u@example.test', now(), null, null);
insert into public.profiles(id, display_name, contact_discoverable) values
  ('10000000-0000-0000-0000-000000000001', 'P', false),
  ('20000000-0000-0000-0000-000000000002', 'Q', true),
  ('30000000-0000-0000-0000-000000000003', 'R', true),
  ('40000000-0000-0000-0000-000000000004', 'S', false),
  ('50000000-0000-0000-0000-000000000005', 'T', true),
  ('60000000-0000-0000-0000-000000000006', 'U', true)
  on conflict (id) do update set display_name = excluded.display_name, contact_discoverable = excluded.contact_discoverable;
insert into public.blocks(blocker, blocked) values
  ('10000000-0000-0000-0000-000000000001', '60000000-0000-0000-0000-000000000006');

-- 1. Privileges
select ok(not has_function_privilege('anon', 'public.match_contacts(text[])', 'execute'), 'anon cannot match contacts');
select ok(not has_function_privilege('anon', 'public.create_community(text,text)', 'execute'), 'anon cannot create communities');
select ok(not has_table_privilege('authenticated', 'public.community_posts', 'insert'), 'community posts written only via RPC');
select ok(not has_table_privilege('authenticated', 'public.communities', 'insert'), 'communities created only via RPC');
select ok(not has_table_privilege('authenticated', 'private.contact_matches', 'select'), 'contact matches not readable by clients');
select is((select contact_discoverable from public.profiles where id = '40000000-0000-0000-0000-000000000004'), false, 'discoverability defaults off');

-- 2. Contact matching
select pg_temp.act('10000000-0000-0000-0000-000000000001');
select throws_like($$select public.request_connection('20000000-0000-0000-0000-000000000002')$$, 'Profile not available%', 'no friend request before a match');
select set_eq(
  $$select display_name from public.match_contacts(array[
      pg_temp.h('q.owner@example.test'), pg_temp.h('6281234567890'), pg_temp.h('s@example.test'),
      pg_temp.h('t@example.test'), pg_temp.h('u@example.test'), pg_temp.h('nobody@example.test')])$$,
  array['Q', 'R'],
  'matches only discoverable users with verified email/phone, never blocked ones');
select is((select status from public.match_contacts(array[pg_temp.h('q.owner@example.test')]) where display_name = 'Q'), 'none', 'status none before request');
select is(public.request_connection('20000000-0000-0000-0000-000000000002'), 'pending', 'friend request allowed after match');
select is((select status from public.match_contacts(array[pg_temp.h('q.owner@example.test')]) where display_name = 'Q'), 'pending_sent', 'status shows pending_sent');
select throws_like($$select * from public.match_contacts(array['not-a-hash'])$$, 'Invalid contact data%', 'rejects raw values');
select throws_like($$select public.request_connection('40000000-0000-0000-0000-000000000004')$$, 'Profile not available%', 'non-discoverable user cannot be requested');
select is((select count(*) from public.match_contacts(array[]::text[])), 0::bigint, 'empty list returns nothing');
reset role;
select is((select count(*) from private.contact_matches where user_id = '10000000-0000-0000-0000-000000000001'), 2::bigint, 'only matches are kept (no address book)');
select ok((select bool_and(expires_at <= now() + interval '24 hours') from private.contact_matches), 'matches expire within 24 h');
select ok(not exists (select 1 from information_schema.columns where table_schema in ('public','private') and column_name in ('contact_hash','address_book','contacts')), 'no address book columns exist');

-- Rate limit
update private.settings set value = 0 where key = 'max_contact_lookups_per_day';
select pg_temp.act('10000000-0000-0000-0000-000000000001');
select throws_like($$select * from public.match_contacts(array[pg_temp.h('x')])$$, 'Rate limit%', 'contact lookups are rate limited');
reset role;
update private.settings set value = 10 where key = 'max_contact_lookups_per_day';

-- Opt-in switch
select pg_temp.act('40000000-0000-0000-0000-000000000004');
select lives_ok($$select public.set_contact_discoverable(true)$$, 'user can opt in');
reset role;
select is((select contact_discoverable from public.profiles where id = '40000000-0000-0000-0000-000000000004'), true, 'opt-in stored');

-- 3. Communities
select pg_temp.act('20000000-0000-0000-0000-000000000002');
select lives_ok($$select public.create_community('Anabul Jaksel', 'Komunitas pemilik hewan Jakarta Selatan')$$, 'user can create a community');
select throws_like($$select public.create_community('anabul jaksel', null)$$, 'Name already used%', 'names are unique (case-insensitive)');
select throws_like($$select public.create_community('ab', null)$$, 'Name must be%', 'name length enforced');
select is((select role from public.community_members m join public.communities c on c.id = m.community_id where c.name = 'Anabul Jaksel'), 'owner', 'creator is owner');
select lives_ok($$select public.send_community_message((select id from public.communities where name = 'Anabul Jaksel'), 'Halo semua!')$$, 'owner can post');
reset role;

select pg_temp.act('30000000-0000-0000-0000-000000000003');
select is((select count(*) from public.community_posts), 0::bigint, 'non-member cannot read posts');
select throws_like($$select public.send_community_message((select id from public.communities where name = 'Anabul Jaksel'), 'hi')$$, 'Join the community first%', 'non-member cannot post');
select is((select member_count from public.list_communities('anabul')), 1::bigint, 'community is listed with member count');
select lives_ok($$select public.join_community((select id from public.communities where name = 'Anabul Jaksel'))$$, 'user can join');
select is((select count(*) from public.community_messages((select id from public.communities where name = 'Anabul Jaksel'), 50)), 1::bigint, 'member reads messages');
select lives_ok($$select public.send_community_message((select id from public.communities where name = 'Anabul Jaksel'), 'Halo juga')$$, 'member can post');
select throws_like($$select public.delete_community((select id from public.communities where name = 'Anabul Jaksel'))$$, 'Only the owner%', 'member cannot delete community');
select lives_ok($$select public.report_community_message((select id from public.community_posts where body = 'Halo semua!'), 'spam')$$, 'member can report a message');
reset role;
select is((select count(*) from public.reports where reason like '[community %'), 1::bigint, 'report stored for moderators');

-- Blocking hides the blocked author's messages
insert into public.blocks(blocker, blocked) values ('30000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000002');
select pg_temp.act('30000000-0000-0000-0000-000000000003');
select is((select count(*) from public.community_messages((select id from public.communities where name = 'Anabul Jaksel'), 50)), 1::bigint, 'blocked author''s messages hidden');
select is((select count(*) from public.community_posts), 1::bigint, 'RLS also hides blocked author''s posts');
reset role;
delete from public.blocks where blocker = '30000000-0000-0000-0000-000000000003';

-- Owner moderation
select pg_temp.act('20000000-0000-0000-0000-000000000002');
select lives_ok($$select public.delete_community_message((select id from public.community_posts where body = 'Halo juga'))$$, 'owner can delete a member''s message');
select lives_ok($$select public.remove_community_member((select id from public.communities where name = 'Anabul Jaksel'), '30000000-0000-0000-0000-000000000003')$$, 'owner can remove a member');
select throws_like($$select public.leave_community((select id from public.communities where name = 'Anabul Jaksel'))$$, 'Owner cannot leave%', 'owner cannot leave');
reset role;
select pg_temp.act('30000000-0000-0000-0000-000000000003');
select is((select count(*) from public.community_posts), 0::bigint, 'removed member loses access');
reset role;
select pg_temp.act('20000000-0000-0000-0000-000000000002');
select lives_ok($$select public.delete_community((select id from public.communities where name = 'Anabul Jaksel'))$$, 'owner can delete community');
reset role;
select is((select count(*) from public.community_posts), 0::bigint, 'posts removed with community');

select * from finish();
rollback;
