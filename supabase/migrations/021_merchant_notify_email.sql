-- 021: instant email to the Kumpaw team for every new merchant application
-- (Pak D 2026-12-21: "email instant kalau ada merchant yang daftar").
--
-- Sent straight from the database with pg_net to the Resend API. Nothing is
-- sent until two Vault secrets exist (Dashboard > Integrations > Vault):
--   resend_api_key          Resend API key (re_...), "Sending access"
--   kumpaw_notify_email     address that receives the email (on the free
--                           Resend plan without a domain: the Resend account
--                           email). merchant_notify_email also works.
-- The email holds the business, contact, phone (WhatsApp link), city and
-- categories; documents stay in the private bucket (open them in the app's
-- "Pendaftar merchant" inbox). A failed send never blocks the application.
begin;

create or replace function private.html_escape(t text) returns text
language sql immutable set search_path = '' as $$
  select replace(replace(replace(replace(coalesce(t, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;')
$$;

create or replace function private.notify_merchant_application() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  api_key text;
  recipient text;
  wa text;
  html text;
begin
  if to_regclass('vault.decrypted_secrets') is null
     or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    return new;
  end if;
  execute $q$select max(decrypted_secret) filter (where name = 'resend_api_key'),
                    max(decrypted_secret) filter (where name in ('kumpaw_notify_email', 'merchant_notify_email'))
             from vault.decrypted_secrets
             where name in ('resend_api_key', 'kumpaw_notify_email', 'merchant_notify_email')$q$
    into api_key, recipient;
  if coalesce(api_key, '') = '' or coalesce(recipient, '') = '' then
    return new;
  end if;
  wa := regexp_replace(new.phone, '[^0-9]', '', 'g');
  if wa like '0%' then wa := '62' || substr(wa, 2); end if;
  html := '<h2>Pendaftar merchant baru</h2><table cellpadding="4">'
    || '<tr><td><b>Usaha</b></td><td>' || private.html_escape(new.business_name) || '</td></tr>'
    || '<tr><td><b>Kategori</b></td><td>' || private.html_escape(array_to_string(new.categories, ', ')) || '</td></tr>'
    || '<tr><td><b>Kontak</b></td><td>' || private.html_escape(new.contact_name) || '</td></tr>'
    || '<tr><td><b>Telepon</b></td><td>' || private.html_escape(new.phone)
    || ' (<a href="https://wa.me/' || wa || '">WhatsApp</a>)</td></tr>'
    || '<tr><td><b>Email</b></td><td>' || private.html_escape(new.email) || '</td></tr>'
    || '<tr><td><b>Wilayah</b></td><td>' || private.html_escape(new.area || ', ' || new.city) || '</td></tr>'
    || '<tr><td><b>Alamat</b></td><td>' || private.html_escape(new.address) || '</td></tr>'
    || '<tr><td><b>Media sosial</b></td><td>' || private.html_escape(new.social) || '</td></tr>'
    || '<tr><td><b>Deskripsi</b></td><td>' || private.html_escape(new.description) || '</td></tr>'
    || '</table><p>Dokumen dan perubahan status: aplikasi Kumpaw &gt; Layanan &gt; Pendaftar merchant.</p>';
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 10000)'
    using 'https://api.resend.com/emails',
          jsonb_build_object(
            'from', 'Kumpaw <onboarding@resend.dev>',
            'to', jsonb_build_array(recipient),
            'subject', 'Pendaftar merchant baru: ' || left(new.business_name, 80),
            'html', html),
          jsonb_build_object(
            'Authorization', 'Bearer ' || api_key,
            'Content-Type', 'application/json');
  return new;
exception when others then
  -- Never block an application because the email could not be queued.
  return new;
end $$;

revoke all on function private.notify_merchant_application() from public;
revoke all on function private.html_escape(text) from public;

drop trigger if exists merchant_application_notify on public.merchant_applications;
create trigger merchant_application_notify
  after insert on public.merchant_applications
  for each row execute function private.notify_merchant_application();

commit;
