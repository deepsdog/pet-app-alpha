-- 026: verify the user's own phone number (one-time code by WhatsApp), so
-- friends can find them by number. Matching itself exists since 007/008 and
-- only accepts auth.users.phone with phone_confirmed_at.
--
-- Supabase Auth creates and checks the code (updateUser + verifyOtp
-- 'phone_change'). Its "Send SMS" hook calls the Edge Function send-otp, which
-- asks phone_code_permit() before every (paid) message.
--
-- OFF until activated: phone_verification_enabled = 0 refuses every code and
-- the app hides the feature. See docs/PHONE_VERIFICATION.md.
begin;

insert into private.settings(key, value, note) values
  ('phone_verification_enabled', 0, '0 = off, 1 = on for everyone, 2 = test: accounts in private.admins only.'),
  ('max_phone_codes_per_day', 5, 'Codes one account may request per 24 h.'),
  ('max_phone_codes_per_number_per_day', 5, 'Codes sent to one number per 24 h, all accounts.'),
  ('max_phone_codes_total_per_day', 200, 'Cost ceiling: codes per 24 h for the whole app.')
on conflict (key) do nothing;

-- Only a hash of the number is kept; rows older than 48 h are deleted on the
-- next request. user_id becomes null
-- when the account is deleted, so deleting it does not reset the limits.
create table if not exists private.phone_code_sends(
  id bigint generated always as identity primary key,
  user_id uuid references auth.users(id) on delete set null,
  phone_hash text not null,
  at timestamptz not null default now()
);
create index if not exists phone_code_sends_at on private.phone_code_sends(at);

create or replace function private.phone_verification_on(u uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select case coalesce(private.setting('phone_verification_enabled'), 0)
           when 1 then true
           when 2 then exists (select 1 from private.admins a where a.user_id = u)
           else false end
$$;

-- Returns 'ok' (and counts the message) or the reason for refusing it.
create or replace function public.phone_code_permit(p_user uuid, p_phone text) returns text
language plpgsql security definer set search_path = '' as $$
declare h text; since timestamptz := now() - interval '24 hours';
begin
  if not private.phone_verification_on(p_user) then
    return 'Phone verification is not available yet / Verifikasi nomor HP belum tersedia';
  end if;
  -- Indonesian mobile numbers only: foreign numbers cost far more and are the
  -- usual target of SMS pumping fraud.
  if p_phone is null or p_phone !~ '^628[0-9]{7,11}$' then
    return 'Only Indonesian mobile numbers can be used / Hanya nomor HP Indonesia yang dapat dipakai';
  end if;
  -- An existing account with a verified email or a Google/Facebook/Apple login.
  if not exists (
    select 1 from auth.users a
     where a.id = p_user and not coalesce(a.is_anonymous, false)
       and (a.email_confirmed_at is not null
            or exists (select 1 from auth.identities i
                        where i.user_id = a.id and i.provider not in ('phone', 'email')))) then
    return 'Account not eligible / Akun belum memenuhi syarat';
  end if;
  h := private.contact_hash(p_phone);
  -- One at a time, so parallel requests cannot pass the limits together.
  perform pg_advisory_xact_lock(hashtextextended('phone_code_permit', 0));
  delete from private.phone_code_sends s where s.at < now() - interval '48 hours';
  if (select count(*) from private.phone_code_sends s where s.user_id = p_user and s.at > since)
       >= private.setting('max_phone_codes_per_day')
     or (select count(*) from private.phone_code_sends s where s.phone_hash = h and s.at > since)
       >= private.setting('max_phone_codes_per_number_per_day')
     or (select count(*) from private.phone_code_sends s where s.at > since)
       >= private.setting('max_phone_codes_total_per_day') then
    return 'Code limit reached, try again tomorrow / Batas kode tercapai, coba lagi besok';
  end if;
  insert into private.phone_code_sends(user_id, phone_hash) values (p_user, h);
  return 'ok';
end $$;

-- The caller's own number, masked ("+62812••••890").
create or replace function public.my_phone_status()
returns table(available boolean, masked text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
    select private.phone_verification_on(u),
           case when a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
                then '+' || left(a.phone, 5) || '••••' || right(a.phone, 3) end
      from auth.users a where a.id = u;
end $$;

-- Withdraw the number (UU PDP). Also cancels a code that is still pending.
create or replace function public.remove_my_phone() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update auth.users set phone = null, phone_confirmed_at = null,
         phone_change = '', phone_change_token = '', phone_change_sent_at = null
   where id = u;
  delete from auth.identities where user_id = u and provider = 'phone';
end $$;

revoke all on private.phone_code_sends from public, anon, authenticated;
revoke all on function private.phone_verification_on(uuid) from public, anon, authenticated;
revoke all on function public.phone_code_permit(uuid, text), public.my_phone_status(), public.remove_my_phone()
  from public, anon, authenticated;
grant execute on function public.phone_code_permit(uuid, text) to service_role;
grant execute on function public.my_phone_status(), public.remove_my_phone() to authenticated;

commit;
