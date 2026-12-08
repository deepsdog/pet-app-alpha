-- 005_pet_details.sql — detailed pet profile (pedigree/stamboom, identity, health basics).
-- Run once AFTER 004. Re-runnable. All new fields are optional.
-- Privacy: microchip and registration numbers are hidden from other users
-- unless the owner explicitly turns on *_public for that pet.
begin;

alter table public.pets add column if not exists registered_name text;      -- nama stamboom
alter table public.pets add column if not exists registry text;             -- e.g. PERKIN, FCI, ICA, CFA
alter table public.pets add column if not exists registration_number text;
alter table public.pets add column if not exists registration_public boolean not null default false;
alter table public.pets add column if not exists sex text;
alter table public.pets add column if not exists birth_date date;
alter table public.pets add column if not exists color_markings text;
alter table public.pets add column if not exists microchip_number text;
alter table public.pets add column if not exists microchip_public boolean not null default false;
alter table public.pets add column if not exists sire_name text;            -- father
alter table public.pets add column if not exists dam_name text;             -- mother
alter table public.pets add column if not exists neutered boolean;
alter table public.pets add column if not exists weight_kg numeric(5,2);
alter table public.pets add column if not exists temperament text;
alter table public.pets add column if not exists titles text;               -- titles/achievements

do $$
declare c record;
begin
  for c in select * from (values
    ('pets_registered_name_len', 'registered_name is null or (char_length(registered_name) between 1 and 100 and registered_name !~ ''[[:cntrl:]]'')'),
    ('pets_registry_len',        'registry is null or (char_length(registry) between 1 and 50 and registry !~ ''[[:cntrl:]]'')'),
    ('pets_registration_len',    'registration_number is null or (char_length(registration_number) between 1 and 50 and registration_number !~ ''[[:cntrl:]]'')'),
    ('pets_sex_known',           'sex is null or sex in (''male'',''female'',''unknown'')'),
    ('pets_birth_date_range',    'birth_date is null or birth_date between date ''1950-01-01'' and current_date'),
    ('pets_color_len',           'color_markings is null or char_length(color_markings) <= 100'),
    ('pets_microchip_format',    'microchip_number is null or microchip_number ~ ''^[0-9A-Za-z]{9,23}$'''),
    ('pets_parents_len',         '(sire_name is null or char_length(sire_name) <= 100) and (dam_name is null or char_length(dam_name) <= 100)'),
    ('pets_weight_range',        'weight_kg is null or (weight_kg > 0 and weight_kg <= 200)'),
    ('pets_temperament_len',     'temperament is null or char_length(temperament) <= 200'),
    ('pets_titles_len',          'titles is null or char_length(titles) <= 300')
  ) as t(name, expr) loop
    if not exists (select 1 from pg_constraint where conname = c.name) then
      execute format('alter table public.pets add constraint %I check (%s)', c.name, c.expr);
    end if;
  end loop;
end $$;

-- Showcase now includes details; private identifiers only when made public.
create or replace function public.owner_profile(target uuid)
returns table(owner_id uuid, display_name text, bio text, avatar_path text,
              connection text, pets jsonb)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare u uuid := private.require_user();
begin
  if not private.can_view(u, target) then
    raise exception 'Profile not available / Profil tidak tersedia';
  end if;
  return query
  select o.id, o.display_name, o.bio, o.avatar_path,
         case when o.id = u then 'self'
              else coalesce((select case when c.status = 'pending' and c.sender = u then 'pending_sent'
                                         when c.status = 'pending' then 'pending_received'
                                         else c.status end
                               from public.connections c
                              where (c.sender = u and c.receiver = o.id) or (c.sender = o.id and c.receiver = u)), 'none')
         end,
         coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'species', p.species, 'breed', p.breed,
                     'age_years', p.age_years, 'bio', p.bio, 'photo_path', p.photo_path,
                     'registered_name', p.registered_name, 'registry', p.registry,
                     'registration_number', case when p.registration_public or o.id = u then p.registration_number end,
                     'sex', p.sex, 'birth_date', p.birth_date, 'color_markings', p.color_markings,
                     'microchip_number', case when p.microchip_public or o.id = u then p.microchip_number end,
                     'sire_name', p.sire_name, 'dam_name', p.dam_name, 'neutered', p.neutered,
                     'weight_kg', p.weight_kg, 'temperament', p.temperament, 'titles', p.titles))
                   order by p.created_at)
                     from public.pets p where p.owner_id = o.id), '[]'::jsonb)
    from public.profiles o where o.id = target;
end $$;

revoke all on function public.owner_profile(uuid) from public, anon;
grant execute on function public.owner_profile(uuid) to authenticated;

commit;
