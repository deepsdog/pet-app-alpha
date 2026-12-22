-- 0.5.8 (migration 012): community editing and demo merchants.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email) values
  ('a2000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b2000000-0000-0000-0000-00000000000b', 'b@example.test');
insert into public.profiles(id, display_name) values
  ('a2000000-0000-0000-0000-00000000000a', 'Ana'), ('b2000000-0000-0000-0000-00000000000b', 'Budi')
  on conflict (id) do update set display_name = excluded.display_name;

-- 1. Community editing
select ok(not has_function_privilege('anon', 'public.update_community(uuid,text,text)', 'execute'), 'anon cannot edit communities');
select pg_temp.act('a2000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.create_community('Kucing Tebet', 'Awal')$$, 'A creates a community');
select lives_ok($$select public.create_community('Anjing Kemang', null)$$, 'A creates a second community');
select lives_ok($$select public.update_community((select id from public.communities where name = 'Kucing Tebet'), '  Kucing   Tebet Raya ', ' Kumpul tiap Minggu ')$$, 'owner edits name and description');
reset role;
select results_eq($$select name, description from public.communities where owner = 'a2000000-0000-0000-0000-00000000000a' and name like 'Kucing%'$$,
  $$values ('Kucing Tebet Raya'::text, 'Kumpul tiap Minggu'::text)$$, 'name and description saved, whitespace cleaned');
select pg_temp.act('a2000000-0000-0000-0000-00000000000a');
select throws_like($$select public.update_community((select id from public.communities where name = 'Kucing Tebet Raya'), 'anjing kemang', null)$$, 'Name already used%', 'cannot take another community''s name');
select lives_ok($$select public.update_community((select id from public.communities where name = 'Kucing Tebet Raya'), 'Kucing Tebet Raya', '')$$, 'same name keeps working; empty description clears it');
select throws_like($$select public.update_community((select id from public.communities where name = 'Kucing Tebet Raya'), 'ab', null)$$, 'Name must be 3-60%', 'too short name rejected');
select throws_like($$select public.update_community((select id from public.communities where name = 'Kucing Tebet Raya'), 'Kucing', repeat('x', 501))$$, 'Description max 500%', 'too long description rejected');
reset role;
select is((select description from public.communities where name = 'Kucing Tebet Raya'), null, 'description cleared');
select pg_temp.act('b2000000-0000-0000-0000-00000000000b');
select throws_like($$select public.update_community((select c.id from public.list_communities('Kucing') c limit 1), 'Diambil alih', null)$$, 'Only the owner can edit%', 'non-owner cannot edit');
reset role;

-- 2. Demo merchants
select is((select count(*) from public.merchants where is_demo), 15::bigint, '15 demo merchants');
select results_eq($$select category, count(*) from public.merchants where is_demo group by category order by category$$,
  $$values ('grooming'::text, 5::bigint), ('pet_shop', 5), ('vet', 5)$$, '5 vets, 5 pet shops, 5 grooming salons');
select throws_ok($$insert into public.merchants(name, category, location) values ('Tanpa pemilik', 'vet', private.point(-6.2, 106.8))$$,
  '23514', null, 'only demo rows may have no owner');
select pg_temp.act('b2000000-0000-0000-0000-00000000000b');
select is((select count(*) from public.map_merchants('vet') where is_demo), 5::bigint, 'demo vets shown on the map search');
select ok((select bool_and(latitude is not null and longitude is not null) from public.map_merchants()), 'demo merchants have map positions');
select is((select count(*) from public.map_merchants(null, 'Kemang')), 1::bigint, 'search also matches the address');
select throws_like($$select public.request_booking('d0000000-0000-4000-8000-000000000101', 'Vaksin', now() + interval '2 days')$$,
  'Business not available%', 'demo merchants cannot be booked');
reset role;
delete from public.merchants where is_demo;
select is((select count(*) from public.merchants where is_demo), 0::bigint, 'demo data removable with one statement');

select * from finish();
rollback;
