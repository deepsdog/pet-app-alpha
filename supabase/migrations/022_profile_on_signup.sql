-- 022: every account gets a profile row at sign-up.
-- Before this, the row was only created when the user pressed "Simpan profil".
-- Without it, adding a pet or sending a Flash failed (foreign key to
-- profiles) and saving a bio changed nothing (2026-12-22, new Google account).
begin;

create or replace function private.create_profile_for(p_id uuid, p_meta jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare n text;
begin
  -- First word only: the full name from Google/Facebook/Apple is never shown
  -- to others unless the user types it in the profile.
  n := left(split_part(btrim(regexp_replace(
         coalesce(p_meta ->> 'full_name', p_meta ->> 'name', ''),
         '[[:cntrl:][:space:]]+', ' ', 'g')), ' ', 1), 50);
  if n = '' then n := 'Pemilik anabul'; end if;
  begin
    insert into public.profiles(id, display_name) values (p_id, n)
      on conflict (id) do nothing;
  exception when others then
    -- Reserved or offensive provider name: use the neutral name instead.
    insert into public.profiles(id, display_name) values (p_id, 'Pemilik anabul')
      on conflict (id) do nothing;
  end;
end $$;

create or replace function private.profile_on_signup() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.create_profile_for(new.id, to_jsonb(new) -> 'raw_user_meta_data');
  return new;
exception when others then
  -- Never block a sign-up; the app can still create the profile later.
  raise warning 'profile_on_signup failed: %', sqlerrm;
  return new;
end $$;

revoke all on function private.create_profile_for(uuid, jsonb), private.profile_on_signup()
  from public, anon, authenticated;

drop trigger if exists profile_on_signup on auth.users;
create trigger profile_on_signup after insert on auth.users
  for each row execute function private.profile_on_signup();

-- Accounts that already exist without a profile.
select private.create_profile_for(u.id, to_jsonb(u) -> 'raw_user_meta_data')
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id);

commit;
