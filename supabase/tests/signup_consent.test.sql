-- 035: new accounts agree to the terms and privacy policy. Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(14);
insert into auth.users(id, email, created_at, raw_user_meta_data) values
  ('35000000-0000-0000-0000-000000000001', 'old@example.test', now() - interval '400 days', '{}'),
  ('35000000-0000-0000-0000-000000000002', 'google@example.test', now() + interval '1 minute', '{"full_name":"Sari"}'),
  ('35000000-0000-0000-0000-000000000003', 'email@example.test', now() + interval '1 minute', '{"policy_consent":"terms-privacy-1.13"}'),
  ('35000000-0000-0000-0000-000000000004', 'bad@example.test', now() + interval '1 minute', jsonb_build_object('policy_consent', repeat('x', 41)));
create function pg_temp.login(n int) returns void language sql as $$
  select set_config('request.jwt.claims', format('{"sub":"35000000-0000-0000-0000-00000000000%s","role":"authenticated"}', n), true) $$;
create function pg_temp.logged(n int) returns bigint language sql as $$
  select count(*) from private.consent_log
   where user_id = ('35000000-0000-0000-0000-00000000000' || n)::uuid and purpose = 'terms_privacy' and granted $$;

select is(pg_temp.logged(3), 1::bigint, 'email sign-up: ticked box logged with the account');
select is(pg_temp.logged(2), 0::bigint, 'Google sign-up: nothing assumed');
select is(pg_temp.logged(4), 0::bigint, 'invalid version not logged');

select pg_temp.login(1);
select ok(not policy_consent_needed(), 'account from before is not asked');
select pg_temp.login(3);
select ok(not policy_consent_needed(), 'email account that ticked the box is not asked again');
select pg_temp.login(4);
select ok(policy_consent_needed(), 'account without a valid consent is asked');
select pg_temp.login(2);
select ok(policy_consent_needed(), 'new Google account is asked');
set local role authenticated;
select throws_ok($$select accept_policies('  ')$$, 'Invalid choice / Pilihan tidak valid', 'version required');
select lives_ok($$select accept_policies('terms-privacy-1.13')$$, 'accept');
select lives_ok($$select accept_policies('terms-privacy-1.13')$$, 'accept twice');
select ok(not policy_consent_needed(), 'not asked after accepting');
reset role;
select is(pg_temp.logged(2), 1::bigint, 'logged once');
select ok(not has_function_privilege('anon', 'public.accept_policies(text)', 'execute')
      and not has_function_privilege('anon', 'public.policy_consent_needed()', 'execute'), 'signed-in users only');
select set_config('request.jwt.claims', '', true);
select throws_ok($$select policy_consent_needed()$$, 'Authentication required / Perlu masuk akun', 'login required');
select * from finish();
rollback;
