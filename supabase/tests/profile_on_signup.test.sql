-- 022: a new account can use the app without pressing "Simpan profil". Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(10);
insert into auth.users(id, email, raw_user_meta_data) values
  ('22000000-0000-0000-0000-000000000001', 'n1@example.test', '{"full_name":"Sari  Dewi"}'),
  ('22000000-0000-0000-0000-000000000002', 'n2@example.test', '{}'),
  ('22000000-0000-0000-0000-000000000003', 'n3@example.test', '{"name":"Admin Kumpaw"}'),
  ('22000000-0000-0000-0000-000000000004', 'n4@example.test', '{"name":"kontol"}'),
  ('22000000-0000-0000-0000-000000000005', 'n5@example.test', jsonb_build_object('name', repeat('a', 80)));
insert into auth.users(id, email) values ('22000000-0000-0000-0000-000000000006', 'n6@example.test');
create function pg_temp.nm(n int) returns text language sql as $$
  select display_name from public.profiles where id = ('22000000-0000-0000-0000-00000000000' || n)::uuid $$;
select is(pg_temp.nm(1), 'Sari', 'only the first name from the provider is used');
select is(pg_temp.nm(2), 'Pemilik anabul', 'no name: neutral name');
select is(pg_temp.nm(3), 'Pemilik anabul', 'reserved name replaced');
select is(pg_temp.nm(4), 'Pemilik anabul', 'offensive name replaced');
select is(char_length(pg_temp.nm(5)), 50, 'long name cut to 50');
select is(pg_temp.nm(6), 'Pemilik anabul', 'null metadata handled');
select ok(not has_function_privilege('authenticated', 'private.create_profile_for(uuid, jsonb)', 'execute'), 'clients cannot call it');
-- The two actions that failed on 2026-12-22.
select set_config('request.jwt.claims', '{"sub":"22000000-0000-0000-0000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$insert into public.pets(owner_id, name, species) values (auth.uid(), 'Mochi', 'Cat')$$, 'new account can add a pet');
update public.profiles set bio = 'Halo' where id = auth.uid();
select is((select bio from public.profiles where id = auth.uid()), 'Halo', 'bio is really saved');
select lives_ok($$insert into public.profiles(id, display_name) values (auth.uid(), 'Rina') on conflict (id) do update set display_name = excluded.display_name$$, 'renaming still works');
select * from finish();
rollback;
