-- Migration 028: photo posts must show an animal.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();
update private.settings set value = 1 where key = 'post_photo_check';

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.up(p_name text, p_mime text default 'image/jpeg') returns void
language sql as $$
  insert into storage.objects(bucket_id, name, metadata)
  values ('pet-posts', 'a0000000-0000-0000-0000-00000000000a/p/' || p_name,
          jsonb_build_object('size', 1000, 'mimetype', p_mime))
$$;
create function pg_temp.post(p_name text, p_kind text default 'photo') returns uuid
language sql as $$
  select public.create_pet_post((select id from public.pets where name = 'Milo'), p_kind,
    'a0000000-0000-0000-0000-00000000000a/p/' || p_name, null, p_name, null, 'public')
$$;
-- What the Edge Function does, as the service role.
create function pg_temp.check_photo(p_name text, p_score numeric) returns boolean
language sql security definer as $$
  select public.admin_record_post_photo(f, (select object_id from public.admin_post_photo(f)), p_score)
    from (values ('a0000000-0000-0000-0000-00000000000a/p/' || p_name)) v(f)
$$;
create function pg_temp.reason(p_name text) returns text language sql security definer as $$
  select coalesce(hidden_reason, 'visible') || case when hidden_at is null then '' else ' hidden' end
    from public.pet_posts where caption = p_name
$$;
create function pg_temp.swap_file(p_name text) returns void language sql security definer as $$
  delete from storage.objects where name like '%/p/' || p_name;
$$;
grant execute on all functions in schema pg_temp to anon, authenticated;

insert into auth.users(id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'b@example.test');
insert into public.profiles(id, display_name) values
  ('a0000000-0000-0000-0000-00000000000a', 'Ana'),
  ('b0000000-0000-0000-0000-00000000000b', 'Budi')
  on conflict (id) do update set display_name = excluded.display_name;
insert into public.pets(owner_id, name, species) values
  ('a0000000-0000-0000-0000-00000000000a', 'Milo', 'Dog');

-- Only the service role stores verdicts or lists waiting photos.
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute')
          and has_function_privilege('service_role', f, 'execute'), f || ' is for the service role only')
  from unnest(array['public.admin_post_photo(text)', 'public.admin_record_post_photo(text, uuid, numeric)',
                    'public.admin_pending_post_photos(int)']) f;
select ok(not has_table_privilege('authenticated', 'private.post_photo_checks', 'select'), 'verdicts are not readable by users');

select pg_temp.act('a0000000-0000-0000-0000-00000000000a');

-- Checked, animal found.
select pg_temp.up('cat.jpg');
select ok(pg_temp.check_photo('cat.jpg', 0.99), 'high score passes');
select lives_ok($$select pg_temp.post('cat.jpg')$$, 'photo with an animal is posted');
select is(pg_temp.reason('cat.jpg'), 'visible', 'and visible at once');

-- Checked, no animal.
select pg_temp.up('selfie.jpg');
select ok(not pg_temp.check_photo('selfie.jpg', 0.01), 'low score fails');
select throws_like($$select pg_temp.post('selfie.jpg')$$, 'No animal found in this photo%', 'photo without an animal is refused');

-- Replacing the file under the same name does not keep the good verdict.
select pg_temp.up('swap.jpg');
select pg_temp.check_photo('swap.jpg', 0.99);
select pg_temp.swap_file('swap.jpg');
select pg_temp.up('swap.jpg');
select lives_ok($$select pg_temp.post('swap.jpg')$$, 'replaced file can be posted');
select is(pg_temp.reason('swap.jpg'), 'photo_check hidden', 'but waits for its own check');

-- The file of a post cannot be replaced afterwards.
select pg_temp.swap_file('cat.jpg');
select throws_like($$select pg_temp.up('cat.jpg')$$, '%row-level security%', 'file of an existing post cannot be uploaded again');

-- Older app: posted without a check.
select pg_temp.up('old1.jpg');
select pg_temp.up('old2.jpg');
select lives_ok($$select pg_temp.post(n) from unnest(array['old1.jpg', 'old2.jpg']) n$$, 'older app versions can still post');
select is(pg_temp.reason('old1.jpg'), 'photo_check hidden', 'hidden until checked');
select ok(exists (select 1 from public.pet_feed() where caption = 'old1.jpg' and hidden), 'the owner sees it, marked hidden');
select pg_temp.act('b0000000-0000-0000-0000-00000000000b');
select is((select array_agg(caption order by caption) from public.explore_posts()), array['cat.jpg'], 'others see only checked photos');
reset role;
select ok(private.post_photos_waiting(), 'the job has work');
select is((select count(*)::int from public.admin_pending_post_photos(10)), 3, 'waiting photos are listed');
select ok(pg_temp.check_photo('old1.jpg', 0.9), 'waiting photo with an animal');
select is(pg_temp.reason('old1.jpg'), 'visible', 'becomes visible');
select ok(not pg_temp.check_photo('old2.jpg', 0.02), 'waiting photo without an animal');
select is(pg_temp.reason('old2.jpg'), 'no_animal hidden', 'stays hidden');
select ok(exists (select 1 from private.pet_posts_review where caption = 'old2.jpg'), 'and is in the review list');

-- A photo that keeps failing is left to the administrator.
select public.admin_pending_post_photos(10) from generate_series(1, 4);
select is((select count(*)::int from public.admin_pending_post_photos(10)), 0, 'at most 5 tries');
select ok(not private.post_photos_waiting(), 'then the job rests');

-- A post hidden by reports is not shown again by a late check.
update public.pet_posts set hidden_reason = 'reports' where caption = 'swap.jpg';
select pg_temp.check_photo('swap.jpg', 0.99);
select is(pg_temp.reason('swap.jpg'), 'reports hidden', 'reported posts stay hidden');

-- Videos are not checked; the setting turns the check off.
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select pg_temp.up('clip.mp4', 'video/mp4');
select lives_ok($$select pg_temp.post('clip.mp4', 'video')$$, 'video needs no check');
select is(pg_temp.reason('clip.mp4'), 'visible', 'video is visible at once');
reset role;
update private.settings set value = 0 where key = 'post_photo_check';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select pg_temp.up('off.jpg');
select lives_ok($$select pg_temp.post('off.jpg')$$, 'check turned off');
select is(pg_temp.reason('off.jpg'), 'visible', 'then photos are visible at once');
select pg_temp.up('off2.jpg');
select ok(pg_temp.check_photo('off2.jpg', 0.01), 'and the function refuses no photo');
reset role;
update private.settings set value = 1 where key = 'post_photo_check';
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select pg_temp.up('on.jpg');
select ok(not pg_temp.check_photo('on.jpg', 0.01), 'turned on again it does');

select * from finish();
rollback;
