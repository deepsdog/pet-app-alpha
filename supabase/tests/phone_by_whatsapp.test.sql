-- 047: the user sends the code by WhatsApp. Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(35);
insert into auth.users(id, email, email_confirmed_at) values
  ('47000000-0000-0000-0000-000000000001', 'w1@example.test', now()),
  ('47000000-0000-0000-0000-000000000002', 'w2@example.test', now()),
  ('47000000-0000-0000-0000-000000000003', 'w3@example.test', null);
create function pg_temp.u(n int) returns uuid language sql as $$ select ('47000000-0000-0000-0000-00000000000' || n)::uuid $$;
create function pg_temp.login(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true) $$;
create function pg_temp.start(n int, l text default 'id') returns text language plpgsql as $$
begin perform pg_temp.login(n); return (select message from public.start_phone_claim(l)); end $$;
create function pg_temp.state(n int) returns text language plpgsql as $$
begin perform pg_temp.login(n); return (select claim from public.my_phone_state()); end $$;
create function pg_temp.send(t text, f text default '6281234567890', r text default '6281100000000') returns void language sql as $$
  select public.receive_phone_claim(r, f, t) $$;
create function pg_temp.phone(n int) returns text language sql as $$
  select phone from auth.users where id = pg_temp.u(n) and phone_confirmed_at is not null $$;

select ok(not has_function_privilege('authenticated', 'public.receive_phone_claim(text, text, text)', 'execute'), 'clients cannot claim a number directly');
select ok(not has_function_privilege('anon', 'public.receive_phone_claim(text, text, text)', 'execute'), 'nor anon');
select ok(has_function_privilege('service_role', 'public.receive_phone_claim(text, text, text)', 'execute'), 'the webhook can');
select ok(not has_function_privilege('anon', 'public.start_phone_claim(text)', 'execute'), 'anon cannot start');
select ok(not has_function_privilege('authenticated', 'private.paid_phone_code_permit(uuid, text)', 'execute'), 'paid permit is not callable');
select ok(not has_table_privilege('authenticated', 'private.phone_claims', 'select'), 'codes are private');

update private.settings set value = 1 where key = 'phone_verification_enabled';
select pg_temp.login(1);
select is((select available from public.my_phone_state()), false, 'hidden without a receiver number');
select throws_like($$select pg_temp.start(1)$$, '%belum tersedia%', 'cannot start without a receiver number');
update private.settings set value = 6281100000000 where key = 'whatsapp_receiver_number';
update private.settings set value = 2 where key = 'phone_verification_enabled';
select throws_like($$select pg_temp.start(1)$$, '%belum tersedia%', 'test mode: ordinary account refused');
update private.settings set value = 1 where key = 'phone_verification_enabled';
select throws_like($$select pg_temp.start(3)$$, '%memenuhi syarat%', 'unconfirmed email refused');
select matches(public.phone_code_permit(pg_temp.u(1), '6281234567890'), 'Perbarui aplikasi', 'paid codes are off');

create temp table m as select pg_temp.start(1) as a, pg_temp.start(1) as again, pg_temp.start(2, 'en') as b;
select matches((select a from m), 'SAYA SENDIRI\. Kode: [0-9A-F]{5}-[0-9A-F]{5}\.', 'message names what is confirmed');
select is((select again from m), (select a from m), 'reopening the screen keeps the code');
select is((select receiver from public.start_phone_claim()), '6281100000000', 'receiver number');
select is(pg_temp.state(1), 'waiting', 'waiting');

select pg_temp.send('halo Kumpaw');
select pg_temp.send(replace((select a from m), '-', ''));
select is(pg_temp.state(1), 'waiting', 'other messages are ignored');
select pg_temp.send((select a from m), r => '6289999999999');
select is(pg_temp.state(1), 'waiting', 'a message to another number is ignored');
select pg_temp.send('Klaim hadiah: ' || substring((select a from m) from '[0-9A-F]{5}-[0-9A-F]{5}'));
select is(pg_temp.state(1), 'edited', 'text without the warning is refused');
select is(pg_temp.phone(1), null, 'and verifies nothing');
select is((select count(*)::int from private.phone_claims where user_id = pg_temp.u(1)), 1, 'code kept for another try');
select pg_temp.send((select a from m), f => null);
select is(pg_temp.state(1), 'hidden', 'hidden number is reported');
select pg_temp.send((select a from m), f => '14155550100');
select is(pg_temp.state(1), 'foreign', 'foreign number is reported');

select pg_temp.send(E'  ' || replace((select a from m), '. ', E'.\n'));
select is(pg_temp.state(1), 'done', 'exact message (spacing aside) verifies');
select is(pg_temp.phone(1), '6281234567890', 'number stored and confirmed');
select is((select masked from public.my_phone_state()), '+62812••••890', 'shown masked');
select pg_temp.send((select a from m), f => '6281300000009');
select is(pg_temp.phone(1), '6281234567890', 'a code works once');

select pg_temp.send((select b from m));
select is(pg_temp.phone(2), '6281234567890', 'English message; newest proof wins');
select is(pg_temp.phone(1), null, 'number left the other account');

update private.settings set value = 2 where key = 'max_phone_codes_per_number_per_day';
select pg_temp.send(pg_temp.start(1));
select is(pg_temp.state(1), 'limit', 'limit per number');

update private.phone_claims set state = 'waiting', expires_at = now() - interval '1 second' where user_id = pg_temp.u(1);
select is(pg_temp.state(1), 'expired', 'expired');
select pg_temp.send((select private.phone_claim_text(code, 'id') from private.phone_claims where user_id = pg_temp.u(1)), f => '6281300000001');
select is(pg_temp.phone(1), null, 'an expired code does nothing');
update private.settings set value = 1 where key = 'max_phone_claims_per_day';
select throws_like($$select pg_temp.start(1)$$, '%Batas permintaan%', 'limit per account');

select pg_temp.login(2);
select lives_ok('select public.remove_my_phone()', 'remove');
select is((select count(*)::int from private.phone_claims where user_id = pg_temp.u(2)), 0, 'claim removed with the number');
select ok(not exists (select 1 from private.phone_claims c where c::text like '%62812%'), 'no number in the claims');
select * from finish();
rollback;
