-- Proposed development schema. Not connected to the demo client.
begin;
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create table public.profiles (id uuid primary key references auth.users(id) on delete cascade, display_name text not null check(char_length(display_name) between 1 and 100), locale text not null default 'id' check(locale in ('id','en')), created_at timestamptz not null default now());
create table public.pets (id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.profiles(id) on delete cascade, name text not null, species text not null, breed text, age_years int check(age_years between 0 and 200), created_at timestamptz default now());
create index pets_owner on public.pets(owner_id);
create table public.blocks (blocker uuid references public.profiles(id) on delete cascade, blocked uuid references public.profiles(id) on delete cascade, primary key(blocker,blocked), check(blocker<>blocked));
create table public.connections (sender uuid references public.profiles(id) on delete cascade, receiver uuid references public.profiles(id) on delete cascade, status text not null default 'pending' check(status in ('pending','accepted','declined')), primary key(sender,receiver), check(sender<>receiver));
create unique index unique_connection_pair on public.connections(least(sender,receiver),greatest(sender,receiver));
create table public.location_preferences (owner_id uuid primary key references public.profiles(id) on delete cascade, visibility text not null default 'invisible' check(visibility in ('approximate','friends','invisible')));
-- Coarse cell only; never insert exact home coordinates. Trusted server writes this table.
create table public.discovery_cells (owner_id uuid primary key references public.profiles(id) on delete cascade, cell_center extensions.geography(Point,4326) not null, expires_at timestamptz not null);
create index discovery_cell_geo on public.discovery_cells using gist(cell_center);
-- Reserved for trusted service; no client policies. Live location is deliberately disabled.
create table public.live_sessions (id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.profiles(id) on delete cascade, starts_at timestamptz not null default now(), expires_at timestamptz not null, revoked_at timestamptz, check(expires_at>starts_at and expires_at<=starts_at+interval '60 minutes'));
create table public.messages (id uuid primary key default gen_random_uuid(), sender uuid not null references public.profiles(id) on delete cascade, receiver uuid not null references public.profiles(id) on delete cascade, body text not null check(char_length(body) between 1 and 4000), created_at timestamptz not null default now(),check(sender<>receiver));
create table public.reports (id uuid primary key default gen_random_uuid(), reporter uuid not null references public.profiles(id) on delete cascade, target uuid not null references public.profiles(id) on delete cascade, reason text not null check(char_length(reason) between 1 and 2000), created_at timestamptz default now(),check(reporter<>target));
create table public.posts (id uuid primary key default gen_random_uuid(), author uuid not null references public.profiles(id) on delete cascade, body text not null check(char_length(body) between 1 and 4000), created_at timestamptz default now());
-- Fail closed: no cross-account reads/writes until server API, authorization and abuse tests are implemented.
alter table public.profiles enable row level security;
alter table public.pets enable row level security;
alter table public.blocks enable row level security;
alter table public.connections enable row level security;
alter table public.location_preferences enable row level security;
alter table public.discovery_cells enable row level security;
alter table public.live_sessions enable row level security;
alter table public.messages enable row level security;
alter table public.reports enable row level security;
alter table public.posts enable row level security;
revoke all on public.profiles,public.pets,public.blocks,public.connections,public.location_preferences,public.discovery_cells,public.live_sessions,public.messages,public.reports,public.posts from anon,authenticated;
grant select,insert,update on public.profiles to authenticated;
grant select,insert,update,delete on public.pets,public.blocks,public.location_preferences,public.posts to authenticated;
grant insert on public.reports to authenticated;
create policy own_profile on public.profiles for all to authenticated using(id=auth.uid()) with check(id=auth.uid());
create policy own_pets on public.pets for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
create policy own_blocks on public.blocks for all to authenticated using(blocker=auth.uid()) with check(blocker=auth.uid());
create policy own_preferences on public.location_preferences for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
create policy own_posts on public.posts for all to authenticated using(author=auth.uid()) with check(author=auth.uid());
create policy own_report on public.reports for insert to authenticated with check(reporter=auth.uid());
commit;
