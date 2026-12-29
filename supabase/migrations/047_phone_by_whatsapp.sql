-- 047: free phone verification. The user sends a WhatsApp message with a
-- one-time code to Kumpaw; the Edge Function whatsapp-inbound passes the
-- sender's number on. Kumpaw sends nothing, so there is no cost per message.
-- Replaces the paid codes of 026 in the app; those are refused from now on
-- unless phone_paid_codes_enabled = 1.
--
-- Hidden until whatsapp_receiver_number is set, and then still limited by
-- phone_verification_enabled (026). See docs/PHONE_VERIFICATION.md.
begin;

insert into private.settings(key, value, note) values
  ('whatsapp_receiver_number', 0, 'Kumpaw WhatsApp number that receives verification messages, digits with country code. 0 = not set, feature hidden.'),
  ('phone_paid_codes_enabled', 0, '1 = codes sent by Kumpaw (send-otp, paid per message) are allowed again.'),
  ('phone_claim_minutes', 15, 'How long a verification code is valid.'),
  ('max_phone_claims_per_day', 20, 'Verification codes one account may create per 24 h.')
on conflict (key) do nothing;

-- One open verification per account. Holds no phone number.
create table if not exists private.phone_claims(
  user_id uuid primary key references auth.users(id) on delete cascade,
  code text not null unique,
  state text not null default 'waiting'
    check (state in ('waiting', 'done', 'hidden', 'edited', 'foreign', 'limit')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
alter table private.phone_claims enable row level security;

-- The exact message. The warning is part of what must arrive, so nobody can
-- trick another person into verifying a number with a harmless looking text.
create or replace function private.phone_claim_text(p_code text, p_lang text) returns text
language sql immutable set search_path = '' as $$
  select case when p_lang = 'en'
    then 'I am verifying this WhatsApp number for MY OWN Kumpaw account. Code: ' || p_code
         || '. Do not send this message if someone else gave it to you.'
    else 'Saya memverifikasi nomor WhatsApp ini untuk akun Kumpaw SAYA SENDIRI. Kode: ' || p_code
         || '. Jangan kirim pesan ini jika Anda menerimanya dari orang lain.' end
$$;

create or replace function private.plain_text(v text) returns text
language sql immutable set search_path = '' as $$
  select lower(btrim(regexp_replace(coalesce(v, ''), '\s+', ' ', 'g')))
$$;

-- Starts a verification, or returns the open one while it is still fresh.
create or replace function public.start_phone_claim(p_lang text default 'id')
returns table(receiver text, message text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  r numeric := coalesce(private.setting('whatsapp_receiver_number'), 0);
  c private.phone_claims;
  h text;
begin
  if r = 0 or not private.phone_verification_on(u) then
    raise exception 'Phone verification is not available yet / Verifikasi nomor HP belum tersedia';
  end if;
  if not exists (
    select 1 from auth.users a
     where a.id = u and not coalesce(a.is_anonymous, false)
       and (a.email_confirmed_at is not null
            or exists (select 1 from auth.identities i
                        where i.user_id = a.id and i.provider not in ('phone', 'email')))) then
    raise exception 'Account not eligible / Akun belum memenuhi syarat';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('phone_claim:' || u::text, 0));
  delete from private.phone_claims x where x.created_at < now() - interval '48 hours';
  select * into c from private.phone_claims x
   where x.user_id = u and x.state = 'waiting' and x.expires_at > now() + interval '5 minutes';
  if not found then
    perform private.consume('phone_claim', private.setting('max_phone_claims_per_day'), interval '24 hours');
    -- The first 12 hex digits of a v4 uuid are random; 10 are used (40 bits).
    h := upper(left(replace(gen_random_uuid()::text, '-', ''), 10));
    insert into private.phone_claims as x (user_id, code, expires_at)
    values (u, left(h, 5) || '-' || right(h, 5),
            now() + make_interval(mins => private.setting('phone_claim_minutes')::int))
    on conflict (user_id) do update
      set code = excluded.code, expires_at = excluded.expires_at, state = 'waiting', created_at = now()
    returning * into c;
  end if;
  return query select r::bigint::text, private.phone_claim_text(c.code, p_lang), c.expires_at;
end $$;

-- What the app polls while the user is in WhatsApp.
create or replace function public.my_phone_state()
returns table(available boolean, masked text, claim text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return query
    select private.phone_verification_on(u) and coalesce(private.setting('whatsapp_receiver_number'), 0) > 0,
           case when a.phone_confirmed_at is not null and coalesce(a.phone, '') <> ''
                then '+' || left(a.phone, 5) || '••••' || right(a.phone, 3) end,
           (select case when c.state = 'waiting' and c.expires_at <= now() then 'expired' else c.state end
              from private.phone_claims c where c.user_id = u)
      from auth.users a where a.id = u;
end $$;

-- Called by whatsapp-inbound for every text message, after it has checked
-- Meta's signature. p_from is null when WhatsApp hides the sender's number.
-- Messages without a valid code are ignored and stored nowhere.
create or replace function public.receive_phone_claim(p_to text, p_from text, p_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  c private.phone_claims;
  found_code text := substring(upper(left(p_text, 1000)) from '[0-9A-F]{5}-[0-9A-F]{5}');
  h text;
  result text;
begin
  if found_code is null or coalesce(private.setting('whatsapp_receiver_number'), 0) = 0
     or p_to is distinct from private.setting('whatsapp_receiver_number')::bigint::text then
    return;
  end if;
  select * into c from private.phone_claims x
   where x.code = found_code and x.state <> 'done' and x.expires_at > now() for update;
  if not found or not private.phone_verification_on(c.user_id) then return; end if;

  if private.plain_text(p_text) not in (
       private.plain_text(private.phone_claim_text(c.code, 'id')),
       private.plain_text(private.phone_claim_text(c.code, 'en'))) then
    result := 'edited';
  elsif coalesce(p_from, '') = '' then
    result := 'hidden';
  elsif p_from !~ '^628[0-9]{7,11}$' then
    result := 'foreign';
  else
    h := private.contact_hash(p_from);
    -- One number at a time.
    perform pg_advisory_xact_lock(hashtextextended('phone_number:' || h, 0));
    delete from private.phone_code_sends s where s.at < now() - interval '48 hours';
    if (select count(*) from private.phone_code_sends s
         where s.phone_hash = h and s.at > now() - interval '24 hours')
       >= private.setting('max_phone_codes_per_number_per_day') then
      result := 'limit';
    else
      insert into private.phone_code_sends(user_id, phone_hash) values (c.user_id, h);
      -- The newest proof wins: the number leaves any other account. The real
      -- owner can thus always take a number back.
      delete from auth.identities i using auth.users a
       where i.user_id = a.id and i.provider = 'phone' and a.phone = p_from and a.id <> c.user_id;
      update auth.users set phone = null, phone_confirmed_at = null
       where phone = p_from and id <> c.user_id;
      -- An identity left from a paid code would still carry the old number.
      delete from auth.identities where user_id = c.user_id and provider = 'phone';
      update auth.users set phone = p_from, phone_confirmed_at = now(),
             phone_change = '', phone_change_token = '', phone_change_sent_at = null
       where id = c.user_id;
      result := 'done';
    end if;
  end if;
  update private.phone_claims set state = result where user_id = c.user_id;
end $$;

-- Paid codes: off. Apps older than this migration still ask for them.
do $$ begin
  if to_regprocedure('private.paid_phone_code_permit(uuid, text)') is null then
    alter function public.phone_code_permit(uuid, text) rename to paid_phone_code_permit;
    alter function public.paid_phone_code_permit(uuid, text) set schema private;
  end if;
end $$;
create or replace function public.phone_code_permit(p_user uuid, p_phone text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(private.setting('phone_paid_codes_enabled'), 0) <> 1 then
    return 'Update Kumpaw to verify your number / Perbarui aplikasi Kumpaw untuk memverifikasi nomor Anda';
  end if;
  return private.paid_phone_code_permit(p_user, p_phone);
end $$;

-- Removing the number also cancels an open verification.
create or replace function public.remove_my_phone() returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  update auth.users set phone = null, phone_confirmed_at = null,
         phone_change = '', phone_change_token = '', phone_change_sent_at = null
   where id = u;
  delete from auth.identities where user_id = u and provider = 'phone';
  delete from private.phone_claims where user_id = u;
end $$;

revoke all on private.phone_claims from public, anon, authenticated;
revoke all on function private.phone_claim_text(text, text), private.plain_text(text),
  private.paid_phone_code_permit(uuid, text) from public, anon, authenticated;
revoke all on function public.start_phone_claim(text), public.my_phone_state(),
  public.receive_phone_claim(text, text, text), public.phone_code_permit(uuid, text), public.remove_my_phone()
  from public, anon, authenticated;
grant execute on function public.receive_phone_claim(text, text, text), public.phone_code_permit(uuid, text) to service_role;
grant execute on function public.start_phone_claim(text), public.my_phone_state(), public.remove_my_phone() to authenticated;

commit;
