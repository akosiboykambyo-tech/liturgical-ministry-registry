-- Standalone Registry directory and Annual Calendar installation.
-- REVIEW ONLY until explicit production authorization. Run as one transaction.
-- Seeds only canonical names from main/lib/constants.ts; no member data, demo events,
-- editor grants, Financial Stewardship relations, or Finance migration dependencies.
-- Source blobs: cc0a66be07c9140339a0221ff1a3a1732f1a7017, e11626c06cce4ef0cba7536aa5a0c36eaa8c721b, 742b28aa812df0d27b6337b13515847a73e08f7d, 46d35f530053affc8a1bd3ea3e8832167216297c, c882084df10ca3871676e13c5b67c7975b99b6fb
begin;

do $guard$ begin
 if to_regclass('public.registry_parishes') is not null or to_regclass('public.registry_ministries') is not null then raise exception 'Shared Registry directory already exists: verify before applying';end if;
end $guard$;
create table public.registry_parishes (
 id uuid primary key default gen_random_uuid(),
 canonical_name text not null unique check(length(btrim(canonical_name)) between 3 and 200),
 active boolean not null default true,
 created_at timestamptz not null default now()
);
alter table public.registry_parishes enable row level security;
revoke all on public.registry_parishes from public,anon,authenticated,service_role;
insert into public.registry_parishes(canonical_name) values
 ('San Lorenzo & Companion Martyrs Parish'),
 ('St. Clare of Assisi Parish'),
 ('San Exequiel Moreno Parish'),
 ('Nuestra Señora de los Remedios Quasi-Parish'),
 ('San Ildefonso Parish'),
 ('Sagrada Familia Mission Station'),
 ('The Diocesan Shrine and Parish of San Jose de Navotas'),
 ('Pitong Gatang Mission Station'),
 ('Sto. Niño de Pasion Parish'),
 ('Parish of San Roque de Navotas'),
 ('San Andres Mangingisda Mission Station'),
 ('San Bartolome Parish'),
 ('The Diocesan Shrine and Parish of Immaculate Conception'),
 ('St. Jude Thaddeus Mission Station'),
 ('Sto. Niño Mission Station (San Bartolome)'),
 ('Sta. Cruz Parish'),
 ('Our Lady of the Poor Mission Station'),
 ('Exaltation of the Holy Cross Parish'),
 ('Sto. Rosario Parish'),
 ('Divine Mercy Spiritual Renewal Center'),
 ('San Juan Bautista Mission Station'),
 ('San Antonio de Padua Parish'),
 ('Our Lady of Peace Mission Station'),
 ('Nuestro Señor de Longos Mission Station'),
 ('Mary Help of Christians Parish'),
 ('St. Joseph The Workman Parish'),
 ('San Roque Cathedral Parish'),
 ('Sacred Heart of Jesus Mission Station'),
 ('Our Lady of Fatima Mission Station'),
 ('Two Hearts of Jesus & Mary Mission Station'),
 ('San Vicente Ferrer Mission Station'),
 ('Sacred Heart of Jesus Parish (Tugatog)'),
 ('Holy Cross Mission Station'),
 ('Holy Trinity Quasi-Parish'),
 ('Immaculate Heart of Mary Parish'),
 ('Karisma Ville Mission Station'),
 ('Santulan Mission Station'),
 ('Chapel of Our Lady of the Most Holy Rosary'),
 ('St. Gabriel The Archangel Parish'),
 ('Sto. Niño Mission Station (Sacred Heart)'),
 ('Sts. Peter & John Parish'),
 ('Sacred Heart of Jesus Parish (Morning Breeze)'),
 ('Our Lady of Lujan Parish'),
 ('Birhen ng Lourdes Parish'),
 ('Birhen ng Fatima Mission Station'),
 ('St. Francis of Assisi and Sta. Quiteria Parish'),
 ('Our Lady of the Sacred Heart Mission Station'),
 ('The Diocesan Shrine and Parish of Our Lady of Grace'),
 ('Sagrada Familia Parish'),
 ('San Jose Parish'),
 ('San Pancracio Parish'),
 ('Hearts of Jesus and Mary Parish');
create table public.registry_ministries (
 id uuid primary key default gen_random_uuid(),
 canonical_name text not null unique check(length(btrim(canonical_name)) between 3 and 200),
 active boolean not null default true,
 created_at timestamptz not null default now()
);
alter table public.registry_ministries enable row level security;
revoke all on public.registry_ministries from public,anon,authenticated,service_role;
insert into public.registry_ministries(canonical_name) values
 ('Mother Butler Guild'),
 ('Ministry of Greeters and Collectors'),
 ('Extraordinary Ministers of Holy Communion'),
 ('Ministry of Lectors and Commentators'),
 ('Ministry of Liturgical Music'),
 ('Ministry of Altar Servers');
do $guard$ begin
 if (select count(*) from public.registry_parishes)<>52 or (select count(*) from public.registry_ministries)<>6 then raise exception 'Canonical seed count mismatch';end if;
end $guard$;

-- REVIEW ONLY: additive schema candidate; no test fixtures or user grants. Do not apply to production.

create table public.calendar_events (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 1 and 250),
  category text not null check (length(btrim(category)) between 1 and 100),
  organizer_ministry_id uuid references public.registry_ministries(id) on delete restrict,
  -- NULL organizer_ministry_id = the office itself.
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  all_day boolean not null default false,
  venue text check (venue is null or length(btrim(venue)) between 1 and 250),
  public_description text,
  visibility text not null default 'public' check (visibility in ('public','internal')),
  status text not null default 'draft' check (status in ('draft','published','cancelled','archived')),
  import_key text unique check (import_key is null or length(btrim(import_key)) between 1 and 250),
  created_by uuid not null,
  updated_by uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint calendar_event_valid_interval check (ends_at > starts_at),
  constraint calendar_event_all_day_boundaries check (
    not all_day or (
      (starts_at at time zone 'Asia/Manila')::time = time '00:00'
      and (ends_at at time zone 'Asia/Manila')::time = time '00:00'
    )
  )
);
comment on column public.calendar_events.ends_at is
  'Exclusive end instant; all-day event ends at Manila midnight following its final inclusive date.';
comment on column public.calendar_events.import_key is
  'Stable optional external event identifier, not a title/date fingerprint; import logic pending.';
create index calendar_events_interval_idx on public.calendar_events using gist (tstzrange(starts_at,ends_at,'[)'));
create index calendar_events_public_start_idx on public.calendar_events(starts_at)
  where visibility = 'public' and status in ('published','cancelled');
create index calendar_events_organizer_idx on public.calendar_events(organizer_ministry_id);
create index calendar_events_venue_idx on public.calendar_events(lower(btrim(venue))) where venue is not null;

create table public.calendar_event_ministries (
  event_id uuid not null references public.calendar_events(id) on delete restrict,
  ministry_id uuid not null references public.registry_ministries(id) on delete restrict,
  primary key (event_id,ministry_id)
);
create index calendar_event_ministries_ministry_idx on public.calendar_event_ministries(ministry_id,event_id);

create table public.calendar_event_private_notes (
  event_id uuid primary key references public.calendar_events(id) on delete restrict,
  internal_notes text not null,
  updated_by uuid not null,
  updated_at timestamptz not null default now()
);

create table public.calendar_audit_events (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.calendar_events(id) on delete restrict,
  actor_id uuid not null,
  action text not null check (action in ('create','update','publish','cancel','archive','import','override')),
  reason text,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now(),
  constraint calendar_override_reason check (action <> 'override' or nullif(btrim(reason),'') is not null)
);
create index calendar_audit_event_idx on public.calendar_audit_events(event_id,created_at);

-- Fail closed: no browser access or browser write policies yet.
-- Phase 2 adds a safe public projection; Phase 3 introduces authorized transactional
-- server mutations, conflict rechecks, actor attribution and audit writes.
alter table public.calendar_events enable row level security;
alter table public.calendar_event_ministries enable row level security;
alter table public.calendar_event_private_notes enable row level security;
alter table public.calendar_audit_events enable row level security;
revoke all on public.calendar_events, public.calendar_event_ministries,
  public.calendar_event_private_notes, public.calendar_audit_events
  from public, anon, authenticated, service_role;
grant select, insert, update on public.calendar_events, public.calendar_event_private_notes to service_role;
grant select, insert, delete on public.calendar_event_ministries to service_role;
grant select, insert on public.calendar_audit_events to service_role;

-- No calendar editor is automatically provisioned; registry access alone is insufficient.
create schema calendar_private;
revoke all on schema calendar_private from public, anon, authenticated, service_role;
grant usage on schema calendar_private to anon, authenticated;
create table calendar_private.editors (
 user_id uuid primary key references auth.users(id) on delete restrict,
 granted_at timestamptz not null default now(), revoked_at timestamptz
);
alter table calendar_private.editors enable row level security;
revoke all on calendar_private.editors from public, anon, authenticated, service_role;
create function calendar_private.can_edit() returns boolean
language sql stable security definer set search_path = '' as $fn$
 select auth.uid() is not null and coalesce(auth.jwt()->>'is_anonymous','false') <> 'true'
 and public.registration_is_admin()
 and exists(select 1 from calendar_private.editors e where e.user_id=auth.uid() and e.revoked_at is null)
$fn$;
revoke all on function calendar_private.can_edit() from public, anon, authenticated, service_role;
grant execute on function calendar_private.can_edit() to authenticated;
create function public.calendar_can_edit() returns boolean
language sql stable security invoker set search_path = '' as $fn$ select calendar_private.can_edit() $fn$;
revoke all on function public.calendar_can_edit() from public, anon, authenticated, service_role;
grant execute on function public.calendar_can_edit() to authenticated;

-- Fixed public projection; drafts, internal records, audit data, actors, import keys, and private notes are not returned.
create function calendar_private.read_public(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare lo timestamptz; hi timestamptz; result jsonb;
begin
 if p_year is null or p_year not between 2000 and 2100 then raise exception 'Invalid calendar year' using errcode='22023'; end if;
 lo := make_timestamptz(p_year,1,1,0,0,0,'Asia/Manila');
 hi := make_timestamptz(p_year+1,1,1,0,0,0,'Asia/Manila');
 select coalesce(jsonb_agg(jsonb_build_object(
 'id',e.id,'title',e.title,'category',e.category,'starts_at',e.starts_at,'ends_at',e.ends_at,'all_day',e.all_day,
 'venue',e.venue,'description',e.public_description,'status',e.status,
 'organizer',coalesce(m.canonical_name,'Office'),
 'ministries',coalesce((select jsonb_agg(pm.canonical_name order by pm.canonical_name) from public.calendar_event_ministries em join public.registry_ministries pm on pm.id=em.ministry_id where em.event_id=e.id),'[]'::jsonb)
 ) order by e.starts_at,e.id),'[]'::jsonb) into result
 from public.calendar_events e left join public.registry_ministries m on m.id=e.organizer_ministry_id
 where e.visibility='public' and e.status in ('published','cancelled') and e.starts_at<hi and e.ends_at>lo;
 return result;
end $fn$;
revoke all on function calendar_private.read_public(integer) from public, anon, authenticated, service_role;
grant execute on function calendar_private.read_public(integer) to anon, authenticated;
create function public.calendar_public_events(p_year integer) returns jsonb
language sql stable security invoker set search_path = '' as $fn$ select calendar_private.read_public(p_year) $fn$;
revoke all on function public.calendar_public_events(integer) from public, anon, authenticated, service_role;
grant execute on function public.calendar_public_events(integer) to anon, authenticated;

-- Half-open intervals; same Manila date is informational unless intervals intersect.
create function calendar_private.conflicts(p_start timestamptz,p_end timestamptz,p_organizer uuid,p_ministries uuid[],p_venue text,p_exclude uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare result jsonb;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_start is null or p_end is null or p_end<=p_start then raise exception 'Invalid interval' using errcode='22023'; end if;
 with matches as (
 select e.id,e.title,e.starts_at,e.ends_at,e.venue,
 (e.starts_at<p_end and e.ends_at>p_start) as time_intersects,
 (e.organizer_ministry_id is not distinct from p_organizer or
  e.organizer_ministry_id=any(coalesce(p_ministries,'{}'::uuid[])) or
  exists(select 1 from public.calendar_event_ministries x where x.event_id=e.id and (x.ministry_id=p_organizer or x.ministry_id=any(coalesce(p_ministries,'{}'::uuid[]))))) as shared_ministry,
 (nullif(lower(btrim(p_venue)),'') is not null and lower(btrim(e.venue))=lower(btrim(p_venue))) as shared_venue
 from public.calendar_events e
 where e.status in ('draft','published') and e.id is distinct from p_exclude
 and (e.starts_at at time zone 'Asia/Manila')::date <= ((p_end - interval '1 microsecond') at time zone 'Asia/Manila')::date
 and ((e.ends_at - interval '1 microsecond') at time zone 'Asia/Manila')::date >= (p_start at time zone 'Asia/Manila')::date
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'starts_at',starts_at,'ends_at',ends_at,
 'venue',venue,'severity',case when time_intersects and (shared_ministry or shared_venue) then 'high' when time_intersects then 'warning' else 'info' end,
 'overlap',time_intersects,'shared_ministry',coalesce(shared_ministry,false),'shared_venue',coalesce(shared_venue,false)) order by starts_at,id),'[]'::jsonb)
 into result from matches;
 return result;
end $fn$;
revoke all on function calendar_private.conflicts(timestamptz,timestamptz,uuid,uuid[],text,uuid) from public, anon, authenticated, service_role;
grant execute on function calendar_private.conflicts(timestamptz,timestamptz,uuid,uuid[],text,uuid) to authenticated;
create function public.calendar_check_conflicts(p_start timestamptz,p_end timestamptz,p_organizer uuid default null,p_ministries uuid[] default '{}',p_venue text default null,p_exclude uuid default null)
returns jsonb language sql stable security invoker set search_path = '' as $fn$
 select calendar_private.conflicts(p_start,p_end,p_organizer,p_ministries,p_venue,p_exclude)
$fn$;
revoke all on function public.calendar_check_conflicts(timestamptz,timestamptz,uuid,uuid[],text,uuid) from public, anon, authenticated, service_role;
grant execute on function public.calendar_check_conflicts(timestamptz,timestamptz,uuid,uuid[],text,uuid) to authenticated;
-- Mutation candidate. Keep all event writes behind the authorized, serialized RPC.
alter table public.calendar_events add column publicly_published_at timestamptz;
revoke insert,update,delete on public.calendar_events,public.calendar_event_ministries,public.calendar_event_private_notes,public.calendar_audit_events from service_role;
create or replace function calendar_private.read_public(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare lo timestamptz; hi timestamptz; result jsonb;
begin
 if p_year is null or p_year not between 2000 and 2100 then raise exception 'Invalid calendar year' using errcode='22023'; end if;
 lo := make_timestamptz(p_year,1,1,0,0,0,'Asia/Manila');
 hi := make_timestamptz(p_year+1,1,1,0,0,0,'Asia/Manila');
 select coalesce(jsonb_agg(jsonb_build_object(
 'id',e.id,'title',e.title,'category',e.category,'starts_at',e.starts_at,'ends_at',e.ends_at,'all_day',e.all_day,
 'venue',e.venue,'description',e.public_description,'status',e.status,
 'organizer',coalesce(m.canonical_name,'Office'),
 'ministries',coalesce((select jsonb_agg(pm.canonical_name order by pm.canonical_name) from public.calendar_event_ministries em join public.registry_ministries pm on pm.id=em.ministry_id where em.event_id=e.id),'[]'::jsonb)
 ) order by e.starts_at,e.id),'[]'::jsonb) into result
 from public.calendar_events e left join public.registry_ministries m on m.id=e.organizer_ministry_id
 where e.visibility='public' and e.status in ('published','cancelled') and e.publicly_published_at is not null and e.starts_at<hi and e.ends_at>lo;
 return result;
end $fn$;

create function calendar_private.read_admin(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare lo timestamptz; hi timestamptz;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_year is null or p_year not between 2000 and 2100 then raise exception 'Invalid calendar year' using errcode='22023'; end if;
 lo:=make_timestamptz(p_year,1,1,0,0,0,'Asia/Manila'); hi:=make_timestamptz(p_year+1,1,1,0,0,0,'Asia/Manila');
 return jsonb_build_object(
 'ministries',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',canonical_name,'active',active) order by canonical_name) from public.registry_ministries),'[]'::jsonb),
 'events',coalesce((select jsonb_agg(to_jsonb(e)||jsonb_build_object('internal_notes',n.internal_notes,'participating_ministries',coalesce((select jsonb_agg(em.ministry_id) from public.calendar_event_ministries em where em.event_id=e.id),'[]'::jsonb)) order by e.starts_at,e.id) from public.calendar_events e left join public.calendar_event_private_notes n on n.event_id=e.id where e.starts_at<hi and e.ends_at>lo),'[]'::jsonb));
end $fn$;
revoke all on function calendar_private.read_admin(integer) from public, anon, authenticated, service_role;
grant execute on function calendar_private.read_admin(integer) to authenticated;
create function public.calendar_admin_snapshot(p_year integer) returns jsonb
language sql stable security invoker set search_path = '' as $fn$ select calendar_private.read_admin(p_year) $fn$;
revoke all on function public.calendar_admin_snapshot(integer) from public, anon, authenticated, service_role;
grant execute on function public.calendar_admin_snapshot(integer) to authenticated;

-- Atomic preview/import/save. Preview simulates writes in a rolled-back subtransaction,
-- allowing intra-batch conflict detection using exactly the same query as commit.
create function calendar_private.save_batch(p_events jsonb,p_preview boolean,p_import boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $fn$
declare
 actor uuid:=auth.uid(); item jsonb; r record; existing public.calendar_events%rowtype;
 new_id uuid; ord integer:=0; report jsonb:='[]'; warnings jsonb; review_token jsonb; high_risk boolean; needs_ack boolean;
 invalid boolean:=false; next_status text; next_visibility text; next_publication timestamptz;
 import_id text; seen uuid[]:='{}'; current_action text; row_error text;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_preview is null or p_import is null or jsonb_typeof(p_events) is distinct from 'array' then raise exception 'Invalid batch' using errcode='22023'; end if;
 if jsonb_array_length(p_events) not between 1 and 200 or pg_column_size(p_events)>1000000 then raise exception 'Batch size must be 1–200 rows and at most 1 MB' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(20261202,9171);
 begin
  for item in select value from jsonb_array_elements(p_events) loop
   ord:=ord+1; warnings:='[]'; review_token:='[]'; row_error:=null;
   begin
    if jsonb_typeof(item) is distinct from 'object' then raise exception 'Invalid event object' using errcode='22023'; end if;
    select * into r from jsonb_to_record(item) as x(
     id uuid,title text,category text,organizer_ministry_id uuid,starts_at timestamptz,ends_at timestamptz,
     all_day boolean,venue text,public_description text,visibility text,status text,import_key text,
     participating_ministries uuid[],internal_notes text,override_reason text,acknowledge boolean,reviewed_conflicts jsonb
    );
    if p_import and r.id is not null then raise exception 'CSV import cannot edit an existing event' using errcode='22023'; end if;
    if r.id is not null then
     if r.id=any(seen) then raise exception 'Duplicate edit target in batch' using errcode='22023'; end if;
     select * into existing from public.calendar_events e where e.id=r.id for update;
     if not found then raise exception 'Event does not exist' using errcode='22023'; end if;
     seen:=array_append(seen,r.id);
    end if;
    if r.title is null or length(btrim(r.title)) not between 1 and 250 or r.category is null or length(btrim(r.category)) not between 1 and 100 then raise exception 'Title and category are required' using errcode='22023'; end if;
    if r.starts_at is null or r.ends_at is null or not isfinite(r.starts_at) or not isfinite(r.ends_at) or r.ends_at<=r.starts_at or extract(year from r.starts_at at time zone 'Asia/Manila') not between 2000 and 2100 or extract(year from (r.ends_at-interval '1 microsecond') at time zone 'Asia/Manila') not between 2000 and 2100 then raise exception 'Invalid event date or interval' using errcode='22023'; end if;
    if coalesce(r.all_day,false) and ((r.starts_at at time zone 'Asia/Manila')::time<>time '00:00' or (r.ends_at at time zone 'Asia/Manila')::time<>time '00:00') then raise exception 'All-day dates must use Manila midnight' using errcode='22023'; end if;
    if length(coalesce(r.public_description,''))>10000 or length(coalesce(r.internal_notes,''))>10000 or length(coalesce(r.override_reason,''))>2000 or length(coalesce(r.venue,''))>250 then raise exception 'Event text exceeds its allowed length' using errcode='22023'; end if;
    if r.organizer_ministry_id is not null and not exists(select 1 from public.registry_ministries m where m.id=r.organizer_ministry_id and m.active) then raise exception 'Unknown or inactive organizing ministry' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m(id) where m.id is null or not exists(select 1 from public.registry_ministries fm where fm.id=m.id and fm.active)) then raise exception 'Unknown or inactive participating ministry' using errcode='22023'; end if;
    next_status:=case when p_import then 'draft' else coalesce(r.status,'draft') end;
    next_visibility:=coalesce(r.visibility,'public');
    if next_status not in ('draft','published','cancelled','archived') or next_visibility not in ('public','internal') then raise exception 'Invalid publication status or visibility' using errcode='22023'; end if;
    import_id:=case when r.id is not null and not (item ? 'import_key') then existing.import_key else nullif(btrim(r.import_key),'') end;
    if import_id is not null and exists(select 1 from public.calendar_events e where e.import_key=import_id and e.id is distinct from r.id) then raise exception 'Duplicate import key' using errcode='22023'; end if;
    if next_status in ('draft','published') then
     if exists(select 1 from public.calendar_events e where e.id is distinct from r.id and e.status in ('draft','published') and lower(btrim(e.title))=lower(btrim(r.title)) and e.starts_at=r.starts_at and e.ends_at=r.ends_at and e.organizer_ministry_id is not distinct from r.organizer_ministry_id) then raise exception 'Potential duplicate event: title, schedule and organizer match' using errcode='22023'; end if;
     warnings:=calendar_private.conflicts(r.starts_at,r.ends_at,r.organizer_ministry_id,r.participating_ministries,nullif(btrim(r.venue),''),r.id);
     select coalesce(bool_or(j->>'severity'='high'),false),coalesce(bool_or(j->>'severity' in ('high','warning')),false) into high_risk,needs_ack from jsonb_array_elements(warnings) j;
     -- Ignore temporary preview IDs, but compare the entire displayed conflict multiset.
     select coalesce(jsonb_agg(j - 'id' order by (j - 'id')::text),'[]'::jsonb) into review_token from jsonb_array_elements(warnings) j;
     if not p_preview and jsonb_array_length(warnings)>0 and r.reviewed_conflicts is distinct from review_token then raise exception 'Schedule changed or was not reviewed; revalidate before saving' using errcode='22023'; end if;
     if not p_preview and needs_ack and not coalesce(r.acknowledge,false) then raise exception 'Scheduling warning must be acknowledged' using errcode='22023'; end if;
     if not p_preview and high_risk and nullif(btrim(r.override_reason),'') is null then raise exception 'High-priority conflict requires a justification' using errcode='22023'; end if;
    else high_risk:=false; end if;
    next_publication:=case
     when next_visibility='public' and next_status='published' then coalesce(case when r.id is not null and existing.visibility='public' then existing.publicly_published_at end,now())
     when next_visibility='public' and next_status='cancelled' and r.id is not null and existing.visibility='public' then existing.publicly_published_at
     else null end;
    if r.id is null then
     insert into public.calendar_events(title,category,organizer_ministry_id,starts_at,ends_at,all_day,venue,public_description,visibility,status,import_key,created_by,updated_by,publicly_published_at)
     values(btrim(r.title),btrim(r.category),r.organizer_ministry_id,r.starts_at,r.ends_at,coalesce(r.all_day,false),nullif(btrim(r.venue),''),r.public_description,next_visibility,next_status,import_id,actor,actor,next_publication) returning id into new_id;
     current_action:=case when p_import then 'import' when next_status='published' then 'publish' else 'create' end;
    else
     new_id:=r.id;
     update public.calendar_events set title=btrim(r.title),category=btrim(r.category),organizer_ministry_id=r.organizer_ministry_id,starts_at=r.starts_at,ends_at=r.ends_at,all_day=coalesce(r.all_day,false),venue=nullif(btrim(r.venue),''),public_description=r.public_description,visibility=next_visibility,status=next_status,import_key=import_id,updated_by=actor,updated_at=now(),publicly_published_at=next_publication where id=new_id;
     current_action:=case when existing.status is distinct from next_status and next_status='published' then 'publish' when existing.status is distinct from next_status and next_status='cancelled' then 'cancel' when existing.status is distinct from next_status and next_status='archived' then 'archive' else 'update' end;
    end if;
    delete from public.calendar_event_ministries where event_id=new_id;
    insert into public.calendar_event_ministries(event_id,ministry_id) select new_id,m from (select distinct unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m) q;
    if nullif(btrim(r.internal_notes),'') is null then delete from public.calendar_event_private_notes where event_id=new_id;
    else insert into public.calendar_event_private_notes(event_id,internal_notes,updated_by) values(new_id,r.internal_notes,actor)
      on conflict(event_id) do update set internal_notes=excluded.internal_notes,updated_by=excluded.updated_by,updated_at=now();
    end if;
    insert into public.calendar_audit_events(event_id,actor_id,action,details) values(new_id,actor,current_action,jsonb_build_object('status',next_status,'visibility',next_visibility));
    if high_risk and not p_preview then
     insert into public.calendar_audit_events(event_id,actor_id,action,reason,details) values(new_id,actor,'override',btrim(r.override_reason),jsonb_build_object('conflicts',warnings));
    end if;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',true,'conflicts',warnings,'reviewed_conflicts',review_token,'id',case when not p_preview then new_id end));
   exception when invalid_parameter_value or invalid_text_representation or invalid_datetime_format or datetime_field_overflow or check_violation or unique_violation or foreign_key_violation or not_null_violation or string_data_right_truncation then
    invalid:=true; get stacked diagnostics row_error=message_text;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',false,'error',row_error,'conflicts',warnings,'reviewed_conflicts',review_token));
   end;
  end loop;
  if p_preview or invalid then raise exception 'Calendar batch rollback' using errcode='P0C01'; end if;
 exception when sqlstate 'P0C01' then null;
 end;
 return jsonb_build_object('preview',p_preview,'committed',not p_preview and not invalid,'valid',not invalid,'rows',report);
end $fn$;
revoke all on function calendar_private.save_batch(jsonb,boolean,boolean) from public, anon, authenticated, service_role;
grant execute on function calendar_private.save_batch(jsonb,boolean,boolean) to authenticated;
create function public.calendar_save_batch(p_events jsonb,p_preview boolean default true,p_import boolean default false) returns jsonb
language sql volatile security invoker set search_path = '' as $fn$ select calendar_private.save_batch(p_events,p_preview,p_import) $fn$;
revoke all on function public.calendar_save_batch(jsonb,boolean,boolean) from public, anon, authenticated, service_role;
grant execute on function public.calendar_save_batch(jsonb,boolean,boolean) to authenticated;

-- Additive expansion; apply after annual_calendar_staging_foundation.
-- No role grants to individual users, no production data changes in staging review.
alter table public.calendar_events add column activity_level text not null default 'commission',
 add column organizer_parish_id uuid references public.registry_parishes(id) on delete restrict,
 add column organizer_body text,
 add column participation text not null default 'host';
update public.calendar_events set activity_level=case when organizer_ministry_id is null then 'commission' else 'ministry' end,
 participation=case when exists(select 1 from public.calendar_event_ministries m where m.event_id=calendar_events.id) then 'selected' else 'host' end;
alter table public.calendar_events add constraint calendar_activity_level_check check(activity_level in ('diocesan','commission','ministry','parish')),
 add constraint calendar_participation_check check(participation in ('diocese','selected','host')),
 add constraint calendar_organizer_scope_check check(
 (activity_level='ministry')=(organizer_ministry_id is not null) and (activity_level='parish')=(organizer_parish_id is not null)
 and (activity_level<>'diocesan' or nullif(btrim(organizer_body),'') is not null)
 and (activity_level in ('parish','diocesan') or organizer_body is null)
 and (organizer_body is null or length(btrim(organizer_body)) between 1 and 250));
create index calendar_events_parish_idx on public.calendar_events(organizer_parish_id);
create table public.calendar_event_parishes(event_id uuid not null references public.calendar_events(id) on delete restrict,parish_id uuid not null references public.registry_parishes(id) on delete restrict,primary key(event_id,parish_id));
create index calendar_event_parishes_parish_idx on public.calendar_event_parishes(parish_id,event_id);
alter table public.calendar_event_parishes enable row level security;
revoke all on public.calendar_event_parishes from public,anon,authenticated,service_role;

-- Scope and shared participants are evaluated separately from title and time.
create function calendar_private.scoped_conflicts(p_start timestamptz,p_end timestamptz,p_organizer uuid,p_ministries uuid[],p_venue text,p_exclude uuid,p_level text,p_parish uuid,p_parishes uuid[],p_participation text,p_body text)
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
declare result jsonb;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_start is null or p_end is null or p_end<=p_start then raise exception 'Invalid interval' using errcode='22023'; end if;
 with matches as (
 select e.id,e.title,e.starts_at,e.ends_at,e.venue,e.activity_level,e.organizer_parish_id,
 e.starts_at<p_end and e.ends_at>p_start as time_intersects,
 (e.organizer_parish_id is not null and (e.organizer_parish_id=p_parish or e.organizer_parish_id=any(coalesce(p_parishes,'{}'::uuid[])))
 or exists(select 1 from public.calendar_event_parishes x where x.event_id=e.id and (x.parish_id=p_parish or x.parish_id=any(coalesce(p_parishes,'{}'::uuid[]))))) as shared_parish,
 (e.organizer_ministry_id is not null and (e.organizer_ministry_id=p_organizer or e.organizer_ministry_id=any(coalesce(p_ministries,'{}'::uuid[])))
 or exists(select 1 from public.calendar_event_ministries x where x.event_id=e.id and (x.ministry_id=p_organizer or x.ministry_id=any(coalesce(p_ministries,'{}'::uuid[]))))) as shared_ministry,
 (e.activity_level='commission' and p_level='commission' or e.activity_level='diocesan' and p_level='diocesan' and lower(e.organizer_body)=lower(p_body)) as shared_office,
 (nullif(lower(btrim(p_venue)),'') is not null and lower(btrim(e.venue))=lower(btrim(p_venue))) as shared_venue,
 (e.participation='diocese' or p_participation='diocese') as diocese_wide,
 (e.activity_level='parish' and p_level='parish' and e.organizer_parish_id is distinct from p_parish and e.participation='host' and p_participation='host') as independent_parishes
 from public.calendar_events e where e.status in ('draft','published') and e.id is distinct from p_exclude
 and (e.starts_at at time zone 'Asia/Manila')::date <= ((p_end-interval '1 microsecond') at time zone 'Asia/Manila')::date
 and ((e.ends_at-interval '1 microsecond') at time zone 'Asia/Manila')::date >= (p_start at time zone 'Asia/Manila')::date
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'starts_at',starts_at,'ends_at',ends_at,'venue',venue,
 'severity',case when time_intersects and (shared_parish or shared_ministry or shared_office or shared_venue or diocese_wide) then 'high' when time_intersects and not independent_parishes then 'warning' else 'info' end,
 'overlap',time_intersects,'shared_ministry',coalesce(shared_ministry,false),'shared_venue',coalesce(shared_venue,false),
 'shared_parish',coalesce(shared_parish,false),'shared_office',coalesce(shared_office,false),'diocese_wide',diocese_wide) order by starts_at,id),'[]'::jsonb) into result from matches;
 return result;
end $fn$;
revoke all on function calendar_private.scoped_conflicts(timestamptz,timestamptz,uuid,uuid[],text,uuid,text,uuid,uuid[],text,text) from public,anon,authenticated,service_role;
-- Retain the old RPC contract for commission/ministry callers.
create or replace function calendar_private.conflicts(p_start timestamptz,p_end timestamptz,p_organizer uuid,p_ministries uuid[],p_venue text,p_exclude uuid)
returns jsonb language sql stable security definer set search_path='' as $fn$
 select calendar_private.scoped_conflicts(p_start,p_end,p_organizer,p_ministries,p_venue,p_exclude,case when p_organizer is null then 'commission' else 'ministry' end,null,'{}'::uuid[],'host',null)
$fn$;
create or replace function calendar_private.read_public(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare lo timestamptz; hi timestamptz; result jsonb;
begin
 if p_year is null or p_year not between 2000 and 2100 then raise exception 'Invalid calendar year' using errcode='22023'; end if;
 lo := make_timestamptz(p_year,1,1,0,0,0,'Asia/Manila');
 hi := make_timestamptz(p_year+1,1,1,0,0,0,'Asia/Manila');
 select coalesce(jsonb_agg(jsonb_build_object(
 'id',e.id,'title',e.title,'category',e.category,'starts_at',e.starts_at,'ends_at',e.ends_at,'all_day',e.all_day,
 'venue',e.venue,'description',e.public_description,'status',e.status,
 'level',e.activity_level,'participation',e.participation,
 'organizer',case e.activity_level when 'parish' then p.canonical_name when 'diocesan' then e.organizer_body when 'commission' then 'Commission on Worship & Liturgy' else m.canonical_name end,
 'organizer_body',e.organizer_body,
 'parish',p.canonical_name,
 'parishes',coalesce((select jsonb_agg(pp.canonical_name order by pp.canonical_name) from public.calendar_event_parishes ep join public.registry_parishes pp on pp.id=ep.parish_id where ep.event_id=e.id),'[]'::jsonb),
 'ministries',coalesce((select jsonb_agg(pm.canonical_name order by pm.canonical_name) from public.calendar_event_ministries em join public.registry_ministries pm on pm.id=em.ministry_id where em.event_id=e.id),'[]'::jsonb)
 ) order by e.starts_at,e.id),'[]'::jsonb) into result
 from public.calendar_events e left join public.registry_ministries m on m.id=e.organizer_ministry_id left join public.registry_parishes p on p.id=e.organizer_parish_id
 where e.visibility='public' and e.status in ('published','cancelled') and e.publicly_published_at is not null and e.starts_at<hi and e.ends_at>lo;
 return result;
end $fn$;


create or replace function calendar_private.read_admin(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare lo timestamptz; hi timestamptz;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_year is null or p_year not between 2000 and 2100 then raise exception 'Invalid calendar year' using errcode='22023'; end if;
 lo:=make_timestamptz(p_year,1,1,0,0,0,'Asia/Manila'); hi:=make_timestamptz(p_year+1,1,1,0,0,0,'Asia/Manila');
 return jsonb_build_object(
 'parishes',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',canonical_name,'active',active) order by canonical_name) from public.registry_parishes),'[]'::jsonb),
 'ministries',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',canonical_name,'active',active) order by canonical_name) from public.registry_ministries),'[]'::jsonb),
 'events',coalesce((select jsonb_agg(to_jsonb(e)||jsonb_build_object('internal_notes',n.internal_notes,'participating_parishes',coalesce((select jsonb_agg(ep.parish_id) from public.calendar_event_parishes ep where ep.event_id=e.id),'[]'::jsonb),'participating_ministries',coalesce((select jsonb_agg(em.ministry_id) from public.calendar_event_ministries em where em.event_id=e.id),'[]'::jsonb)) order by e.starts_at,e.id) from public.calendar_events e left join public.calendar_event_private_notes n on n.event_id=e.id where e.starts_at<hi and e.ends_at>lo),'[]'::jsonb));
end $fn$;

create or replace function calendar_private.save_batch(p_events jsonb,p_preview boolean,p_import boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $fn$
declare
 actor uuid:=auth.uid(); item jsonb; r record; existing public.calendar_events%rowtype;
 new_id uuid; ord integer:=0; report jsonb:='[]'; warnings jsonb; review_token jsonb; high_risk boolean; needs_ack boolean;
 invalid boolean:=false; next_status text; next_visibility text; next_publication timestamptz;
 import_id text; scope_level text; scope_participation text; scope_body text; seen uuid[]:='{}'; current_action text; row_error text;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_preview is null or p_import is null or jsonb_typeof(p_events) is distinct from 'array' then raise exception 'Invalid batch' using errcode='22023'; end if;
 if jsonb_array_length(p_events) not between 1 and 200 or pg_column_size(p_events)>1000000 then raise exception 'Batch size must be 1–200 rows and at most 1 MB' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(20261202,9171);
 begin
  for item in select value from jsonb_array_elements(p_events) loop
   ord:=ord+1; warnings:='[]'; review_token:='[]'; row_error:=null;
   begin
    if jsonb_typeof(item) is distinct from 'object' then raise exception 'Invalid event object' using errcode='22023'; end if;
    select * into r from jsonb_to_record(item) as x(
     id uuid,title text,category text,organizer_ministry_id uuid,starts_at timestamptz,ends_at timestamptz,
     all_day boolean,venue text,public_description text,visibility text,status text,import_key text,
     activity_level text,organizer_parish_id uuid,organizer_body text,participation text,participating_parishes uuid[],participating_ministries uuid[],internal_notes text,override_reason text,acknowledge boolean,reviewed_conflicts jsonb
    );
    if p_import and r.id is not null then raise exception 'CSV import cannot edit an existing event' using errcode='22023'; end if;
    if r.id is not null then
     if r.id=any(seen) then raise exception 'Duplicate edit target in batch' using errcode='22023'; end if;
     select * into existing from public.calendar_events e where e.id=r.id for update;
     if not found then raise exception 'Event does not exist' using errcode='22023'; end if;
     seen:=array_append(seen,r.id);
    end if;
    if r.title is null or length(btrim(r.title)) not between 1 and 250 or r.category is null or length(btrim(r.category)) not between 1 and 100 then raise exception 'Title and category are required' using errcode='22023'; end if;
    if r.starts_at is null or r.ends_at is null or not isfinite(r.starts_at) or not isfinite(r.ends_at) or r.ends_at<=r.starts_at or extract(year from r.starts_at at time zone 'Asia/Manila') not between 2000 and 2100 or extract(year from (r.ends_at-interval '1 microsecond') at time zone 'Asia/Manila') not between 2000 and 2100 then raise exception 'Invalid event date or interval' using errcode='22023'; end if;
    if coalesce(r.all_day,false) and ((r.starts_at at time zone 'Asia/Manila')::time<>time '00:00' or (r.ends_at at time zone 'Asia/Manila')::time<>time '00:00') then raise exception 'All-day dates must use Manila midnight' using errcode='22023'; end if;
    if length(coalesce(r.public_description,''))>10000 or length(coalesce(r.internal_notes,''))>10000 or length(coalesce(r.override_reason,''))>2000 or length(coalesce(r.venue,''))>250 then raise exception 'Event text exceeds its allowed length' using errcode='22023'; end if;
    if r.organizer_ministry_id is not null and not exists(select 1 from public.registry_ministries m where m.id=r.organizer_ministry_id and m.active) then raise exception 'Unknown or inactive organizing ministry' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m(id) where m.id is null or not exists(select 1 from public.registry_ministries fm where fm.id=m.id and fm.active)) then raise exception 'Unknown or inactive participating ministry' using errcode='22023'; end if;
    scope_level:=coalesce(r.activity_level,case when r.organizer_ministry_id is null then 'commission' else 'ministry' end);
    scope_participation:=coalesce(r.participation,case when cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))>0 or cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))>0 then 'selected' else 'host' end);
    scope_body:=nullif(btrim(r.organizer_body),'');
    if r.id is not null and not (item ? 'activity_level') and (existing.activity_level in ('diocesan','parish') or existing.participation='diocese' or exists(select 1 from public.calendar_event_parishes ep where ep.event_id=r.id)) then raise exception 'Use the updated calendar editor for this activity' using errcode='22023'; end if;
    if scope_level not in ('diocesan','commission','ministry','parish') or scope_participation not in ('diocese','selected','host') then raise exception 'Invalid activity level or participation' using errcode='22023'; end if;
    if (scope_level='ministry') is distinct from (r.organizer_ministry_id is not null) or (scope_level='parish') is distinct from (r.organizer_parish_id is not null) then raise exception 'Choose the organizer appropriate to the activity level' using errcode='22023'; end if;
    if (scope_level='diocesan' and scope_body is null) or (scope_level not in ('diocesan','parish') and scope_body is not null) or length(coalesce(scope_body,''))>250 then raise exception 'Invalid organizing office or parish committee' using errcode='22023'; end if;
    if r.organizer_parish_id is not null and not exists(select 1 from public.registry_parishes p where p.id=r.organizer_parish_id and p.active) then raise exception 'Unknown or inactive organizing parish' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_parishes,'{}'::uuid[])) p(id) where p.id is null or not exists(select 1 from public.registry_parishes fp where fp.id=p.id and fp.active)) then raise exception 'Unknown or inactive participating parish' using errcode='22023'; end if;
    if scope_participation='selected' and cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))+cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))=0 then raise exception 'Select at least one participating parish or ministry' using errcode='22023'; end if;
    if scope_participation='host' and cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))+cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))>0 then raise exception 'Host-only participation cannot include additional participants' using errcode='22023'; end if;
    next_status:=case when p_import then 'draft' else coalesce(r.status,'draft') end;
    next_visibility:=coalesce(r.visibility,'public');
    if next_status not in ('draft','published','cancelled','archived') or next_visibility not in ('public','internal') then raise exception 'Invalid publication status or visibility' using errcode='22023'; end if;
    import_id:=case when r.id is not null and not (item ? 'import_key') then existing.import_key else nullif(btrim(r.import_key),'') end;
    if import_id is not null and exists(select 1 from public.calendar_events e where e.import_key=import_id and e.id is distinct from r.id) then raise exception 'Duplicate import key' using errcode='22023'; end if;
    if next_status in ('draft','published') then
     if exists(select 1 from public.calendar_events e where e.id is distinct from r.id and e.status in ('draft','published') and lower(btrim(e.title))=lower(btrim(r.title)) and e.starts_at=r.starts_at and e.ends_at=r.ends_at and e.organizer_ministry_id is not distinct from r.organizer_ministry_id and e.activity_level=scope_level and e.organizer_parish_id is not distinct from r.organizer_parish_id and lower(coalesce(e.organizer_body,''))=lower(coalesce(scope_body,''))) then raise exception 'Potential duplicate event: title, schedule and organizer match' using errcode='22023'; end if;
     warnings:=calendar_private.scoped_conflicts(r.starts_at,r.ends_at,r.organizer_ministry_id,r.participating_ministries,nullif(btrim(r.venue),''),r.id,scope_level,r.organizer_parish_id,r.participating_parishes,scope_participation,scope_body);
     select coalesce(bool_or(j->>'severity'='high'),false),coalesce(bool_or(j->>'severity' in ('high','warning')),false) into high_risk,needs_ack from jsonb_array_elements(warnings) j;
     -- Ignore temporary preview IDs, but compare the entire displayed conflict multiset.
     select coalesce(jsonb_agg(j - 'id' order by (j - 'id')::text),'[]'::jsonb) into review_token from jsonb_array_elements(warnings) j;
     if not p_preview and jsonb_array_length(warnings)>0 and r.reviewed_conflicts is distinct from review_token then raise exception 'Schedule changed or was not reviewed; revalidate before saving' using errcode='22023'; end if;
     if not p_preview and needs_ack and not coalesce(r.acknowledge,false) then raise exception 'Scheduling warning must be acknowledged' using errcode='22023'; end if;
     if not p_preview and high_risk and nullif(btrim(r.override_reason),'') is null then raise exception 'High-priority conflict requires a justification' using errcode='22023'; end if;
    else high_risk:=false; end if;
    next_publication:=case
     when next_visibility='public' and next_status='published' then coalesce(case when r.id is not null and existing.visibility='public' then existing.publicly_published_at end,now())
     when next_visibility='public' and next_status='cancelled' and r.id is not null and existing.visibility='public' then existing.publicly_published_at
     else null end;
    if r.id is null then
     insert into public.calendar_events(title,category,organizer_ministry_id,starts_at,ends_at,all_day,venue,public_description,visibility,status,import_key,created_by,updated_by,publicly_published_at,activity_level,organizer_parish_id,organizer_body,participation)
     values(btrim(r.title),btrim(r.category),r.organizer_ministry_id,r.starts_at,r.ends_at,coalesce(r.all_day,false),nullif(btrim(r.venue),''),r.public_description,next_visibility,next_status,import_id,actor,actor,next_publication,scope_level,r.organizer_parish_id,scope_body,scope_participation) returning id into new_id;
     current_action:=case when p_import then 'import' when next_status='published' then 'publish' else 'create' end;
    else
     new_id:=r.id;
     update public.calendar_events set title=btrim(r.title),category=btrim(r.category),organizer_ministry_id=r.organizer_ministry_id,starts_at=r.starts_at,ends_at=r.ends_at,all_day=coalesce(r.all_day,false),venue=nullif(btrim(r.venue),''),public_description=r.public_description,visibility=next_visibility,status=next_status,import_key=import_id,updated_by=actor,updated_at=now(),publicly_published_at=next_publication,activity_level=scope_level,organizer_parish_id=r.organizer_parish_id,organizer_body=scope_body,participation=scope_participation where id=new_id;
     current_action:=case when existing.status is distinct from next_status and next_status='published' then 'publish' when existing.status is distinct from next_status and next_status='cancelled' then 'cancel' when existing.status is distinct from next_status and next_status='archived' then 'archive' else 'update' end;
    end if;
    delete from public.calendar_event_ministries where event_id=new_id;
    insert into public.calendar_event_ministries(event_id,ministry_id) select new_id,m from (select distinct unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m) q;
    delete from public.calendar_event_parishes where event_id=new_id;
    insert into public.calendar_event_parishes(event_id,parish_id) select new_id,p from (select distinct unnest(coalesce(r.participating_parishes,'{}'::uuid[])) p) q;
    if nullif(btrim(r.internal_notes),'') is null then delete from public.calendar_event_private_notes where event_id=new_id;
    else insert into public.calendar_event_private_notes(event_id,internal_notes,updated_by) values(new_id,r.internal_notes,actor)
      on conflict(event_id) do update set internal_notes=excluded.internal_notes,updated_by=excluded.updated_by,updated_at=now();
    end if;
    insert into public.calendar_audit_events(event_id,actor_id,action,details) values(new_id,actor,current_action,jsonb_build_object('status',next_status,'visibility',next_visibility,'activity_level',scope_level,'participation',scope_participation,'organizer_parish_id',r.organizer_parish_id,'organizer_body',scope_body));
    if high_risk and not p_preview then
     insert into public.calendar_audit_events(event_id,actor_id,action,reason,details) values(new_id,actor,'override',btrim(r.override_reason),jsonb_build_object('conflicts',warnings));
    end if;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',true,'conflicts',warnings,'reviewed_conflicts',review_token,'id',case when not p_preview then new_id end));
   exception when invalid_parameter_value or invalid_text_representation or invalid_datetime_format or datetime_field_overflow or check_violation or unique_violation or foreign_key_violation or not_null_violation or string_data_right_truncation then
    invalid:=true; get stacked diagnostics row_error=message_text;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',false,'error',row_error,'conflicts',warnings,'reviewed_conflicts',review_token));
   end;
  end loop;
  if p_preview or invalid then raise exception 'Calendar batch rollback' using errcode='P0C01'; end if;
 exception when sqlstate 'P0C01' then null;
 end;
 return jsonb_build_object('preview',p_preview,'committed',not p_preview and not invalid,'valid',not invalid,'rows',report);
end $fn$;


-- Read-only, paginated administrative audit history. Apply after organizational scope.
-- No new individual grants. Historical title is captured on future changes;
-- older entries use the current event title and are explicitly identified as such.
create index calendar_audit_created_id_idx on public.calendar_audit_events(created_at desc,id desc);
create index calendar_audit_event_created_idx on public.calendar_audit_events(event_id,created_at desc,id desc);
create function calendar_private.read_audit(p_event uuid,p_action text,p_before_at timestamptz,p_before_id uuid,p_limit integer)
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
declare rows jsonb; lim integer;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_limit is null or p_limit not between 1 and 100 or (p_before_at is null)<>(p_before_id is null) then raise exception 'Invalid audit pagination' using errcode='22023'; end if;
 if p_action is not null and p_action not in ('create','update','publish','cancel','archive','import','override') then raise exception 'Invalid action filter' using errcode='22023'; end if;
 lim:=p_limit+1;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc,q.id desc),'[]'::jsonb) into rows from (
  select a.id,a.event_id,a.actor_id,a.action,a.created_at,a.reason,
   coalesce(a.details->>'title',e.title) as title,
   a.details ? 'title' as historical_title,
   a.details->>'status' as status,a.details->>'visibility' as visibility,
   a.details->>'activity_level' as activity_level,
   case when a.action='override' and jsonb_typeof(a.details->'conflicts')='array' then jsonb_array_length(a.details->'conflicts') else null end as conflict_count
  from public.calendar_audit_events a join public.calendar_events e on e.id=a.event_id
  where (p_event is null or a.event_id=p_event) and (p_action is null or a.action=p_action)
  and (p_before_at is null or (a.created_at,a.id)<(p_before_at,p_before_id))
  order by a.created_at desc,a.id desc limit lim
 ) q;
 return jsonb_build_object('rows',case when jsonb_array_length(rows)>p_limit then rows-(jsonb_array_length(rows)-1) else rows end,'has_more',jsonb_array_length(rows)>p_limit);
end $fn$;
revoke all on function calendar_private.read_audit(uuid,text,timestamptz,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function calendar_private.read_audit(uuid,text,timestamptz,uuid,integer) to authenticated;
create function public.calendar_audit_history(p_event uuid default null,p_action text default null,p_before_at timestamptz default null,p_before_id uuid default null,p_limit integer default 50)
returns jsonb language sql stable security invoker set search_path='' as $fn$
 select calendar_private.read_audit(p_event,p_action,p_before_at,p_before_id,p_limit)
$fn$;
revoke all on function public.calendar_audit_history(uuid,text,timestamptz,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.calendar_audit_history(uuid,text,timestamptz,uuid,integer) to authenticated;

create or replace function calendar_private.save_batch(p_events jsonb,p_preview boolean,p_import boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $fn$
declare
 actor uuid:=auth.uid(); item jsonb; r record; existing public.calendar_events%rowtype;
 new_id uuid; ord integer:=0; report jsonb:='[]'; warnings jsonb; review_token jsonb; high_risk boolean; needs_ack boolean;
 invalid boolean:=false; next_status text; next_visibility text; next_publication timestamptz;
 import_id text; scope_level text; scope_participation text; scope_body text; seen uuid[]:='{}'; current_action text; row_error text;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_preview is null or p_import is null or jsonb_typeof(p_events) is distinct from 'array' then raise exception 'Invalid batch' using errcode='22023'; end if;
 if jsonb_array_length(p_events) not between 1 and 200 or pg_column_size(p_events)>1000000 then raise exception 'Batch size must be 1–200 rows and at most 1 MB' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(20261202,9171);
 begin
  for item in select value from jsonb_array_elements(p_events) loop
   ord:=ord+1; warnings:='[]'; review_token:='[]'; row_error:=null;
   begin
    if jsonb_typeof(item) is distinct from 'object' then raise exception 'Invalid event object' using errcode='22023'; end if;
    select * into r from jsonb_to_record(item) as x(
     id uuid,title text,category text,organizer_ministry_id uuid,starts_at timestamptz,ends_at timestamptz,
     all_day boolean,venue text,public_description text,visibility text,status text,import_key text,
     activity_level text,organizer_parish_id uuid,organizer_body text,participation text,participating_parishes uuid[],participating_ministries uuid[],internal_notes text,override_reason text,acknowledge boolean,reviewed_conflicts jsonb
    );
    if p_import and r.id is not null then raise exception 'CSV import cannot edit an existing event' using errcode='22023'; end if;
    if r.id is not null then
     if r.id=any(seen) then raise exception 'Duplicate edit target in batch' using errcode='22023'; end if;
     select * into existing from public.calendar_events e where e.id=r.id for update;
     if not found then raise exception 'Event does not exist' using errcode='22023'; end if;
     seen:=array_append(seen,r.id);
    end if;
    if r.title is null or length(btrim(r.title)) not between 1 and 250 or r.category is null or length(btrim(r.category)) not between 1 and 100 then raise exception 'Title and category are required' using errcode='22023'; end if;
    if r.starts_at is null or r.ends_at is null or not isfinite(r.starts_at) or not isfinite(r.ends_at) or r.ends_at<=r.starts_at or extract(year from r.starts_at at time zone 'Asia/Manila') not between 2000 and 2100 or extract(year from (r.ends_at-interval '1 microsecond') at time zone 'Asia/Manila') not between 2000 and 2100 then raise exception 'Invalid event date or interval' using errcode='22023'; end if;
    if coalesce(r.all_day,false) and ((r.starts_at at time zone 'Asia/Manila')::time<>time '00:00' or (r.ends_at at time zone 'Asia/Manila')::time<>time '00:00') then raise exception 'All-day dates must use Manila midnight' using errcode='22023'; end if;
    if length(coalesce(r.public_description,''))>10000 or length(coalesce(r.internal_notes,''))>10000 or length(coalesce(r.override_reason,''))>2000 or length(coalesce(r.venue,''))>250 then raise exception 'Event text exceeds its allowed length' using errcode='22023'; end if;
    if r.organizer_ministry_id is not null and not exists(select 1 from public.registry_ministries m where m.id=r.organizer_ministry_id and m.active) then raise exception 'Unknown or inactive organizing ministry' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m(id) where m.id is null or not exists(select 1 from public.registry_ministries fm where fm.id=m.id and fm.active)) then raise exception 'Unknown or inactive participating ministry' using errcode='22023'; end if;
    scope_level:=coalesce(r.activity_level,case when r.organizer_ministry_id is null then 'commission' else 'ministry' end);
    scope_participation:=coalesce(r.participation,case when cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))>0 or cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))>0 then 'selected' else 'host' end);
    scope_body:=nullif(btrim(r.organizer_body),'');
    if r.id is not null and not (item ? 'activity_level') and (existing.activity_level in ('diocesan','parish') or existing.participation='diocese' or exists(select 1 from public.calendar_event_parishes ep where ep.event_id=r.id)) then raise exception 'Use the updated calendar editor for this activity' using errcode='22023'; end if;
    if scope_level not in ('diocesan','commission','ministry','parish') or scope_participation not in ('diocese','selected','host') then raise exception 'Invalid activity level or participation' using errcode='22023'; end if;
    if (scope_level='ministry') is distinct from (r.organizer_ministry_id is not null) or (scope_level='parish') is distinct from (r.organizer_parish_id is not null) then raise exception 'Choose the organizer appropriate to the activity level' using errcode='22023'; end if;
    if (scope_level='diocesan' and scope_body is null) or (scope_level not in ('diocesan','parish') and scope_body is not null) or length(coalesce(scope_body,''))>250 then raise exception 'Invalid organizing office or parish committee' using errcode='22023'; end if;
    if r.organizer_parish_id is not null and not exists(select 1 from public.registry_parishes p where p.id=r.organizer_parish_id and p.active) then raise exception 'Unknown or inactive organizing parish' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_parishes,'{}'::uuid[])) p(id) where p.id is null or not exists(select 1 from public.registry_parishes fp where fp.id=p.id and fp.active)) then raise exception 'Unknown or inactive participating parish' using errcode='22023'; end if;
    if scope_participation='selected' and cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))+cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))=0 then raise exception 'Select at least one participating parish or ministry' using errcode='22023'; end if;
    if scope_participation='host' and cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))+cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))>0 then raise exception 'Host-only participation cannot include additional participants' using errcode='22023'; end if;
    next_status:=case when p_import then 'draft' else coalesce(r.status,'draft') end;
    next_visibility:=coalesce(r.visibility,'public');
    if next_status not in ('draft','published','cancelled','archived') or next_visibility not in ('public','internal') then raise exception 'Invalid publication status or visibility' using errcode='22023'; end if;
    import_id:=case when r.id is not null and not (item ? 'import_key') then existing.import_key else nullif(btrim(r.import_key),'') end;
    if import_id is not null and exists(select 1 from public.calendar_events e where e.import_key=import_id and e.id is distinct from r.id) then raise exception 'Duplicate import key' using errcode='22023'; end if;
    if next_status in ('draft','published') then
     if exists(select 1 from public.calendar_events e where e.id is distinct from r.id and e.status in ('draft','published') and lower(btrim(e.title))=lower(btrim(r.title)) and e.starts_at=r.starts_at and e.ends_at=r.ends_at and e.organizer_ministry_id is not distinct from r.organizer_ministry_id and e.activity_level=scope_level and e.organizer_parish_id is not distinct from r.organizer_parish_id and lower(coalesce(e.organizer_body,''))=lower(coalesce(scope_body,''))) then raise exception 'Potential duplicate event: title, schedule and organizer match' using errcode='22023'; end if;
     warnings:=calendar_private.scoped_conflicts(r.starts_at,r.ends_at,r.organizer_ministry_id,r.participating_ministries,nullif(btrim(r.venue),''),r.id,scope_level,r.organizer_parish_id,r.participating_parishes,scope_participation,scope_body);
     select coalesce(bool_or(j->>'severity'='high'),false),coalesce(bool_or(j->>'severity' in ('high','warning')),false) into high_risk,needs_ack from jsonb_array_elements(warnings) j;
     -- Ignore temporary preview IDs, but compare the entire displayed conflict multiset.
     select coalesce(jsonb_agg(j - 'id' order by (j - 'id')::text),'[]'::jsonb) into review_token from jsonb_array_elements(warnings) j;
     if not p_preview and jsonb_array_length(warnings)>0 and r.reviewed_conflicts is distinct from review_token then raise exception 'Schedule changed or was not reviewed; revalidate before saving' using errcode='22023'; end if;
     if not p_preview and needs_ack and not coalesce(r.acknowledge,false) then raise exception 'Scheduling warning must be acknowledged' using errcode='22023'; end if;
     if not p_preview and high_risk and nullif(btrim(r.override_reason),'') is null then raise exception 'High-priority conflict requires a justification' using errcode='22023'; end if;
    else high_risk:=false; end if;
    next_publication:=case
     when next_visibility='public' and next_status='published' then coalesce(case when r.id is not null and existing.visibility='public' then existing.publicly_published_at end,now())
     when next_visibility='public' and next_status='cancelled' and r.id is not null and existing.visibility='public' then existing.publicly_published_at
     else null end;
    if r.id is null then
     insert into public.calendar_events(title,category,organizer_ministry_id,starts_at,ends_at,all_day,venue,public_description,visibility,status,import_key,created_by,updated_by,publicly_published_at,activity_level,organizer_parish_id,organizer_body,participation)
     values(btrim(r.title),btrim(r.category),r.organizer_ministry_id,r.starts_at,r.ends_at,coalesce(r.all_day,false),nullif(btrim(r.venue),''),r.public_description,next_visibility,next_status,import_id,actor,actor,next_publication,scope_level,r.organizer_parish_id,scope_body,scope_participation) returning id into new_id;
     current_action:=case when p_import then 'import' when next_status='published' then 'publish' else 'create' end;
    else
     new_id:=r.id;
     update public.calendar_events set title=btrim(r.title),category=btrim(r.category),organizer_ministry_id=r.organizer_ministry_id,starts_at=r.starts_at,ends_at=r.ends_at,all_day=coalesce(r.all_day,false),venue=nullif(btrim(r.venue),''),public_description=r.public_description,visibility=next_visibility,status=next_status,import_key=import_id,updated_by=actor,updated_at=now(),publicly_published_at=next_publication,activity_level=scope_level,organizer_parish_id=r.organizer_parish_id,organizer_body=scope_body,participation=scope_participation where id=new_id;
     current_action:=case when existing.status is distinct from next_status and next_status='published' then 'publish' when existing.status is distinct from next_status and next_status='cancelled' then 'cancel' when existing.status is distinct from next_status and next_status='archived' then 'archive' else 'update' end;
    end if;
    delete from public.calendar_event_ministries where event_id=new_id;
    insert into public.calendar_event_ministries(event_id,ministry_id) select new_id,m from (select distinct unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m) q;
    delete from public.calendar_event_parishes where event_id=new_id;
    insert into public.calendar_event_parishes(event_id,parish_id) select new_id,p from (select distinct unnest(coalesce(r.participating_parishes,'{}'::uuid[])) p) q;
    if nullif(btrim(r.internal_notes),'') is null then delete from public.calendar_event_private_notes where event_id=new_id;
    else insert into public.calendar_event_private_notes(event_id,internal_notes,updated_by) values(new_id,r.internal_notes,actor)
      on conflict(event_id) do update set internal_notes=excluded.internal_notes,updated_by=excluded.updated_by,updated_at=now();
    end if;
    insert into public.calendar_audit_events(event_id,actor_id,action,details) values(new_id,actor,current_action,jsonb_build_object('title',btrim(r.title),'status',next_status,'visibility',next_visibility,'activity_level',scope_level,'participation',scope_participation,'organizer_parish_id',r.organizer_parish_id,'organizer_body',scope_body));
    if high_risk and not p_preview then
     insert into public.calendar_audit_events(event_id,actor_id,action,reason,details) values(new_id,actor,'override',btrim(r.override_reason),jsonb_build_object('title',btrim(r.title),'conflicts',warnings));
    end if;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',true,'conflicts',warnings,'reviewed_conflicts',review_token,'id',case when not p_preview then new_id end));
   exception when invalid_parameter_value or invalid_text_representation or invalid_datetime_format or datetime_field_overflow or check_violation or unique_violation or foreign_key_violation or not_null_violation or string_data_right_truncation then
    invalid:=true; get stacked diagnostics row_error=message_text;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',false,'error',row_error,'conflicts',warnings,'reviewed_conflicts',review_token));
   end;
  end loop;
  if p_preview or invalid then raise exception 'Calendar batch rollback' using errcode='P0C01'; end if;
 exception when sqlstate 'P0C01' then null;
 end;
 return jsonb_build_object('preview',p_preview,'committed',not p_preview and not invalid,'valid',not invalid,'rows',report);
end $fn$;


-- Prevent lost updates between editors. Existing records start at revision one.
alter table public.calendar_events add column revision bigint not null default 1 check(revision>0);
create or replace function calendar_private.save_batch(p_events jsonb,p_preview boolean,p_import boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $fn$
declare
 actor uuid:=auth.uid(); item jsonb; r record; existing public.calendar_events%rowtype;
 new_id uuid; ord integer:=0; report jsonb:='[]'; warnings jsonb; review_token jsonb; high_risk boolean; needs_ack boolean;
 invalid boolean:=false; next_status text; next_visibility text; next_publication timestamptz;
 import_id text; scope_level text; scope_participation text; scope_body text; seen uuid[]:='{}'; current_action text; row_error text;
begin
 if not calendar_private.can_edit() then raise exception 'Calendar permission required' using errcode='42501'; end if;
 if p_preview is null or p_import is null or jsonb_typeof(p_events) is distinct from 'array' then raise exception 'Invalid batch' using errcode='22023'; end if;
 if jsonb_array_length(p_events) not between 1 and 200 or pg_column_size(p_events)>1000000 then raise exception 'Batch size must be 1–200 rows and at most 1 MB' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(20261202,9171);
 begin
  for item in select value from jsonb_array_elements(p_events) loop
   ord:=ord+1; warnings:='[]'; review_token:='[]'; row_error:=null;
   begin
    if jsonb_typeof(item) is distinct from 'object' then raise exception 'Invalid event object' using errcode='22023'; end if;
    select * into r from jsonb_to_record(item) as x(
     id uuid,expected_revision bigint,title text,category text,organizer_ministry_id uuid,starts_at timestamptz,ends_at timestamptz,
     all_day boolean,venue text,public_description text,visibility text,status text,import_key text,
     activity_level text,organizer_parish_id uuid,organizer_body text,participation text,participating_parishes uuid[],participating_ministries uuid[],internal_notes text,override_reason text,acknowledge boolean,reviewed_conflicts jsonb
    );
    if p_import and r.id is not null then raise exception 'CSV import cannot edit an existing event' using errcode='22023'; end if;
    if r.id is not null then
     if r.id=any(seen) then raise exception 'Duplicate edit target in batch' using errcode='22023'; end if;
     select * into existing from public.calendar_events e where e.id=r.id for update;
     if not found then raise exception 'Event does not exist' using errcode='22023'; end if;
     if r.expected_revision is null or r.expected_revision<>existing.revision then raise exception 'Event changed since it was opened; reload before editing' using errcode='22023'; end if;
     seen:=array_append(seen,r.id);
    end if;
    if r.title is null or length(btrim(r.title)) not between 1 and 250 or r.category is null or length(btrim(r.category)) not between 1 and 100 then raise exception 'Title and category are required' using errcode='22023'; end if;
    if r.starts_at is null or r.ends_at is null or not isfinite(r.starts_at) or not isfinite(r.ends_at) or r.ends_at<=r.starts_at or extract(year from r.starts_at at time zone 'Asia/Manila') not between 2000 and 2100 or extract(year from (r.ends_at-interval '1 microsecond') at time zone 'Asia/Manila') not between 2000 and 2100 then raise exception 'Invalid event date or interval' using errcode='22023'; end if;
    if coalesce(r.all_day,false) and ((r.starts_at at time zone 'Asia/Manila')::time<>time '00:00' or (r.ends_at at time zone 'Asia/Manila')::time<>time '00:00') then raise exception 'All-day dates must use Manila midnight' using errcode='22023'; end if;
    if length(coalesce(r.public_description,''))>10000 or length(coalesce(r.internal_notes,''))>10000 or length(coalesce(r.override_reason,''))>2000 or length(coalesce(r.venue,''))>250 then raise exception 'Event text exceeds its allowed length' using errcode='22023'; end if;
    if r.organizer_ministry_id is not null and not exists(select 1 from public.registry_ministries m where m.id=r.organizer_ministry_id and m.active) then raise exception 'Unknown or inactive organizing ministry' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m(id) where m.id is null or not exists(select 1 from public.registry_ministries fm where fm.id=m.id and fm.active)) then raise exception 'Unknown or inactive participating ministry' using errcode='22023'; end if;
    scope_level:=coalesce(r.activity_level,case when r.organizer_ministry_id is null then 'commission' else 'ministry' end);
    scope_participation:=coalesce(r.participation,case when cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))>0 or cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))>0 then 'selected' else 'host' end);
    scope_body:=nullif(btrim(r.organizer_body),'');
    if r.id is not null and not (item ? 'activity_level') and (existing.activity_level in ('diocesan','parish') or existing.participation='diocese' or exists(select 1 from public.calendar_event_parishes ep where ep.event_id=r.id)) then raise exception 'Use the updated calendar editor for this activity' using errcode='22023'; end if;
    if scope_level not in ('diocesan','commission','ministry','parish') or scope_participation not in ('diocese','selected','host') then raise exception 'Invalid activity level or participation' using errcode='22023'; end if;
    if (scope_level='ministry') is distinct from (r.organizer_ministry_id is not null) or (scope_level='parish') is distinct from (r.organizer_parish_id is not null) then raise exception 'Choose the organizer appropriate to the activity level' using errcode='22023'; end if;
    if (scope_level='diocesan' and scope_body is null) or (scope_level not in ('diocesan','parish') and scope_body is not null) or length(coalesce(scope_body,''))>250 then raise exception 'Invalid organizing office or parish committee' using errcode='22023'; end if;
    if r.organizer_parish_id is not null and not exists(select 1 from public.registry_parishes p where p.id=r.organizer_parish_id and p.active) then raise exception 'Unknown or inactive organizing parish' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_parishes,'{}'::uuid[])) p(id) where p.id is null or not exists(select 1 from public.registry_parishes fp where fp.id=p.id and fp.active)) then raise exception 'Unknown or inactive participating parish' using errcode='22023'; end if;
    if scope_participation='selected' and cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))+cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))=0 then raise exception 'Select at least one participating parish or ministry' using errcode='22023'; end if;
    if scope_participation='host' and cardinality(coalesce(r.participating_parishes,'{}'::uuid[]))+cardinality(coalesce(r.participating_ministries,'{}'::uuid[]))>0 then raise exception 'Host-only participation cannot include additional participants' using errcode='22023'; end if;
    next_status:=case when p_import then 'draft' else coalesce(r.status,'draft') end;
    next_visibility:=coalesce(r.visibility,'public');
    if next_status not in ('draft','published','cancelled','archived') or next_visibility not in ('public','internal') then raise exception 'Invalid publication status or visibility' using errcode='22023'; end if;
    import_id:=case when r.id is not null and not (item ? 'import_key') then existing.import_key else nullif(btrim(r.import_key),'') end;
    if import_id is not null and exists(select 1 from public.calendar_events e where e.import_key=import_id and e.id is distinct from r.id) then raise exception 'Duplicate import key' using errcode='22023'; end if;
    if next_status in ('draft','published') then
     if exists(select 1 from public.calendar_events e where e.id is distinct from r.id and e.status in ('draft','published') and lower(btrim(e.title))=lower(btrim(r.title)) and e.starts_at=r.starts_at and e.ends_at=r.ends_at and e.organizer_ministry_id is not distinct from r.organizer_ministry_id and e.activity_level=scope_level and e.organizer_parish_id is not distinct from r.organizer_parish_id and lower(coalesce(e.organizer_body,''))=lower(coalesce(scope_body,''))) then raise exception 'Potential duplicate event: title, schedule and organizer match' using errcode='22023'; end if;
     warnings:=calendar_private.scoped_conflicts(r.starts_at,r.ends_at,r.organizer_ministry_id,r.participating_ministries,nullif(btrim(r.venue),''),r.id,scope_level,r.organizer_parish_id,r.participating_parishes,scope_participation,scope_body);
     select coalesce(bool_or(j->>'severity'='high'),false),coalesce(bool_or(j->>'severity' in ('high','warning')),false) into high_risk,needs_ack from jsonb_array_elements(warnings) j;
     -- Ignore temporary preview IDs, but compare the entire displayed conflict multiset.
     select coalesce(jsonb_agg(j - 'id' order by (j - 'id')::text),'[]'::jsonb) into review_token from jsonb_array_elements(warnings) j;
     if not p_preview and jsonb_array_length(warnings)>0 and r.reviewed_conflicts is distinct from review_token then raise exception 'Schedule changed or was not reviewed; revalidate before saving' using errcode='22023'; end if;
     if not p_preview and needs_ack and not coalesce(r.acknowledge,false) then raise exception 'Scheduling warning must be acknowledged' using errcode='22023'; end if;
     if not p_preview and high_risk and nullif(btrim(r.override_reason),'') is null then raise exception 'High-priority conflict requires a justification' using errcode='22023'; end if;
    else high_risk:=false; end if;
    next_publication:=case
     when next_visibility='public' and next_status='published' then coalesce(case when r.id is not null and existing.visibility='public' then existing.publicly_published_at end,now())
     when next_visibility='public' and next_status='cancelled' and r.id is not null and existing.visibility='public' then existing.publicly_published_at
     else null end;
    if r.id is null then
     insert into public.calendar_events(title,category,organizer_ministry_id,starts_at,ends_at,all_day,venue,public_description,visibility,status,import_key,created_by,updated_by,publicly_published_at,activity_level,organizer_parish_id,organizer_body,participation)
     values(btrim(r.title),btrim(r.category),r.organizer_ministry_id,r.starts_at,r.ends_at,coalesce(r.all_day,false),nullif(btrim(r.venue),''),r.public_description,next_visibility,next_status,import_id,actor,actor,next_publication,scope_level,r.organizer_parish_id,scope_body,scope_participation) returning id into new_id;
     current_action:=case when p_import then 'import' when next_status='published' then 'publish' else 'create' end;
    else
     new_id:=r.id;
     update public.calendar_events set title=btrim(r.title),category=btrim(r.category),organizer_ministry_id=r.organizer_ministry_id,starts_at=r.starts_at,ends_at=r.ends_at,all_day=coalesce(r.all_day,false),venue=nullif(btrim(r.venue),''),public_description=r.public_description,visibility=next_visibility,status=next_status,import_key=import_id,updated_by=actor,updated_at=now(),revision=revision+1,publicly_published_at=next_publication,activity_level=scope_level,organizer_parish_id=r.organizer_parish_id,organizer_body=scope_body,participation=scope_participation where id=new_id;
     current_action:=case when existing.status is distinct from next_status and next_status='published' then 'publish' when existing.status is distinct from next_status and next_status='cancelled' then 'cancel' when existing.status is distinct from next_status and next_status='archived' then 'archive' else 'update' end;
    end if;
    delete from public.calendar_event_ministries where event_id=new_id;
    insert into public.calendar_event_ministries(event_id,ministry_id) select new_id,m from (select distinct unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m) q;
    delete from public.calendar_event_parishes where event_id=new_id;
    insert into public.calendar_event_parishes(event_id,parish_id) select new_id,p from (select distinct unnest(coalesce(r.participating_parishes,'{}'::uuid[])) p) q;
    if nullif(btrim(r.internal_notes),'') is null then delete from public.calendar_event_private_notes where event_id=new_id;
    else insert into public.calendar_event_private_notes(event_id,internal_notes,updated_by) values(new_id,r.internal_notes,actor)
      on conflict(event_id) do update set internal_notes=excluded.internal_notes,updated_by=excluded.updated_by,updated_at=now();
    end if;
    insert into public.calendar_audit_events(event_id,actor_id,action,details) values(new_id,actor,current_action,jsonb_build_object('title',btrim(r.title),'status',next_status,'visibility',next_visibility,'activity_level',scope_level,'participation',scope_participation,'organizer_parish_id',r.organizer_parish_id,'organizer_body',scope_body));
    if high_risk and not p_preview then
     insert into public.calendar_audit_events(event_id,actor_id,action,reason,details) values(new_id,actor,'override',btrim(r.override_reason),jsonb_build_object('title',btrim(r.title),'conflicts',warnings));
    end if;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',true,'conflicts',warnings,'reviewed_conflicts',review_token,'id',case when not p_preview then new_id end));
   exception when invalid_parameter_value or invalid_text_representation or invalid_datetime_format or datetime_field_overflow or check_violation or unique_violation or foreign_key_violation or not_null_violation or string_data_right_truncation then
    invalid:=true; get stacked diagnostics row_error=message_text;
    report:=report||jsonb_build_array(jsonb_build_object('row',ord,'valid',false,'error',row_error,'conflicts',warnings,'reviewed_conflicts',review_token));
   end;
  end loop;
  if p_preview or invalid then raise exception 'Calendar batch rollback' using errcode='P0C01'; end if;
 exception when sqlstate 'P0C01' then null;
 end;
 return jsonb_build_object('preview',p_preview,'committed',not p_preview and not invalid,'valid',not invalid,'rows',report);
end $fn$;


commit;
