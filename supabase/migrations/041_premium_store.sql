-- 041_premium_store.sql — Kumpaw Premium sold through the app stores
-- (Pak D 2026-12-28: "buat 29rb saja per bulan, kalau setahun gratis 2 bulan",
-- "ok boleh melalui toko resmi dulu"). Run once AFTER 006 and 037. Re-runnable.
--
--   * Sales are OFF per store until an administrator sets premium_sales_android
--     or premium_sales_ios to 1. Turning them off never ends a paid period.
--   * The app never grants Premium. The Edge Function premium-verify asks
--     Apple or Google and writes the answer with admin_apply_subscription.
--   * One store subscription belongs to one Kumpaw account.
begin;

insert into private.settings(key, value, note) values
  ('premium_sales_android',   0,      'Premium: 1 = can be bought in the Android app (Google Play).'),
  ('premium_sales_ios',       0,      'Premium: 1 = can be bought in the iPhone app (App Store).'),
  ('premium_price_month_idr', 29000,  'Premium: price shown before the store answers. The store price is what is charged.'),
  ('premium_price_year_idr',  290000, 'Premium: 12 months for the price of 10.'),
  -- "kasih harga coret, jadi 9rb per bulan selama masa perkenalan" (Pak D
  -- 2026-12-28). Shown until the store answers; the offer itself is set up in
  -- the stores and must have the same price and length.
  ('premium_intro_month_idr', 9000,   'Premium: monthly price in the introductory period; 0 = no introductory price.'),
  ('premium_intro_months',    3,      'Premium: first months of a new subscriber at the introductory price.'),
  -- 3 x 9,000 + 7 x 29,000, so that two months stay free (Pak D 2026-12-28).
  ('premium_intro_year_idr',  230000, 'Premium: price of the first year of a new subscriber; 0 = no introductory price.')
on conflict (key) do nothing;

alter table public.subscriptions
  add column if not exists product_id text,
  add column if not exists auto_renew boolean not null default false,
  add column if not exists is_test boolean not null default false,
  add column if not exists checked_at timestamptz not null default now();
create unique index if not exists subscriptions_store_ref
  on public.subscriptions(provider, provider_ref) where provider_ref is not null;

create or replace function public.my_premium() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := private.require_user(); s public.subscriptions; live boolean;
begin
  select * into s from public.subscriptions where user_id = u;
  live := public.is_premium();
  return jsonb_build_object(
    'premium', live,
    'until', case when live then s.current_period_end end,
    'provider', s.provider,
    'product_id', s.product_id,
    'auto_renew', coalesce(s.auto_renew, false),
    'sales_android', private.setting('premium_sales_android') = 1,
    'sales_ios', private.setting('premium_sales_ios') = 1,
    'price_month_idr', private.setting('premium_price_month_idr'),
    'price_year_idr', private.setting('premium_price_year_idr'),
    'intro_month_idr', private.setting('premium_intro_month_idr'),
    'intro_months', private.setting('premium_intro_months'),
    'intro_year_idr', private.setting('premium_intro_year_idr'),
    -- Ask the store again: daily while running (cancelled, refunded), hourly
    -- after the end (renewed, or a failed payment that went through later).
    'refresh', coalesce(s.provider in ('app_store','play_store') and s.provider_ref is not null
      and case when live then s.checked_at < now() - interval '1 day'
               else s.checked_at < now() - interval '1 hour'
                    and s.current_period_end > now() - interval '60 days' end, false));
end $$;

-- Writes what the store answered. Only the Edge Function (service role).
-- p_account: the Kumpaw account the store recorded at the purchase, if any.
-- Returns applied, linked_elsewhere (belongs to another account) or
-- kept_other (this account already has a longer subscription elsewhere).
create or replace function public.admin_apply_subscription(
  p_user uuid, p_provider text, p_ref text, p_product text, p_until timestamptz,
  p_auto_renew boolean, p_test boolean, p_account uuid default null) returns text
language plpgsql security definer set search_path = '' as $$
declare other public.subscriptions; own public.subscriptions;
begin
  if p_provider not in ('app_store','play_store') or coalesce(p_ref, '') = '' or p_until is null then
    raise exception 'Invalid subscription';
  end if;
  -- Two devices verifying the same purchase at once.
  perform pg_advisory_xact_lock(hashtextextended(p_provider || ':' || p_ref, 41));
  -- An account that was deleted no longer holds its purchase.
  if p_account is distinct from p_user and exists (select 1 from public.profiles where id = p_account) then
    return 'linked_elsewhere';
  end if;
  select * into other from public.subscriptions
   where provider = p_provider and provider_ref = p_ref and user_id <> p_user for update;
  if found then
    if other.current_period_end > now() or p_account is null then return 'linked_elsewhere'; end if;
    -- Ended there and bought again from this account.
    update public.subscriptions set provider_ref = null where user_id = other.user_id;
  end if;
  select * into own from public.subscriptions where user_id = p_user for update;
  if found and own.status = 'active' and own.current_period_end > greatest(now(), p_until)
     and (own.provider, own.provider_ref) is distinct from (p_provider, p_ref) then
    return 'kept_other';
  end if;
  insert into public.subscriptions(user_id, plan, status, current_period_end, provider, provider_ref,
                                   product_id, auto_renew, is_test, checked_at, updated_at)
  values (p_user, 'premium', case when p_until > now() then 'active' else 'expired' end, p_until,
          p_provider, p_ref, p_product, coalesce(p_auto_renew, false), coalesce(p_test, false), now(), now())
  on conflict (user_id) do update set
    plan = excluded.plan, status = excluded.status, current_period_end = excluded.current_period_end,
    provider = excluded.provider, provider_ref = excluded.provider_ref, product_id = excluded.product_id,
    auto_renew = excluded.auto_renew, is_test = excluded.is_test,
    checked_at = excluded.checked_at, updated_at = excluded.updated_at;
  return 'applied';
end $$;

-- What to ask the store about for this user.
create or replace function public.admin_subscription_ref(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('provider', s.provider, 'reference', s.provider_ref)
    from public.subscriptions s
   where s.user_id = p_user and s.provider in ('app_store','play_store') and s.provider_ref is not null
$$;

revoke all on function public.my_premium(),
  public.admin_apply_subscription(uuid, text, text, text, timestamptz, boolean, boolean, uuid),
  public.admin_subscription_ref(uuid) from public, anon, authenticated;
grant execute on function public.my_premium() to authenticated;
grant execute on function
  public.admin_apply_subscription(uuid, text, text, text, timestamptz, boolean, boolean, uuid),
  public.admin_subscription_ref(uuid) to service_role;

commit;
