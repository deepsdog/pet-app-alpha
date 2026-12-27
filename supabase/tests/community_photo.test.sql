-- Community profile picture (migration 036).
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
create function pg_temp.cid() returns uuid language sql security definer as $$
  select id from public.communities where name = 'Kucing Foto' $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email, created_at)
  select (x || '3600000-0000-0000-0000-000000000001')::uuid, x || '@example.test', now() - interval '30 days'
    from unnest(array['a','b','c','d','e']) x;
insert into public.profiles(id, display_name)
  select (x || '3600000-0000-0000-0000-000000000001')::uuid, 'User ' || x from unnest(array['a','b','c','d','e']) x
  on conflict (id) do update set display_name = excluded.display_name;
update public.profiles set created_at = now() - interval '30 days' where id::text like '_3600000%';
insert into public.pets(owner_id, name, species)
  select (x || '3600000-0000-0000-0000-000000000001')::uuid, 'Pet', 'Cat' from unnest(array['b','c','d']) x;
insert into storage.objects(bucket_id, name, metadata) values
  ('pet-media', 'a3600000-0000-0000-0000-000000000001/community/1.jpg', '{"size": 1000, "mimetype": "image/jpeg"}'),
  ('pet-media', 'a3600000-0000-0000-0000-000000000001/community/2.jpg', '{"size": 1000, "mimetype": "image/jpeg"}'),
  ('pet-media', 'a3600000-0000-0000-0000-000000000001/community/big.jpg', '{"size": 9000000, "mimetype": "image/jpeg"}'),
  ('pet-media', 'a3600000-0000-0000-0000-000000000001/community/x.png', '{"size": 1000, "mimetype": "image/png"}'),
  ('pet-media', 'a3600000-0000-0000-0000-000000000001/pets/1.jpg', '{"size": 1000, "mimetype": "image/jpeg"}'),
  ('pet-media', 'b3600000-0000-0000-0000-000000000001/community/1.jpg', '{"size": 1000, "mimetype": "image/jpeg"}');

select ok(not has_function_privilege('anon', 'public.set_community_photo(uuid,text)', 'execute'), 'anon cannot set a picture');
select ok(not has_function_privilege('anon', 'public.list_communities(text)', 'execute'), 'anon cannot list communities');
select ok(not has_table_privilege('authenticated', 'public.communities', 'update'), 'no direct update of communities');

select pg_temp.act('a3600000-0000-0000-0000-000000000001');
select lives_ok($$select public.create_community('Kucing Foto', null)$$, 'A creates a community');
select is((select photo_path from public.list_communities('Kucing Foto')), null, 'no picture at first');
select throws_like($$select public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/community/none.jpg')$$, 'Upload not found%', 'file must exist');
select throws_like($$select public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/community/big.jpg')$$, 'Photo must be JPEG%', 'too large');
select throws_like($$select public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/community/x.png')$$, 'Photo must be JPEG%', 'not JPEG');
select throws_like($$select public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/pets/1.jpg')$$, 'Invalid file%', 'only the community folder');
select throws_like($$select public.set_community_photo(pg_temp.cid(), 'b3600000-0000-0000-0000-000000000001/community/1.jpg')$$, 'Invalid file%', 'not a file of somebody else');
select is(public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/community/1.jpg'), null, 'first picture: nothing to clean up');

select pg_temp.act('b3600000-0000-0000-0000-000000000001');
select is((select photo_path from public.list_communities('Kucing Foto')), 'a3600000-0000-0000-0000-000000000001/community/1.jpg', 'a non-member sees the picture in the list');
select is((select count(*) from storage.objects where name like 'a3600000%'), 1::bigint, 'and may read only that file of A');
select throws_like($$select public.set_community_photo(pg_temp.cid(), 'b3600000-0000-0000-0000-000000000001/community/1.jpg')$$, 'Only the owner%', 'a non-owner cannot set it');
select throws_like($$select public.set_community_photo(pg_temp.cid(), null)$$, 'Only the owner%', 'or remove it');
select public.join_community(pg_temp.cid());
select throws_like($$select public.set_community_photo(pg_temp.cid(), null)$$, 'Only the owner%', 'a member cannot either');

select pg_temp.act('a3600000-0000-0000-0000-000000000001');
select is(public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/community/2.jpg'), 'a3600000-0000-0000-0000-000000000001/community/1.jpg', 'replacing returns the old file');
select throws_like($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'Invalid target%', 'owner cannot report the own picture');

-- Reports: distinct trusted reporters only (E has no pet).
select pg_temp.act('b3600000-0000-0000-0000-000000000001');
select throws_like($$select public.report_community_photo(pg_temp.cid(), ' ')$$, 'Reason required%', 'reason required');
select lives_ok($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'B reports');
select lives_ok($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'B reports again');
select pg_temp.act('e3600000-0000-0000-0000-000000000001');
select lives_ok($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'E reports (not trusted)');
select pg_temp.act('c3600000-0000-0000-0000-000000000001');
select lives_ok($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'C reports');
select isnt((select photo_path from public.list_communities('Kucing Foto')), null, 'two trusted reporters: still shown');
select pg_temp.act('d3600000-0000-0000-0000-000000000001');
select lives_ok($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'D reports');
select is((select photo_path from public.list_communities('Kucing Foto')), null, 'three trusted reporters: hidden');
select is((select count(*) from storage.objects where name like 'a3600000%'), 0::bigint, 'and the file cannot be read');
select throws_like($$select public.report_community_photo(pg_temp.cid(), 'Spam')$$, 'Picture not found%', 'nothing left to report');

-- A new picture is shown again; a blocked user does not see it.
select pg_temp.act('a3600000-0000-0000-0000-000000000001');
select public.set_community_photo(pg_temp.cid(), 'a3600000-0000-0000-0000-000000000001/community/1.jpg');
select isnt((select photo_path from public.list_communities('Kucing Foto')), null, 'a new picture is shown');
reset role;
insert into public.blocks(blocker, blocked) values ('a3600000-0000-0000-0000-000000000001', 'c3600000-0000-0000-0000-000000000001');
select pg_temp.act('c3600000-0000-0000-0000-000000000001');
select is((select count(*) from storage.objects where name like 'a3600000%'), 0::bigint, 'a blocked user cannot read the file');

-- Handover (008 L5): the picture of the leaving owner goes.
reset role;
delete from public.profiles where id = 'a3600000-0000-0000-0000-000000000001';
select results_eq($$select owner, photo_path from public.communities where name = 'Kucing Foto'$$,
  $$values ('b3600000-0000-0000-0000-000000000001'::uuid, null::text)$$, 'new owner, no picture');
select pg_temp.act('b3600000-0000-0000-0000-000000000001');
select lives_ok($$select public.set_community_photo(pg_temp.cid(), 'b3600000-0000-0000-0000-000000000001/community/1.jpg')$$, 'the new owner sets a picture');
select is(public.set_community_photo(pg_temp.cid(), null), 'b3600000-0000-0000-0000-000000000001/community/1.jpg', 'and removes it');
select is((select photo_path from public.list_communities('Kucing Foto')), null, 'no picture');

select * from finish();
rollback;
