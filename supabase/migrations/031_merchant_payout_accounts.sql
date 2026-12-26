-- 031: second merchant form: the bank account that receives the business's
-- share of online bookings. Run after 025.
-- CLOSED by default (private.settings.payout_form_open = 0): no bank data is
-- collected until a payment provider is chosen and the privacy policy says
-- who receives the data. Requires payments to be set up separately
-- (payments_mode, migration 025). See docs/PAYMENTS.md.
--
--   * Only the owner of a verified business can send the form.
--   * The owner later sees only the last four digits; administrators see all.
--   * Any change, removal or rejection deletes the provider settlement ID, so
--     online payment for that business stops until it is checked again.
begin;

insert into private.settings(key, value, note) values
  ('payout_form_open', 0, '1 = verified businesses can send their bank account.'),
  ('max_payout_forms_per_day', 5, 'Bank account forms per account per 24 h.')
on conflict (key) do nothing;

create table if not exists private.merchant_payout_accounts(
  merchant_id uuid primary key references public.merchants(id) on delete cascade,
  bank_name text not null check (char_length(bank_name) between 2 and 60 and bank_name !~ '[[:cntrl:]]'),
  account_number text not null check (account_number ~ '^[0-9]{6,20}$'),
  holder_name text not null check (char_length(holder_name) between 2 and 100 and holder_name !~ '[[:cntrl:]]'),
  holder_type text not null check (holder_type in ('individual','company')),
  status text not null default 'submitted' check (status in ('submitted','active','rejected')),
  review_note text check (review_note is null or char_length(review_note) <= 300),
  consent_version text not null check (char_length(consent_version) between 1 and 40),
  submitted_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id) on delete set null
);

create or replace function public.my_payout_accounts() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user();
begin
  return jsonb_build_object(
    'open', private.setting('payout_form_open') = 1,
    'businesses', coalesce((
      select jsonb_agg(jsonb_build_object(
               'merchant_id', m.id, 'name', m.name, 'status', p.status, 'bank_name', p.bank_name,
               'last4', right(p.account_number, 4), 'holder_name', p.holder_name, 'review_note', p.review_note)
             order by m.name, m.id)
        from public.merchants m left join private.merchant_payout_accounts p on p.merchant_id = m.id
       where m.owner_id = u and (m.verification_status = 'verified' or p.merchant_id is not null)), '[]'::jsonb));
end $$;

create or replace function public.submit_payout_account(merchant uuid, bank_name text, account_number text,
                                                        holder_name text, holder_type text, consent_version text)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_user();
  num text := regexp_replace(coalesce(account_number, ''), '[ .-]', '', 'g');
  bank text := btrim(coalesce(bank_name, ''));
  holder text := btrim(coalesce(holder_name, ''));
begin
  if private.setting('payout_form_open') is distinct from 1 then
    raise exception 'The bank account form is not open yet / Formulir rekening belum dibuka';
  end if;
  if btrim(coalesce(consent_version, '')) = '' then
    raise exception 'Consent required / Persetujuan wajib diberikan';
  end if;
  if num !~ '^[0-9]{6,20}$' then
    raise exception 'Invalid account number / Nomor rekening tidak valid';
  end if;
  if char_length(bank) not between 2 and 60 or char_length(holder) not between 2 and 100
     or holder_type is null or holder_type not in ('individual','company') then
    raise exception 'Complete the bank account data / Lengkapi data rekening';
  end if;
  if not exists (select 1 from public.merchants m
                  where m.id = merchant and m.owner_id = u and m.verification_status = 'verified') then
    raise exception 'Only verified businesses / Hanya bisnis terverifikasi';
  end if;
  perform private.consume('payout_form', private.setting('max_payout_forms_per_day'), interval '1 day');
  -- The old settlement ID points at the old account.
  delete from private.merchant_settlement s where s.merchant_id = merchant;
  insert into private.merchant_payout_accounts as p
    (merchant_id, bank_name, account_number, holder_name, holder_type, consent_version, submitted_at)
  values (merchant, bank, num, holder, holder_type, btrim(consent_version), clock_timestamp())
  on conflict (merchant_id) do update
    set bank_name = excluded.bank_name, account_number = excluded.account_number,
        holder_name = excluded.holder_name, holder_type = excluded.holder_type,
        consent_version = excluded.consent_version, submitted_at = excluded.submitted_at,
        status = 'submitted', review_note = null, reviewed_at = null, reviewed_by = null;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_payout', true, btrim(consent_version));
end $$;

-- Always allowed, also while the form is closed (withdrawal of consent).
create or replace function public.remove_payout_account(merchant uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.require_user(); v text;
begin
  delete from private.merchant_payout_accounts p using public.merchants m
   where p.merchant_id = merchant and m.id = p.merchant_id and m.owner_id = u
   returning p.consent_version into v;
  if v is null then raise exception 'Bank account not found / Rekening tidak ditemukan'; end if;
  delete from private.merchant_settlement s where s.merchant_id = merchant;
  insert into private.consent_log(user_id, purpose, granted, consent_version)
    values (u, 'merchant_payout', false, v);
end $$;

create or replace function public.admin_payout_accounts()
returns table(merchant_id uuid, business_name text, phone text, bank_name text, account_number text,
              holder_name text, holder_type text, status text, review_note text,
              settlement_id text, submitted_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_admin();
  return query
  select m.id, m.name, m.phone, p.bank_name, p.account_number, p.holder_name, p.holder_type,
         p.status, p.review_note, s.bank_settlement_id, p.submitted_at
    from private.merchant_payout_accounts p
    join public.merchants m on m.id = p.merchant_id
    left join private.merchant_settlement s on s.merchant_id = p.merchant_id
   order by (p.status = 'submitted') desc, p.submitted_at desc
   limit 500;
end $$;

-- settlement_id activates the account; otherwise it is rejected with a note.
-- seen_submitted_at is the version the administrator looked at: if the owner
-- changed the account meanwhile, nothing is approved.
create or replace function public.admin_review_payout_account(merchant uuid, seen_submitted_at timestamptz,
                                                              settlement_id text, note text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare
  u uuid := private.require_admin();
  sid text := nullif(btrim(coalesce(settlement_id, '')), '');
  reason text := nullif(btrim(coalesce(note, '')), '');
begin
  if sid is null and reason is null then
    raise exception 'Write a reason for the business / Tulis alasan untuk merchant';
  end if;
  if sid is not null and sid !~ '^[A-Za-z0-9_-]{3,64}$' then
    raise exception 'Invalid settlement ID / Settlement ID tidak valid';
  end if;
  update private.merchant_payout_accounts p
     set status = case when sid is null then 'rejected' else 'active' end,
         review_note = case when sid is null then reason end, reviewed_at = now(), reviewed_by = u
   where p.merchant_id = merchant and p.submitted_at = seen_submitted_at;
  if not found then
    raise exception 'The account has changed, open it again / Data rekening sudah berubah, buka lagi';
  end if;
  if sid is null then
    delete from private.merchant_settlement s where s.merchant_id = merchant;
  else
    perform private.admin_set_merchant_settlement(merchant, sid);
  end if;
end $$;

revoke all on private.merchant_payout_accounts from public, anon, authenticated;
revoke all on function
  public.my_payout_accounts(), public.submit_payout_account(uuid, text, text, text, text, text),
  public.remove_payout_account(uuid), public.admin_payout_accounts(),
  public.admin_review_payout_account(uuid, timestamptz, text, text)
from public, anon;
grant execute on function
  public.my_payout_accounts(), public.submit_payout_account(uuid, text, text, text, text, text),
  public.remove_payout_account(uuid), public.admin_payout_accounts(),
  public.admin_review_payout_account(uuid, timestamptz, text, text)
to authenticated;

commit;
