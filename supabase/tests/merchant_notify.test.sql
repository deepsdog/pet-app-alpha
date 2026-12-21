-- 021: merchant application email trigger (no Vault/pg_net here: no-op).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(5);
select has_trigger('public', 'merchant_applications', 'merchant_application_notify', 'notify trigger installed');
select is(private.html_escape('<b>"A&B"</b>'), '&lt;b&gt;&quot;A&amp;B&quot;&lt;/b&gt;', 'html escaped');
select ok(not has_function_privilege('authenticated', 'private.notify_merchant_application()', 'execute'), 'clients cannot call notify');
-- Without Vault secrets the trigger is a no-op and the insert succeeds.
insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000000a1', 'n@example.com');
insert into public.profiles(id, display_name) values ('00000000-0000-0000-0000-0000000000a1', 'Notif')
  on conflict (id) do nothing;
select lives_ok($$
  insert into public.merchant_applications(user_id, business_name, categories, contact_name, phone, city, area, consent_version)
  values ('00000000-0000-0000-0000-0000000000a1', 'Groom <Ceria>', array['grooming'], 'Budi', '0812-3456-7890', 'Jakarta', 'Cilandak', 'v1')
$$, 'application insert still works');
select is((select count(*)::int from public.merchant_applications where business_name = 'Groom <Ceria>'), 1, 'row stored');
select * from finish();
rollback;
