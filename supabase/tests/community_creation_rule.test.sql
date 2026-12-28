-- Who may create a community (migration 039).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.uid(n int) returns uuid language sql immutable as $$
  select ('39000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.act(n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.uid(n), 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email, created_at)
  select pg_temp.uid(n), 'u' || n || '@example.test', now() from generate_series(1, 9) n;
insert into public.profiles(id, display_name)
  select pg_temp.uid(n), 'User ' || n from generate_series(1, 9) n
  on conflict (id) do update set display_name = excluded.display_name;

select is((select value from private.settings where key = 'community_open_slots'), 10::numeric, 'ten open places');
select is((select value from private.settings where key = 'community_min_friends'), 50::numeric, 'fifty friends');

-- Small numbers from here on.
delete from private.community_open_slot_uses;
update private.settings set value = 2 where key = 'community_open_slots';
update private.settings set value = 3 where key = 'community_min_friends';
-- User 9 has a community from before the rule.
insert into public.communities(name, owner) values ('Komunitas Lama', pg_temp.uid(9));
insert into public.community_members(community_id, user_id, role)
  select id, owner, 'owner' from public.communities where name = 'Komunitas Lama';
-- User 4: three friends (both directions). User 5: two friends and one request.
insert into public.connections(sender, receiver, status) values
  (pg_temp.uid(4), pg_temp.uid(1), 'accepted'), (pg_temp.uid(2), pg_temp.uid(4), 'accepted'),
  (pg_temp.uid(4), pg_temp.uid(5), 'accepted'), (pg_temp.uid(5), pg_temp.uid(1), 'accepted'),
  (pg_temp.uid(2), pg_temp.uid(5), 'pending');
-- User 6 is Premium; the Premium of user 7 has ended.
insert into public.subscriptions(user_id, plan, status, current_period_end) values
  (pg_temp.uid(6), 'premium', 'active', now() + interval '10 days'),
  (pg_temp.uid(7), 'premium', 'active', now() - interval '1 day');

select ok(not has_function_privilege('anon', 'public.community_creation_status()', 'execute'), 'anon has no status');
select ok(not has_function_privilege('anon', 'public.create_community(text,text)', 'execute'), 'anon cannot create');
select ok(not has_table_privilege('authenticated', 'private.community_open_slot_uses', 'select'), 'users cannot read who used a place');

-- Premium and enough friends: allowed, without using an open place.
select pg_temp.act(6);
select lives_ok($$select public.create_community('Premium Satu', null)$$, 'Premium creates');
select lives_ok($$select public.create_community('Premium Dua', null)$$, 'Premium creates again');
select pg_temp.act(4);
select lives_ok($$select public.create_community('Banyak Teman', null)$$, 'enough friends');
select is(public.community_creation_status(),
  '{"allowed": true, "premium": false, "friends": 3, "min_friends": 3, "slots_left": 2, "slot_used": false}'::jsonb,
  'no place used so far');

-- Open places: one community per account.
select pg_temp.act(1);
select throws_like($$select public.create_community('premium satu', null)$$, 'Name already used%', 'a refused name');
select is((public.community_creation_status() ->> 'slots_left')::int, 2, 'does not use a place');
select lives_ok($$select public.create_community('Tempat Satu', null)$$, 'first open place');
select is(public.community_creation_status(),
  '{"allowed": false, "premium": false, "friends": 2, "min_friends": 3, "slots_left": 1, "slot_used": true}'::jsonb,
  'one place per account');
select throws_like($$select public.create_community('Tempat Lagi', null)$$, 'You need at least 3 friends%', 'no second one');
select lives_ok($$select public.delete_community((select id from public.communities where name = 'Tempat Satu'))$$, 'deleting it');
select is((public.community_creation_status() ->> 'slots_left')::int, 1, 'does not free the place');

select pg_temp.act(9);
select ok((public.community_creation_status() ->> 'allowed')::boolean, 'an existing owner may use a place too');
select lives_ok($$select public.create_community('Tempat Dua', null)$$, 'last open place');

-- All places used.
select pg_temp.act(5);
select is((public.community_creation_status() ->> 'allowed')::boolean, false, 'a pending request is not a friend');
select throws_like($$select public.create_community('Tempat Tiga', null)$$, 'You need at least 3 friends%', 'too few friends');
select lives_ok($$select public.join_community((select id from public.communities where name = 'Komunitas Lama'))$$, 'joining stays open');
select pg_temp.act(7);
select throws_like($$select public.create_community('Tempat Tiga', null)$$, 'You need at least 3 friends%', 'ended Premium does not count');
select pg_temp.act(6);
select lives_ok($$select public.create_community('Premium Tiga', null)$$, 'Premium still creates');
select pg_temp.act(9);
select lives_ok($$select public.update_community((select id from public.communities where name = 'Komunitas Lama'), 'Komunitas Lama', 'Tetap ada')$$, 'an existing community keeps working');

-- A deleted account keeps its place used; the numbers can change at any time.
reset role;
delete from auth.users where id = pg_temp.uid(1);
select is((select count(*) from private.community_open_slot_uses), 2::bigint, 'place stays used after account deletion');
update private.settings set value = 1 where key = 'community_min_friends';
select pg_temp.act(5);
select ok((public.community_creation_status() ->> 'allowed')::boolean, 'a lower minimum works at once');
reset role;
update private.settings set value = 100 where key = 'community_min_friends';
select pg_temp.act(4);
select is((public.community_creation_status() ->> 'min_friends')::int, 100, 'a higher one too');
select throws_like($$select public.create_community('Banyak Teman Dua', null)$$, 'You need at least 100 friends%', 'and the message shows it');

select * from finish();
rollback;
