-- pgTAP tests for migration 020 (live location for friends + merchant inbox). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.act_anon() returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', '{"role":"anon"}', true); perform set_config('role', 'anon', true); end $$;
create function pg_temp.as_admin() returns void language plpgsql as $$
begin perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- A shares live, B = accepted friend, C = stranger, D = friend who blocked A later.
insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('c0000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('d0000000-0000-0000-0000-00000000000d', 'd@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'),
  ('b0000000-0000-0000-0000-00000000000b', 'Budi'),
  ('c0000000-0000-0000-0000-00000000000c', 'Cici'),
  ('d0000000-0000-0000-0000-00000000000d', 'Dodi')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted'),
  ('d0000000-0000-0000-0000-00000000000d', 'a0000000-0000-0000-0000-00000000000a', 'accepted');

-- 1. Live location
select pg_temp.act_anon();
select throws_ok($$select public.start_live_location(15)$$, '42501', null, 'anon cannot start live');
select throws_ok($$select public.friends_live_locations()$$, '42501', null, 'anon cannot read live');

select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_like($$select public.start_live_location(45)$$, '%15, 30%', 'only 15/30/60 minutes');
select throws_ok($$select * from public.live_locations$$, '42501', null, 'table not readable directly');
select throws_ok($$insert into public.live_locations(owner_id, expires_at) values (auth.uid(), now() + interval '5 minutes')$$,
  '42501', null, 'table not writable directly');
select is(public.update_live_location(-6.2, 106.8), false, 'update without session returns false');
select ok(public.start_live_location(30) between now() + interval '29 minutes' and now() + interval '31 minutes', 'start returns expiry');
select is((select count(*) from public.my_live_location()), 1::bigint, 'own session visible');
select throws_like($$select public.update_live_location(95, 106.8)$$, '%Invalid location%', 'latitude validated');
select throws_like($$select public.update_live_location('NaN'::double precision, 1)$$, '%Invalid location%', 'NaN rejected');
select is(public.update_live_location(-6.2088123, 106.8456789, 12), true, 'first update accepted');

select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.friends_live_locations()), 1::bigint, 'friend sees live position');
select is((select display_name from public.friends_live_locations()), 'Ana', 'friend sees name');
select is((select latitude from public.friends_live_locations()), -6.208812::double precision, 'rounded to 6 decimals');

select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.friends_live_locations()), 0::bigint, 'stranger sees nothing');

-- rate limit: an immediate second update is ignored, not an error
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(public.update_live_location(-6.3, 106.9), true, 'quick update returns true');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select latitude from public.friends_live_locations()), -6.208812::double precision, 'quick update ignored (5 s)');

-- older update time: the next update is accepted
select pg_temp.as_admin();
update public.live_locations set updated_at = now() - interval '6 seconds' where owner_id = 'a0000000-0000-0000-0000-00000000000a';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(public.update_live_location(-6.3, 106.9), true, 'later update accepted');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select latitude from public.friends_live_locations()), -6.3::double precision, 'friend sees new position');

-- D blocks A: D no longer sees A
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select is((select count(*) from public.friends_live_locations()), 1::bigint, 'second friend sees live');
select pg_temp.as_admin();
insert into public.blocks(blocker, blocked) values ('d0000000-0000-0000-0000-00000000000d', 'a0000000-0000-0000-0000-00000000000a');
select pg_temp.act('d0000000-0000-0000-0000-00000000000d');
select is((select count(*) from public.friends_live_locations()), 0::bigint, 'blocked: hidden');

-- stale position hidden
select pg_temp.as_admin();
update public.live_locations set updated_at = now() - interval '11 minutes' where owner_id = 'a0000000-0000-0000-0000-00000000000a';
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.friends_live_locations()), 0::bigint, 'stale (>10 min) hidden');

-- expired session: hidden and update returns false (row removed)
select pg_temp.as_admin();
update public.live_locations set started_at = now() - interval '40 minutes', expires_at = now() - interval '10 minutes',
       updated_at = now() - interval '1 minute' where owner_id = 'a0000000-0000-0000-0000-00000000000a';
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.friends_live_locations()), 0::bigint, 'expired hidden');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select is(public.update_live_location(-6.3, 106.9), false, 'expired: update returns false');
select is((select count(*) from public.my_live_location()), 0::bigint, 'expired: no own session');

-- restart + stop
select ok(public.start_live_location(60) > now() + interval '59 minutes', 'restart 60 min');
select lives_ok($$select public.stop_live_location()$$, 'stop');
select is((select count(*) from public.my_live_location()), 0::bigint, 'stopped');
select pg_temp.as_admin();
select is((select count(*) from public.live_locations), 0::bigint, 'row deleted on stop (no history)');

-- account deletion cascades
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.start_live_location(15)$$, 'start again');
select pg_temp.as_admin();
delete from auth.users where id = 'a0000000-0000-0000-0000-00000000000a';
select is((select count(*) from public.live_locations), 0::bigint, 'deleted with account');

-- 2. Merchant inbox
select pg_temp.as_admin();
insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, city, area, consent_version)
values ('c0000000-0000-0000-0000-00000000000c', 'Klinik Sehat', array['vet'], 'Cici', '081234567890', 'Jakarta', 'Tebet', 'v1');

select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is(public.am_i_admin(), false, 'B is not admin');
select is(public.admin_new_merchant_applications_count(), 0, 'non-admin count is 0');
select throws_like($$select * from public.admin_merchant_applications()$$, '%Administrators only%', 'non-admin cannot list');
select throws_like($$select public.admin_update_merchant_application((select id from public.merchant_applications limit 1), 'contacted')$$,
  '%Administrators only%', 'non-admin cannot update');
select throws_ok($$select * from private.admins$$, '42501', null, 'admins table private');
select throws_ok($$insert into private.admins(user_id) values (auth.uid())$$, '42501', null, 'cannot make self admin');

select pg_temp.as_admin();
insert into private.admins(user_id) values ('b0000000-0000-0000-0000-00000000000b');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is(public.am_i_admin(), true, 'B is admin');
select is(public.admin_new_merchant_applications_count(), 1, 'one new application');
select is((select phone from public.admin_merchant_applications()), '081234567890', 'admin sees contact phone');
select is((select count(*) from public.admin_merchant_applications('approved')), 0::bigint, 'status filter');
select throws_like($$select * from public.admin_merchant_applications('x')$$, '%Invalid status%', 'bad filter');
select lives_ok($$select public.admin_update_merchant_application((select id from public.admin_merchant_applications()), 'contacted', ' Sudah ditelepon ')$$,
  'admin sets status');
select is((select status || '|' || admin_note from public.admin_merchant_applications()), 'contacted|Sudah ditelepon', 'status + note saved');
select is(public.admin_new_merchant_applications_count(), 0, 'no more new');
select throws_like($$select public.admin_update_merchant_application((select id from public.admin_merchant_applications()), 'bogus')$$,
  '%Invalid status%', 'bad status');

-- applicant still cannot see the admin note
select pg_temp.act('c0000000-0000-0000-0000-00000000000c');
select throws_ok($$select admin_note from public.merchant_applications$$, '42501', null, 'applicant cannot read admin note');

-- documents: admin can read, others cannot
select pg_temp.as_admin();
insert into storage.objects(bucket_id, name) values ('merchant-docs', 'c0000000-0000-0000-0000-00000000000c/ktp.jpg');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from storage.objects where bucket_id = 'merchant-docs'), 1::bigint, 'admin sees applicant document');
select pg_temp.as_admin();
delete from private.admins;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select count(*) from storage.objects where bucket_id = 'merchant-docs'), 0::bigint, 'non-admin sees no other documents');

select * from finish();
rollback;
