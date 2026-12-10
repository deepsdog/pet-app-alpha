-- Kumpaw update 0.5.8 (edit communities + 15 demo merchants).
-- Run once in Supabase SQL Editor (project Kumpaw-dev) BEFORE deploying web 0.5.8. Safe to re-run.
-- Remove demo merchants later with: delete from public.merchants where is_demo;

-- 012 (0.5.8): edit community name/description; 15 demo merchants (5 vets,
-- 5 pet shops, 5 grooming salons) so the map can be tried before real
-- merchants are verified. Demo rows have is_demo = true and no owner.
-- Remove them later with:  delete from public.merchants where is_demo;

------------------------------------------------------------------------------
-- 1. Edit a community (owner only)
------------------------------------------------------------------------------
insert into private.settings(key, value, note) values
  ('max_community_edits_per_day', 20, 'Community name/description edits per account per 24 h.')
on conflict (key) do nothing;

create or replace function public.update_community(community uuid, name text, description text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_variable
declare u uuid := private.require_user(); clean text;
begin
  if not exists (select 1 from public.communities c where c.id = community and c.owner = u) then
    raise exception 'Only the owner can edit / Hanya pemilik yang dapat mengubah';
  end if;
  clean := regexp_replace(btrim(coalesce(name, '')), '\s+', ' ', 'g');
  if char_length(clean) not between 3 and 60 then
    raise exception 'Name must be 3-60 characters / Nama 3-60 karakter';
  end if;
  if private.is_reserved_name(clean) then
    raise exception 'Name not allowed / Nama tidak diizinkan';
  end if;
  if description is not null and char_length(description) > 500 then
    raise exception 'Description max 500 characters / Deskripsi maks. 500 karakter';
  end if;
  if exists (select 1 from public.communities c
              where c.id <> community and private.normal_name(c.name) = private.normal_name(clean)) then
    raise exception 'Name already used / Nama sudah dipakai';
  end if;
  perform private.consume('community_edit', private.setting('max_community_edits_per_day'), interval '1 day');
  update public.communities c
     set name = clean, description = nullif(btrim(coalesce(description, '')), '')
   where c.id = community;
end $$;
revoke all on function public.update_community(uuid, text, text) from public, anon;
grant execute on function public.update_community(uuid, text, text) to authenticated;

------------------------------------------------------------------------------
-- 2. Demo merchants
------------------------------------------------------------------------------
alter table public.merchants add column if not exists is_demo boolean not null default false;
alter table public.merchants alter column owner_id drop not null;
alter table public.merchants drop constraint if exists merchants_owner_or_demo;
alter table public.merchants add constraint merchants_owner_or_demo check (owner_id is not null or is_demo);

-- map_merchants now also returns is_demo (return type changes: drop first).
drop function if exists public.map_merchants(text, text);
create function public.map_merchants(category_filter text default null, search text default null)
returns table(id uuid, name text, category text, description text, phone text, website text,
              address_text text, city text, latitude double precision, longitude double precision,
              distance_km double precision, is_featured boolean, is_demo boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  u uuid := private.require_user();
  me extensions.geography := private.my_position(u);
  q text := nullif(btrim(coalesce(search, '')), '');
begin
  if category_filter is not null and category_filter not in ('vet','grooming','pet_shop','cafe','hotel','trainer','other') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  if q is not null and (char_length(q) > 60 or q ~ '[[:cntrl:]]') then
    raise exception 'Invalid search / Pencarian tidak valid';
  end if;
  perform private.consume('merchant_search', private.setting('max_merchant_search_per_hour'), interval '1 hour');
  q := replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_');
  return query
  select m.id, m.name, m.category, m.description, m.phone, m.website, m.address_text, m.city,
         extensions.st_y(m.location::extensions.geometry), extensions.st_x(m.location::extensions.geometry),
         case when me is null then null
              else round((extensions.st_distance(m.location, me) / 1000)::numeric, 1)::double precision end,
         coalesce(m.featured_until > now(), false),
         m.is_demo
    from public.merchants m
   where m.verification_status = 'verified'
     and (category_filter is null or m.category = category_filter)
     and (q is null or m.name ilike '%' || q || '%' or m.city ilike '%' || q || '%'
          or m.address_text ilike '%' || q || '%')
     and (m.owner_id is null or not private.are_blocked(u, m.owner_id))
   order by coalesce(m.featured_until > now(), false) desc,
            case when me is null then 0 else extensions.st_distance(m.location, me) end,
            m.name, m.id
   limit private.setting('max_map_merchants')::int;
end $$;
revoke all on function public.map_merchants(text, text) from public, anon;
grant execute on function public.map_merchants(text, text) to authenticated;

-- Fictional businesses (names, addresses and numbers are examples only).
-- Fixed ids make this script safe to re-run.
insert into public.merchants(id, owner_id, is_demo, name, category, description, phone, address_text, city, location, verification_status)
values
  ('d0000000-0000-4000-8000-000000000101', null, true, 'Klinik Hewan Sahabat Satwa', 'vet',
   'Praktik dokter hewan umum, vaksinasi, sterilisasi. Buka setiap hari 08.00-21.00.', '+62 21 0000 0101',
   'Jl. Kemang Raya (contoh)', 'Jakarta Selatan', private.point(-6.2615, 106.8133), 'verified'),
  ('d0000000-0000-4000-8000-000000000102', null, true, 'Rumah Sakit Hewan Cakra Medika', 'vet',
   'IGD 24 jam, rawat inap, rontgen dan laboratorium.', '+62 21 0000 0102',
   'Jl. Tebet Raya (contoh)', 'Jakarta Selatan', private.point(-6.2265, 106.8530), 'verified'),
  ('d0000000-0000-4000-8000-000000000103', null, true, 'Praktik drh. Anisa Putri', 'vet',
   'Konsultasi kucing dan anjing, vaksin, cek kesehatan rutin. Dengan janji temu.', '+62 21 0000 0103',
   'Jl. Metro Pondok Indah (contoh)', 'Jakarta Selatan', private.point(-6.2655, 106.7836), 'verified'),
  ('d0000000-0000-4000-8000-000000000104', null, true, 'Klinik Satwa Cilandak', 'vet',
   'Dokter hewan untuk anjing, kucing, kelinci dan hewan eksotik.', '+62 21 0000 0104',
   'Jl. TB Simatupang (contoh)', 'Jakarta Selatan', private.point(-6.2900, 106.7990), 'verified'),
  ('d0000000-0000-4000-8000-000000000105', null, true, 'Vet Care Menteng', 'vet',
   'Klinik hewan dengan dokter gigi hewan dan grooming medis.', '+62 21 0000 0105',
   'Jl. Cikini Raya (contoh)', 'Jakarta Pusat', private.point(-6.1960, 106.8320), 'verified'),

  ('d0000000-0000-4000-8000-000000000201', null, true, 'Pawmart Kebayoran', 'pet_shop',
   'Makanan, pasir kucing, mainan dan aksesori. Antar gratis radius 5 km.', '+62 21 0000 0201',
   'Jl. Wolter Monginsidi (contoh)', 'Jakarta Selatan', private.point(-6.2440, 106.7990), 'verified'),
  ('d0000000-0000-4000-8000-000000000202', null, true, 'Toko Hewan Pasar Minggu', 'pet_shop',
   'Pakan anjing, kucing, burung dan ikan. Harga grosir tersedia.', '+62 21 0000 0202',
   'Jl. Raya Pasar Minggu (contoh)', 'Jakarta Selatan', private.point(-6.2850, 106.8440), 'verified'),
  ('d0000000-0000-4000-8000-000000000203', null, true, 'Meow & Woof Cipete', 'pet_shop',
   'Pet shop dan aksesori premium, kandang, tas jinjing hewan.', '+62 21 0000 0203',
   'Jl. Cipete Raya (contoh)', 'Jakarta Selatan', private.point(-6.2700, 106.8000), 'verified'),
  ('d0000000-0000-4000-8000-000000000204', null, true, 'Petstop Kuningan', 'pet_shop',
   'Makanan diet khusus dan suplemen hewan, konsultasi nutrisi.', '+62 21 0000 0204',
   'Jl. HR Rasuna Said (contoh)', 'Jakarta Selatan', private.point(-6.2290, 106.8290), 'verified'),
  ('d0000000-0000-4000-8000-000000000205', null, true, 'Gading Pet Supply', 'pet_shop',
   'Perlengkapan akuarium, reptil dan hewan kecil.', '+62 21 0000 0205',
   'Jl. Boulevard Kelapa Gading (contoh)', 'Jakarta Utara', private.point(-6.1580, 106.9050), 'verified'),

  ('d0000000-0000-4000-8000-000000000301', null, true, 'Salon Bulu Senopati', 'grooming',
   'Mandi, potong bulu, potong kuku, bersih telinga. Anjing dan kucing.', '+62 21 0000 0301',
   'Jl. Senopati (contoh)', 'Jakarta Selatan', private.point(-6.2340, 106.8080), 'verified'),
  ('d0000000-0000-4000-8000-000000000302', null, true, 'Groomy Fatmawati', 'grooming',
   'Grooming lengkap dan spa jamur/kutu. Bisa antar jemput.', '+62 21 0000 0302',
   'Jl. RS Fatmawati (contoh)', 'Jakarta Selatan', private.point(-6.2950, 106.7940), 'verified'),
  ('d0000000-0000-4000-8000-000000000303', null, true, 'Pet Spa Pejaten', 'grooming',
   'Mandi dan styling ras kecil, khusus kucing persia.', '+62 21 0000 0303',
   'Jl. Pejaten Raya (contoh)', 'Jakarta Selatan', private.point(-6.2780, 106.8300), 'verified'),
  ('d0000000-0000-4000-8000-000000000304', null, true, 'Bubble Paws Gandaria', 'grooming',
   'Grooming panggilan ke rumah dan di salon.', '+62 21 0000 0304',
   'Jl. Gandaria Tengah (contoh)', 'Jakarta Selatan', private.point(-6.2440, 106.7840), 'verified'),
  ('d0000000-0000-4000-8000-000000000305', null, true, 'Sunter Pet Grooming', 'grooming',
   'Mandi kutu, potong bulu musim panas, perawatan gigi.', '+62 21 0000 0305',
   'Jl. Danau Sunter (contoh)', 'Jakarta Utara', private.point(-6.1450, 106.8650), 'verified')
on conflict (id) do nothing;
