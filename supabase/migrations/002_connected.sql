begin;
-- Clients cannot directly access discovery cells. Stable ~1km grid; no raw coordinate storage.
create function public.publish_discovery(lat double precision,lng double precision) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null or not exists(select 1 from public.profiles where id=u) then raise exception 'Save profile first'; end if;
 if lat is null or lng is null or not(lat between -90 and 90 and lng between -180 and 180) then raise exception 'Invalid coordinates'; end if;
 insert into public.location_preferences(owner_id,visibility) values(u,'approximate') on conflict(owner_id) do update set visibility='approximate';
 insert into public.discovery_cells(owner_id,cell_center,expires_at) values(u,extensions.st_setsrid(extensions.st_makepoint(least(179.995,floor(lng/0.01)*0.01+0.005),least(89.995,floor(lat/0.01)*0.01+0.005)),4326)::extensions.geography,now()+interval '24 hours') on conflict(owner_id) do update set cell_center=excluded.cell_center,expires_at=excluded.expires_at;
end $$;
create function public.hide_discovery() returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 delete from public.discovery_cells where owner_id=auth.uid();
 update public.location_preferences set visibility='invisible' where owner_id=auth.uid();
end $$;
create function public.nearby_pets(lat double precision,lng double precision,radius_km double precision)
returns table(pet_id uuid,owner_id uuid,pet_name text,owner_name text,species text,breed text,latitude double precision,longitude double precision)
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if lat is null or lng is null or radius_km is null or not(lat between -90 and 90 and lng between -180 and 180 and radius_km between 1 and 50) then raise exception 'Invalid search'; end if;
 return query select p.id,p.owner_id,p.name,o.display_name,p.species,p.breed,extensions.st_y(d.cell_center::extensions.geometry),extensions.st_x(d.cell_center::extensions.geometry)
 from public.discovery_cells d join public.location_preferences v on v.owner_id=d.owner_id join public.profiles o on o.id=d.owner_id join public.pets p on p.owner_id=d.owner_id
 where d.owner_id<>auth.uid() and d.expires_at>now() and v.visibility='approximate'
 and not exists(select 1 from public.blocks b where (b.blocker=auth.uid() and b.blocked=d.owner_id) or (b.blocked=auth.uid() and b.blocker=d.owner_id))
 and extensions.st_dwithin(d.cell_center,extensions.st_setsrid(extensions.st_makepoint(lng,lat),4326)::extensions.geography,radius_km*1000)
 order by p.id limit 100;
end $$;
revoke all on function public.publish_discovery(double precision,double precision), public.hide_discovery(), public.nearby_pets(double precision,double precision,double precision) from public,anon;
grant execute on function public.publish_discovery(double precision,double precision), public.hide_discovery(), public.nearby_pets(double precision,double precision,double precision) to authenticated;
grant update on public.blocks to authenticated;
commit;
