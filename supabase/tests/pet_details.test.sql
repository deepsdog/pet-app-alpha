-- pgTAP tests for migration 005 (detailed pet profile). Rolled back.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
-- Tests in this file check the 100 m rule with 1-2 strangers and repeated shares;
-- k-anonymity and the anti-teleport limit (013) are covered in map_privacy.test.sql.
update private.settings set value = 1 where key = 'stranger_min_group';
update private.settings set value = 100000 where key = 'max_jump_km';
create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'), ('b0000000-0000-0000-0000-00000000000b', 'b@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Owner A'), ('b0000000-0000-0000-0000-00000000000b', 'Owner B')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.connections(sender, receiver, status) values
  ('a0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b', 'accepted');

select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$insert into public.pets(owner_id, name, species, breed, registered_name, registry, registration_number,
    sex, birth_date, color_markings, microchip_number, sire_name, dam_name, neutered, weight_kg, temperament, titles)
  values (auth.uid(), 'Milo', 'Dog', 'Golden Retriever', 'Milo von Kemang Golden', 'PERKIN', 'PKN-12345',
    'male', date '2022-03-01', 'Golden', '360098765432109', 'Max of Sunrise', 'Bella Golden Star', true, 31.5, 'Friendly', 'BIS Jakarta 2025')$$,
  'owner saves full pedigree details');
select throws_ok($$insert into public.pets(owner_id, name, species, birth_date) values (auth.uid(), 'Future', 'Dog', current_date + 1)$$, '23514', null, 'birth date in the future rejected');
select throws_ok($$insert into public.pets(owner_id, name, species, weight_kg) values (auth.uid(), 'Heavy', 'Dog', -1)$$, '23514', null, 'negative weight rejected');
select throws_ok($$insert into public.pets(owner_id, name, species, sex) values (auth.uid(), 'X', 'Dog', 'other')$$, '23514', null, 'unknown sex value rejected');
select throws_ok($$insert into public.pets(owner_id, name, species, microchip_number) values (auth.uid(), 'X', 'Dog', '12; drop')$$, '23514', null, 'malformed microchip rejected');
select is((select pets -> 0 ->> 'microchip_number' from public.owner_profile(auth.uid())), '360098765432109', 'owner sees own microchip');
reset role;

select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select pets -> 0 ->> 'registered_name' from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'Milo von Kemang Golden', 'friend sees stamboom name');
select is((select pets -> 0 ->> 'dam_name' from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'Bella Golden Star', 'friend sees parents');
select ok((select not (pets -> 0 ? 'microchip_number') from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'microchip hidden by default');
select ok((select not (pets -> 0 ? 'registration_number') from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'registration number hidden by default');
select is((select count(*) from public.pets where owner_id = 'a0000000-0000-0000-0000-00000000000a'), 0::bigint, 'friend cannot read pets table directly');
reset role;

select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
update public.pets set microchip_public = true, registration_public = true where name = 'Milo';
reset role;
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select pets -> 0 ->> 'microchip_number' from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), '360098765432109', 'microchip shown after owner opts in');
select is((select pets -> 0 ->> 'registration_number' from public.owner_profile('a0000000-0000-0000-0000-00000000000a')), 'PKN-12345', 'registration shown after owner opts in');
reset role;

select * from finish();
rollback;
