-- 048: unique profile links.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.id(c text) returns uuid language sql immutable as
  $$select ('a0000000-0000-0000-0000-00000000000' || c)::uuid$$;
create temp table codes(who text, code text);
grant all on codes to authenticated;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A shares the link; B opens it; C never does; D blocked by A.
insert into auth.users(id, email) select pg_temp.id(c), c || '@example.test' from unnest(array['a','b','c','d']) c;
insert into public.profiles(id, display_name) select pg_temp.id(c), upper(c) from unnest(array['a','b','c','d']) c
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set avatar_path = id || '/avatar/1.jpg', bio = 'rahasia';
insert into public.blocks(blocker, blocked) values (pg_temp.id('a'), pg_temp.id('d'));

select ok(not has_function_privilege('anon', f, 'execute'), 'anon cannot call ' || f)
  from unnest(array['public.my_profile_link(boolean)', 'public.open_profile_link(text)', 'public.closed_profile(uuid)',
    'public.can_read_linked_avatar(text)']) f;
select ok(not has_function_privilege('authenticated', 'private.opened_link(uuid,uuid)', 'execute'), 'helper not callable');
select ok(not has_table_privilege('authenticated', 'private.profile_links', 'select'), 'codes not readable');

select pg_temp.act(pg_temp.id('a'));
insert into codes values ('a', public.my_profile_link());
select matches((select code from codes where who = 'a'), '^[0-9a-f]{12}$', 'a code');
select is(public.my_profile_link(), (select code from codes where who = 'a'), 'stays the same');
select is(public.open_profile_link((select code from codes where who = 'a')), pg_temp.id('a'), 'own link');

select pg_temp.act(pg_temp.id('b'));
select isnt(public.my_profile_link(), (select code from codes where who = 'a'), 'unique per user');
select is((select count(*)::int from public.closed_profile(pg_temp.id('a'))), 0, 'closed before the link');
select throws_like($$select public.request_connection(pg_temp.id('a'))$$, 'Profile not available%', 'no request before the link');
select is(public.open_profile_link('000000000000'), null, 'unknown code');
select is(public.open_profile_link(null), null, 'no code');
select is(public.open_profile_link(' ' || upper((select code from codes where who = 'a'))), pg_temp.id('a'), 'opened');
select results_eq($$select display_name, connection, avatar_path from public.closed_profile(pg_temp.id('a'))$$,
  $$select 'A', 'none', pg_temp.id('a') || '/avatar/1.jpg'$$, 'name, photo and button');
select ok(public.can_read_linked_avatar(pg_temp.id('a') || '/avatar/1.jpg'), 'photo open');
select ok(not public.can_read_linked_avatar(pg_temp.id('a') || '/avatar/2.jpg'), 'other files closed');
select throws_like($$select * from public.owner_profile(pg_temp.id('a'))$$, 'Profile not available%', 'profile closed');
select is(public.request_connection(pg_temp.id('a')), 'pending', 'request sent');
select throws_like($$select * from public.owner_profile(pg_temp.id('a'))$$, 'Profile not available%', 'still closed while pending');

select pg_temp.act(pg_temp.id('c'));
select is((select count(*)::int from public.closed_profile(pg_temp.id('a'))), 0, 'nothing without the link');
select ok(not public.can_read_linked_avatar(pg_temp.id('a') || '/avatar/1.jpg'), 'no photo without the link');
select is(public.open_profile_link((select code from codes where who = 'a')), pg_temp.id('a'), 'C opens it too');

select pg_temp.act(pg_temp.id('d'));
select is(public.open_profile_link((select code from codes where who = 'a')), null, 'blocked: like a wrong link');

select pg_temp.act(pg_temp.id('a'));
select public.respond_connection(pg_temp.id('b'), true);
select pg_temp.act(pg_temp.id('b'));
select is((select bio from public.owner_profile(pg_temp.id('a'))), 'rahasia', 'open once accepted');

-- A replaces the link: the old one and what it opened are gone.
select pg_temp.act(pg_temp.id('a'));
select isnt(public.my_profile_link(true), (select code from codes where who = 'a'), 'new code');
select pg_temp.act(pg_temp.id('c'));
select is(public.open_profile_link((select code from codes where who = 'a')), null, 'old link is dead');
select is((select count(*)::int from public.closed_profile(pg_temp.id('a'))), 0, 'C sees nothing again');
select pg_temp.act(pg_temp.id('b'));
select is((select connection from public.owner_profile(pg_temp.id('a'))), 'accepted', 'friends stay friends');

-- Expiry, block after opening, account deletion, limit.
select pg_temp.act(pg_temp.id('a'));
insert into codes values ('a2', public.my_profile_link());
select pg_temp.act(pg_temp.id('c'));
select public.open_profile_link((select code from codes where who = 'a2'));
reset role;
update private.profile_link_visits set expires_at = now() - interval '1 minute';
select pg_temp.act(pg_temp.id('c'));
select is((select count(*)::int from public.closed_profile(pg_temp.id('a'))), 0, 'expired');
select public.open_profile_link((select code from codes where who = 'a2'));
select is((select count(*)::int from public.closed_profile(pg_temp.id('a'))), 1, 'opened again');
reset role;
insert into public.blocks(blocker, blocked) values (pg_temp.id('a'), pg_temp.id('c'));
select pg_temp.act(pg_temp.id('c'));
select ok(not public.can_read_linked_avatar(pg_temp.id('a') || '/avatar/1.jpg'), 'blocked afterwards: photo closed');
select is((select count(*)::int from public.closed_profile(pg_temp.id('a'))), 0, 'blocked afterwards: nothing');
reset role;
update private.settings set value = 1 where key = 'max_profile_link_opens_per_hour';
delete from private.rate_events;
select pg_temp.act(pg_temp.id('b'));
select is(public.open_profile_link('000000000000'), null, 'a wrong code counts');
select throws_ok($$select public.open_profile_link('000000000001')$$, null, null, 'limit reached');
reset role;
delete from auth.users where id = pg_temp.id('a');
select is((select count(*)::int from private.profile_links where user_id = pg_temp.id('a')), 0, 'link removed with the account');

select * from finish();
rollback;
