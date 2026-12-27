-- 035_signup_consent.sql — every new account agrees to the Terms & Conditions
-- and the Privacy Policy (Pak D 2026-12-27: "setiap user baru harus centang
-- dulu persetujuan privacy").
-- Run once AFTER 001-034. Written to be safely re-runnable. Older app versions
-- keep working (they do not ask).
--
--   * Email sign-up: the box is on the sign-up screen. The version ticked is
--     sent as sign-up metadata and logged when the account is created.
--   * Google, Facebook, Apple: the account is created without a form, so the
--     app asks on the first sign-in, before anything else opens.
--   * Accounts that existed before this migration are not asked.
-- Evidence (who, version, when) is kept in private.consent_log.
begin;

-- "New" starts when this migration first runs; a re-run keeps the first time.
insert into private.settings(key, value, note) values
  ('signup_consent_from', extract(epoch from now()),
   'Accounts created from this time (epoch seconds) must agree to the terms and privacy policy.')
on conflict (key) do nothing;

create index if not exists consent_log_user_purpose on private.consent_log(user_id, purpose);

create or replace function private.has_policy_consent(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.consent_log c
                  where c.user_id = p_user and c.purpose = 'terms_privacy' and c.granted)
$$;

-- True when the app must show the consent screen to the signed-in user.
create or replace function public.policy_consent_needed() returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return not private.has_policy_consent(u) and exists (
    select 1 from auth.users a
     where a.id = u
       and extract(epoch from a.created_at) >=
           (select s.value from private.settings s where s.key = 'signup_consent_from'));
end $$;

create or replace function public.accept_policies(consent_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text := btrim(coalesce(consent_version, ''));
begin
  if char_length(v) not between 1 and 40 then
    raise exception 'Invalid choice / Pilihan tidak valid';
  end if;
  -- One row per version: a double tap or a retry adds nothing.
  perform pg_advisory_xact_lock(hashtextextended('policy_consent:' || u::text, 0));
  if not exists (select 1 from private.consent_log c
                  where c.user_id = u and c.purpose = 'terms_privacy'
                    and c.granted and c.consent_version = v) then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (u, 'terms_privacy', true, v);
  end if;
end $$;

create or replace function private.log_signup_consent() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v text := btrim(coalesce(to_jsonb(new) -> 'raw_user_meta_data' ->> 'policy_consent', ''));
begin
  if char_length(v) between 1 and 40 then
    insert into private.consent_log(user_id, purpose, granted, consent_version)
      values (new.id, 'terms_privacy', true, v);
  end if;
  return new;
exception when others then
  -- Never block a sign-up; the app then asks on the first sign-in.
  raise warning 'log_signup_consent failed: %', sqlerrm;
  return new;
end $$;

drop trigger if exists log_signup_consent on auth.users;
create trigger log_signup_consent after insert on auth.users
  for each row execute function private.log_signup_consent();

revoke all on function private.has_policy_consent(uuid), private.log_signup_consent()
  from public, anon, authenticated;
revoke all on function public.policy_consent_needed(), public.accept_policies(text) from public, anon;
grant execute on function public.policy_consent_needed(), public.accept_policies(text) to authenticated;

commit;
