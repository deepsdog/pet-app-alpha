-- pgTAP tests for migration 031 (merchant bank account form). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
insert into auth.users(id, email) values
  ('10000000-0000-0000-0000-00000000000a', 'm@example.test'), ('20000000-0000-0000-0000-00000000000b', 'admin@example.test'),
  ('30000000-0000-0000-0000-00000000000c', 'x@example.test');
insert into public.profiles(id, display_name) values
  ('10000000-0000-0000-0000-00000000000a', 'Merchant'), ('20000000-0000-0000-0000-00000000000b', 'Pemeriksa'),
  ('30000000-0000-0000-0000-00000000000c', 'Other')
  on conflict (id) do nothing;
insert into private.admins(user_id) values ('20000000-0000-0000-0000-00000000000b');
insert into public.merchants(id, owner_id, name, category, location, verification_status) values
  ('a0000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000000a', 'Klinik Sehat', 'vet', private.point(-6.2, 106.8), 'verified'),
  ('a0000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-00000000000a', 'Belum Dicek', 'vet', private.point(-6.2, 106.8), 'pending');
create function pg_temp.send(m int, num text) returns void language sql as $$
  select public.submit_payout_account(('a0000000-0000-0000-0000-00000000000' || m)::uuid, 'BCA', num, 'PT Klinik Sehat', 'company', 'v1') $$;
create function pg_temp.settlement() returns bigint language sql as $$ select count(*) from private.merchant_settlement $$;

select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is(public.my_payout_accounts() ->> 'open', 'false', 'form closed after the migration');
select throws_like($$select pg_temp.send(1, '1234567890')$$, '%belum dibuka%', 'cannot send while closed');
reset role;
update private.settings set value = 1 where key = 'payout_form_open';

select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is(jsonb_array_length(public.my_payout_accounts() -> 'businesses'), 1, 'only the verified business is offered');
select throws_like($$select pg_temp.send(2, '1234567890')$$, '%terverifikasi%', 'unverified business refused');
select throws_like($$select pg_temp.send(1, '12ab')$$, '%tidak valid%', 'bad account number refused');
select throws_like($$select public.submit_payout_account('a0000000-0000-0000-0000-000000000001', 'BCA', '1234567890', 'X Y', 'company', '')$$, '%Persetujuan%', 'consent required');
select lives_ok($$select pg_temp.send(1, '123-456 7890')$$, 'form sent, separators removed');
select is(public.my_payout_accounts() #>> '{businesses,0,last4}', '7890', 'owner sees the last four digits');
select ok(public.my_payout_accounts()::text not like '%1234567890%', 'full number is not sent back');
select throws_ok($$select * from private.merchant_payout_accounts$$, '42501', null, 'table not readable');
select throws_like($$select * from public.admin_payout_accounts()$$, '%Khusus admin%', 'owner cannot use the admin list');
select throws_like($$select public.admin_review_payout_account('a0000000-0000-0000-0000-000000000001', now(), 'SBS-1')$$, '%Khusus admin%', 'owner cannot approve');
reset role;

select pg_temp.act('30000000-0000-0000-0000-00000000000c');
select throws_like($$select pg_temp.send(1, '9999999999')$$, '%terverifikasi%', 'another user cannot redirect the money');
select throws_like($$select public.remove_payout_account('a0000000-0000-0000-0000-000000000001')$$, '%tidak ditemukan%', 'another user cannot remove it');
reset role;

select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select is((select account_number from public.admin_payout_accounts()), '1234567890', 'administrator sees the full number');
select throws_like($$select public.admin_review_payout_account('a0000000-0000-0000-0000-000000000001', now() - interval '1 day', 'SBS-1')$$, '%sudah berubah%', 'outdated version cannot be approved');
select throws_like($$select public.admin_review_payout_account('a0000000-0000-0000-0000-000000000001', (select submitted_at from public.admin_payout_accounts()), null)$$, '%alasan%', 'rejection needs a reason');
select lives_ok($$select public.admin_review_payout_account('a0000000-0000-0000-0000-000000000001', (select submitted_at from public.admin_payout_accounts()), 'SBS-0001')$$, 'approved with the settlement ID');
reset role;
select is(pg_temp.settlement(), 1::bigint, 'business can receive online payments');

select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is(public.my_payout_accounts() #>> '{businesses,0,status}', 'active', 'owner sees active');
select pg_temp.send(1, '5555555555');
select is(public.my_payout_accounts() #>> '{businesses,0,status}', 'submitted', 'a change goes back to review');
reset role;
select is(pg_temp.settlement(), 0::bigint, 'a change stops online payment until checked');
select pg_temp.act('20000000-0000-0000-0000-00000000000b');
select public.admin_review_payout_account('a0000000-0000-0000-0000-000000000001', (select submitted_at from public.admin_payout_accounts()), null, 'Nama pemilik tidak sesuai');
reset role;
update private.settings set value = 0 where key = 'payout_form_open';
select pg_temp.act('10000000-0000-0000-0000-00000000000a');
select is(public.my_payout_accounts() #>> '{businesses,0,review_note}', 'Nama pemilik tidak sesuai', 'owner sees the reason');
select lives_ok($$select public.remove_payout_account('a0000000-0000-0000-0000-000000000001')$$, 'owner can remove it while the form is closed');
reset role;
select is((select count(*) from private.merchant_payout_accounts), 0::bigint, 'bank data deleted');
select is((select count(*) from private.consent_log where purpose = 'merchant_payout'), 3::bigint, 'consent and withdrawal logged');
select * from finish();
rollback;
