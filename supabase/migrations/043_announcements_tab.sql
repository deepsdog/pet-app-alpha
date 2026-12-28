-- 043_announcements_tab.sql — "Pengumuman" tab: lost pets for everybody, and
-- the announcements of my communities. Run once AFTER 042. Safe to re-run.
--
-- Pak D (2026-12-28): a lost-dog announcement was not shown to other users;
-- "sebaiknya ditambahkan tab di halaman utama", "ketika masuk ada 2 pilihan
-- lost pet announcement sama communities announcement".
--
-- * Lost pets: every signed-in user now gets every live announcement, not
--   only friends and people within lost_radius_km. lost_radius_km no longer
--   hides anything: it decides which ones come first, and who is notified
--   (042, unchanged). Blocked users, hidden, found and expired announcements
--   stay out. The area is still a ~220 m cell. Older apps get this too.
-- * Community announcements: only from communities the caller has joined.
begin;

insert into private.settings(key, value, note) values
  ('lost_radius_km', 10, 'Lost pets within this distance (km) are listed first, and people there are notified.')
on conflict (key) do update set note = excluded.note;

-- Same signature as 016. Own first, then friends' and those within
-- lost_radius_km of the search point, then the rest; newest first in each.
create or replace function public.lost_pets_near(lat double precision default null, lng double precision default null)
returns table(id uuid, owner_id uuid, owner_name text, pet_id uuid, pet_name text, species text,
              breed text, photo_path text, area_lat double precision, area_lng double precision,
              area_text text, last_seen_at timestamptz, description text, contact_phone text,
              status text, expires_at timestamptz, created_at timestamptz, distance_km double precision,
              is_mine boolean, is_friend boolean, sighting_count bigint, hidden boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := private.require_user();
  origin extensions.geography;
  r double precision := private.setting('lost_radius_km') * 1000;
  ids uuid[];
begin
  if (lat is null) <> (lng is null) or (lat is not null and not (lat between -90 and 90 and lng between -180 and 180)) then
    raise exception 'Invalid coordinates / Koordinat tidak valid';
  end if;
  perform private.consume('lost_search', private.setting('max_lost_search_per_hour'), interval '1 hour');
  perform private.purge_lost();
  origin := case when lat is not null
                 then private.point(private.snap(lat, 0.01, 90), private.snap(lng, 0.01, 180))
                 else private.my_position(u) end;
  ids := array(
    select a.id from public.lost_pet_alerts a
     where a.owner_id = u
        or (private.lost_live(a) and not private.are_blocked(u, a.owner_id))
     order by (a.owner_id = u) desc,
              (coalesce(private.connection_status(u, a.owner_id) = 'accepted', false)
               or coalesce(extensions.st_dwithin(origin, a.area, r), false)) desc,
              a.last_seen_at desc, a.id
     limit 60);
  return query
  select x.* from private.lost_rows(u, ids, origin) x order by array_position(ids, x.id);
end $$;

-- Newest first. The same rules as community_feed (040).
create or replace function public.my_community_announcements(max_rows int default 50)
returns table(community_id uuid, community_name text,
              id uuid, author uuid, author_name text, body text, created_at timestamptz, mine boolean,
              announcement boolean, media_kind text, media_path text, thumb_path text, duration_s numeric,
              event_id uuid, poll_id uuid, pinned boolean, hidden boolean, can_delete boolean)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, p.id, p.author, a.display_name, p.body, p.created_at, p.author = auth.uid(),
         p.announcement, p.media_kind, p.media_path, p.thumb_path, p.duration_s,
         p.event_id, p.poll_id, p.pinned_at is not null, p.hidden_at is not null,
         p.author = auth.uid() or private.can_manage(p.community_id, auth.uid(), p.author)
    from public.community_members m
    join public.communities c on c.id = m.community_id
    join public.community_posts p on p.community_id = m.community_id and p.announcement
    join public.profiles a on a.id = p.author
   where m.user_id = auth.uid()
     and not private.are_blocked(auth.uid(), p.author)
     and (p.hidden_at is null or p.author = auth.uid())
   order by p.created_at desc, p.id
   limit least(greatest(coalesce(max_rows, 50), 1), 200)
$$;

revoke all on function public.lost_pets_near(double precision, double precision),
  public.my_community_announcements(int) from public, anon, authenticated;
grant execute on function public.lost_pets_near(double precision, double precision),
  public.my_community_announcements(int) to authenticated;

commit;
