-- 037: discounts of merchants for Premium users.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.m(n text) returns uuid language sql security definer as $$ select id from public.merchants where name = n $$;
create function pg_temp.o(t text) returns uuid language sql security definer as $$ select id from private.member_offers where applies_to = t $$;
create function pg_temp.offer(kind text, value int, what text, usage text default 'once', min_spend int default null, months int default 3, v text default 'uji-1')
  returns uuid language sql as $$ select public.create_member_offer(pg_temp.m('Uji Grooming'), kind, value, what, 'Hari kerja', min_spend, usage, months, v) $$;
create function pg_temp.redeem(c text) returns text language sql as $$ select public.redeem_member_code(pg_temp.m('Uji Grooming'), c) ->> 'result' $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
create temp table t(k text primary key, v text);
grant all on t to authenticated;

insert into auth.users(id, email) values
  ('a7000000-0000-0000-0000-00000000000a', 'owner@example.test'),
  ('b7000000-0000-0000-0000-00000000000b', 'premium@example.test'),
  ('c7000000-0000-0000-0000-00000000000c', 'admin@example.test'),
  ('d7000000-0000-0000-0000-00000000000d', 'free@example.test');
insert into public.profiles(id, display_name) values
  ('a7000000-0000-0000-0000-00000000000a', 'Pemilik'), ('b7000000-0000-0000-0000-00000000000b', 'Anggota'),
  ('c7000000-0000-0000-0000-00000000000c', 'Pemeriksa'), ('d7000000-0000-0000-0000-00000000000d', 'Gratis')
  on conflict (id) do update set display_name = excluded.display_name;
insert into private.admins(user_id) values ('c7000000-0000-0000-0000-00000000000c');
insert into public.subscriptions(user_id, plan, status, current_period_end)
  values ('b7000000-0000-0000-0000-00000000000b', 'premium', 'active', now() + interval '30 days'),
         ('a7000000-0000-0000-0000-00000000000a', 'premium', 'active', now() + interval '30 days');

-- Making an offer
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select public.register_merchant('Uji Grooming', 'grooming', -6.23, 106.85, null, '0812-0000-1111');
select throws_like($$select pg_temp.offer('percent', 10, 'Mandi')$$, 'Only verified%', 'not before verification');
reset role;
select private.admin_set_merchant_status(pg_temp.m('Uji Grooming'), 'verified');
update public.merchants set featured_until = now() - interval '1 day' where name = 'Uji Grooming';
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select lives_ok($$select pg_temp.offer('percent', 15, 'Mandi')$$, 'a business on Dasar can offer');
select throws_like($$select pg_temp.offer('percent', 4, 'Potong')$$, 'Discount must be 5-100\% or%', 'too small');
select throws_like($$select pg_temp.offer('percent', 101, 'Potong')$$, 'Discount must be%', 'above 100');
select throws_like($$select pg_temp.offer('bonus', 10, 'Potong')$$, 'Discount must be%', 'unknown kind');
select throws_like($$select pg_temp.offer('percent', 10, 'Potong', 'weekly')$$, 'Discount must be%', 'unknown usage');
select throws_like($$select pg_temp.offer('amount', 50000, 'Potong', 'once', 20000)$$, 'Minimum spend%', 'minimum below the discount');
select throws_like($$select pg_temp.offer('percent', 10, 'Potong', 'once', null, 2)$$, 'Invalid period%', 'only offered periods');
select throws_like($$select pg_temp.offer('percent', 10, 'Potong', 'once', null, 3, '')$$, 'Accept the member%', 'terms must be accepted');
select throws_like($$select pg_temp.offer('percent', 10, ' x ')$$, 'Say what%', 'what it is for');
select lives_ok($$select pg_temp.offer('amount', 25000, 'Vitamin', 'monthly', 100000)$$, 'fixed amount');
select lives_ok($$select pg_temp.offer('percent', 5, 'Makanan', 'unlimited')$$, 'unlimited');
select throws_like($$select pg_temp.offer('percent', 10, 'Potong')$$, 'Too many running%', 'at most three');
select throws_ok($$select * from private.member_offers$$, '42501', null, 'no direct access to offers');
select throws_ok($$select * from private.member_codes$$, '42501', null, 'no direct access to codes');
select throws_like($$select public.member_offer_code(pg_temp.o('Mandi'))$$, 'Not for your own%', 'owner cannot use the own discount');
reset role;
select is((select count(*) from private.consent_log where purpose = 'member_discount' and consent_version = 'uji-1'), 3::bigint, 'agreement recorded');

-- Who sees them
select pg_temp.act('d7000000-0000-0000-0000-00000000000d');
select is(public.member_offers() -> 'offers', '[]'::jsonb, 'free user gets no offers');
select is(public.member_offers() ->> 'count', '3', 'only their number');
select throws_like($$select public.member_offer_code(pg_temp.o('Mandi'))$$, 'For Premium members only%', 'free user gets no code');
select throws_like($$select pg_temp.offer('percent', 10, 'Potong')$$, 'Only verified%', 'only the owner offers');
select throws_like($$select public.stop_member_offer(pg_temp.o('Mandi'))$$, 'Discount not found%', 'only the owner stops');
select throws_like($$select pg_temp.redeem('123456')$$, 'Business not found%', 'only the owner checks codes');
select throws_like($$select public.admin_member_offers()$$, 'Administrators only%', 'list for administrators');
select throws_like($$select public.admin_stop_member_offer(pg_temp.o('Mandi'), 'alasan')$$, 'Administrators only%', 'stop for administrators');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
select is(jsonb_array_length(public.member_offers() -> 'offers'), 3, 'member sees all');
select is(public.member_offers() #>> '{offers,0,merchant_name}', 'Uji Grooming', 'with the business');

-- Code and redemption
insert into t select 'c1', public.member_offer_code(pg_temp.o('Mandi')) ->> 'code';
select matches((select v from t where k = 'c1'), '^[0-9]{6}$', 'six digits');
select is(public.member_offer_code(pg_temp.o('Mandi')) ->> 'code', (select v from t where k = 'c1'), 'same code while valid');
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select is(pg_temp.redeem('0'), 'unknown', 'wrong code');
insert into t select 'r1', public.redeem_member_code(pg_temp.m('Uji Grooming'), (select substr(v,1,3) || ' ' || substr(v,4) from t where k = 'c1'))::text;
select is((select v::jsonb ->> 'result' from t where k = 'r1'), 'ok', 'accepted, spaces allowed');
select is((select v::jsonb #>> '{offer,value}' from t where k = 'r1'), '15', 'business sees which discount');
select unalike((select v from t where k = 'r1'), '%b7000000%', 'business does not learn who');
select is(pg_temp.redeem((select v from t where k = 'c1')), 'used', 'only once');
select is((select e ->> 'used_count' from jsonb_array_elements(public.my_member_offers() #> '{0,offers}') e
            where e ->> 'applies_to' = 'Mandi'), '1', 'owner sees the number of uses');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
select throws_like($$select public.member_offer_code(pg_temp.o('Mandi'))$$, 'You have used%', 'once means once');

-- Monthly: free again next month; expired codes are refused
insert into t select 'c2', public.member_offer_code(pg_temp.o('Vitamin')) ->> 'code';
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select is(pg_temp.redeem((select v from t where k = 'c2')), 'ok', 'monthly used');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
select throws_like($$select public.member_offer_code(pg_temp.o('Vitamin'))$$, 'You have used%', 'not twice in a month');
reset role;
update private.member_codes set used_at = used_at - interval '32 days' where offer_id = pg_temp.o('Vitamin');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
insert into t select 'c3', public.member_offer_code(pg_temp.o('Vitamin')) ->> 'code';
reset role;
update private.member_codes set expires_at = now() - interval '1 second' where code = (select v from t where k = 'c3') and used_at is null;
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select is(pg_temp.redeem((select v from t where k = 'c3')), 'expired', 'expired code');

-- Unlimited, and a stopped offer honours a code already shown
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
insert into t select 'c4', public.member_offer_code(pg_temp.o('Makanan')) ->> 'code';
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select is(pg_temp.redeem((select v from t where k = 'c4')), 'ok', 'unlimited');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
insert into t select 'c5', public.member_offer_code(pg_temp.o('Makanan')) ->> 'code';
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.stop_member_offer(pg_temp.o('Makanan'))$$, 'owner stops');
select is(pg_temp.redeem((select v from t where k = 'c5')), 'ok', 'code already shown is honoured');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
select throws_like($$select public.member_offer_code(pg_temp.o('Makanan'))$$, 'This discount is no longer%', 'no new code');

-- Administrator stops with a reason the owner can read
select pg_temp.act('c7000000-0000-0000-0000-00000000000c');
select is(jsonb_array_length(public.admin_member_offers()), 2, 'administrator sees the running ones');
select throws_like($$select public.admin_stop_member_offer(pg_temp.o('Vitamin'), '')$$, 'Enter the reason%', 'reason needed');
select lives_ok($$select public.admin_stop_member_offer(pg_temp.o('Vitamin'), 'Keluhan anggota')$$, 'stopped');
select pg_temp.act('a7000000-0000-0000-0000-00000000000a');
select ok(public.my_member_offers()::text like '%Keluhan anggota%', 'owner sees the reason');

-- Blocks, end of Premium, suspended business
reset role;
insert into public.blocks(blocker, blocked) values ('b7000000-0000-0000-0000-00000000000b', 'a7000000-0000-0000-0000-00000000000a');
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
select is(public.member_offers() ->> 'count', '0', 'blocked business hidden');
reset role;
delete from public.blocks where blocker = 'b7000000-0000-0000-0000-00000000000b';
update public.subscriptions set current_period_end = now() - interval '1 second';
select pg_temp.act('b7000000-0000-0000-0000-00000000000b');
select is(public.member_offers() ->> 'premium', 'false', 'Premium ended');
select is(public.member_offers() -> 'offers', '[]'::jsonb, 'no offers after Premium');
reset role;
select private.admin_set_merchant_status(pg_temp.m('Uji Grooming'), 'suspended');
select pg_temp.act('d7000000-0000-0000-0000-00000000000d');
select is(public.member_offers() ->> 'count', '0', 'suspended business hidden');
reset role;
delete from public.profiles where id = 'b7000000-0000-0000-0000-00000000000b';
select is((select count(*) from private.member_codes where user_id = 'b7000000-0000-0000-0000-00000000000b'), 0::bigint, 'uses deleted with the account');
select * from finish();
rollback;
