-- COWL-DOK Annual Calendar: phase 1 review candidate, NOT a deployment migration.
-- Execute only against an approved isolated TEST database. Always rolls back.
-- Requires public.fs_ministries(id uuid), verified in Ministry-Registry-Test.
-- No changes to existing registry, Ordo, Auth or finance objects.
begin;

create table public.calendar_events (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 1 and 250),
  category text not null check (length(btrim(category)) between 1 and 100),
  organizer_ministry_id uuid references public.fs_ministries(id) on delete restrict,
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
  ministry_id uuid not null references public.fs_ministries(id) on delete restrict,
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

-- Smoke checks (run as database owner; signed role/API checks remain required).
do $$
declare
  actor uuid := gen_random_uuid();
  event_id uuid;
  tbl text;
  role_name text;
begin
  foreach tbl in array array['calendar_events','calendar_event_ministries','calendar_event_private_notes','calendar_audit_events'] loop
    if not exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relname=tbl and c.relrowsecurity) then
      raise exception 'RLS missing on %',tbl;
    end if;
    foreach role_name in array array['anon','authenticated'] loop
      if has_table_privilege(role_name,'public.'||tbl,'SELECT')
        or has_table_privilege(role_name,'public.'||tbl,'INSERT')
        or has_table_privilege(role_name,'public.'||tbl,'UPDATE')
        or has_table_privilege(role_name,'public.'||tbl,'DELETE') then
        raise exception 'Unexpected browser privilege: % %',role_name,tbl;
      end if;
    end loop;
  end loop;
  if has_table_privilege('service_role','public.calendar_audit_events','UPDATE')
    or has_table_privilege('service_role','public.calendar_audit_events','DELETE') then
    raise exception 'Audit records must be append-only for service role';
  end if;

  insert into public.calendar_events(title,category,starts_at,ends_at,all_day,created_by,updated_by)
  values ('Synthetic calendar fixture','Meeting','2027-01-16 00:00+08','2027-01-17 00:00+08',true,actor,actor)
  returning id into event_id;
  if not exists (select 1 from public.calendar_events e where e.id=event_id and e.status='draft') then
    raise exception 'Default draft missing';
  end if;
  begin
    insert into public.calendar_events(title,category,starts_at,ends_at,created_by,updated_by)
    values ('Invalid interval','Meeting','2027-01-16 10:00+08','2027-01-16 09:00+08',actor,actor);
    raise exception 'Invalid interval accepted';
  exception when check_violation then null;
  end;
  begin
    insert into public.calendar_events(title,category,starts_at,ends_at,all_day,created_by,updated_by)
    values ('Invalid all day','Meeting','2027-01-16 09:00+08','2027-01-17 00:00+08',true,actor,actor);
    raise exception 'Invalid all-day interval accepted';
  exception when check_violation then null;
  end;
  begin
    insert into public.calendar_audit_events(event_id,actor_id,action)
    values (event_id,actor,'override');
    raise exception 'Override without reason accepted';
  exception when check_violation then null;
  end;
end $$;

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
 'ministries',coalesce((select jsonb_agg(pm.canonical_name order by pm.canonical_name) from public.calendar_event_ministries em join public.fs_ministries pm on pm.id=em.ministry_id where em.event_id=e.id),'[]'::jsonb)
 ) order by e.starts_at,e.id),'[]'::jsonb) into result
 from public.calendar_events e left join public.fs_ministries m on m.id=e.organizer_ministry_id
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
do $qa$
declare a uuid:=gen_random_uuid(); e uuid; fixture_admin uuid; result jsonb;
begin
 insert into public.calendar_events(title,category,starts_at,ends_at,status,visibility,created_by,updated_by,public_description,import_key)
 values ('Public QA','Meeting','2027-01-16 08:00+08','2027-01-16 12:00+08','published','public',a,a,'Public text','private-key-QA') returning id into e;
 insert into public.calendar_event_private_notes(event_id,internal_notes,updated_by) values(e,'PRIVATE_QA',a);
 insert into public.calendar_events(title,category,starts_at,ends_at,status,visibility,created_by,updated_by)
 values ('Hidden QA','Meeting','2027-01-16 09:00+08','2027-01-16 10:00+08','published','internal',a,a);
 result:=public.calendar_public_events(2027);
 if jsonb_array_length(result)<>1 or result::text like '%PRIVATE_QA%' or result::text like '%private-key-QA%' or result::text like '%Hidden QA%' or (result->0 ? 'created_by') then raise exception 'Public projection failed'; end if;
 if jsonb_array_length(public.calendar_public_events(2028))<>0 then raise exception 'Year filter failed'; end if;
 if has_function_privilege('anon','public.calendar_check_conflicts(timestamptz,timestamptz,uuid,uuid[],text,uuid)','EXECUTE') then raise exception 'Anonymous conflict access'; end if;
 if has_table_privilege('authenticated','calendar_private.editors','INSERT') then raise exception 'Editor self provisioning'; end if;
 select x.user_id into fixture_admin from registry_private.registration_administrators x where x.active and x.revoked_at is null and exists(select 1 from auth.users u where u.id=x.user_id) limit 1;
 if fixture_admin is null then raise exception 'No existing active registry admin test fixture'; end if;
 perform set_config('request.jwt.claim.sub',fixture_admin::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',fixture_admin,'role','authenticated','is_anonymous',false)::text,true);
 if public.calendar_can_edit() then raise exception 'Registry-only access incorrectly authorized'; end if;
 insert into calendar_private.editors(user_id) values(fixture_admin);
 if not public.calendar_can_edit() then raise exception 'Explicit grant not recognized'; end if;
 result:=public.calendar_check_conflicts('2027-01-16 10:00+08','2027-01-16 11:00+08');
 if not exists(select 1 from jsonb_array_elements(result) j where j->>'id'=e::text and j->>'severity'='high') then raise exception 'Overlap detection failed'; end if;
 result:=public.calendar_check_conflicts('2027-01-16 12:00+08','2027-01-16 13:00+08');
 if not exists(select 1 from jsonb_array_elements(result) j where j->>'id'=e::text and j->>'severity'='info') then raise exception 'Adjacent event misclassified'; end if;
 result:=public.calendar_check_conflicts('2027-01-16 10:00+08','2027-01-16 11:00+08',null,'{}',null,e);
 if exists(select 1 from jsonb_array_elements(result) j where j->>'id'=e::text) then raise exception 'Edited event not excluded'; end if;
 update calendar_private.editors set revoked_at=now() where user_id=fixture_admin;
 if public.calendar_can_edit() then raise exception 'Revoked grant incorrectly authorized'; end if;
 begin
 perform public.calendar_check_conflicts('2027-01-16 10:00+08','2027-01-16 11:00+08');
 raise exception 'Revoked conflict access';
 exception when insufficient_privilege then null;
 end;
end $qa$;
set local role anon;
do $qa$ begin
 if jsonb_array_length(public.calendar_public_events(2027))<>1 then raise exception 'Guest public projection failed'; end if;
end $qa$;
reset role;


-- Mutation candidate. Keep all event writes behind the authorized, serialized RPC.
alter table public.calendar_events add column publicly_published_at timestamptz;
update public.calendar_events set publicly_published_at=created_at where status='published' and visibility='public';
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
 'ministries',coalesce((select jsonb_agg(pm.canonical_name order by pm.canonical_name) from public.calendar_event_ministries em join public.fs_ministries pm on pm.id=em.ministry_id where em.event_id=e.id),'[]'::jsonb)
 ) order by e.starts_at,e.id),'[]'::jsonb) into result
 from public.calendar_events e left join public.fs_ministries m on m.id=e.organizer_ministry_id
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
 'ministries',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',canonical_name,'active',active) order by canonical_name) from public.fs_ministries),'[]'::jsonb),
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
    if r.organizer_ministry_id is not null and not exists(select 1 from public.fs_ministries m where m.id=r.organizer_ministry_id and m.active) then raise exception 'Unknown or inactive organizing ministry' using errcode='22023'; end if;
    if exists(select 1 from unnest(coalesce(r.participating_ministries,'{}'::uuid[])) m(id) where m.id is null or not exists(select 1 from public.fs_ministries fm where fm.id=m.id and fm.active)) then raise exception 'Unknown or inactive participating ministry' using errcode='22023'; end if;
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

-- Additional rollback-only checks; SQL claims are synthetic, not signed HTTP sessions.
do $qa$
declare editor uuid; r jsonb; entry jsonb; new_id uuid; prior_count integer; token jsonb;
begin
 select user_id into editor from calendar_private.editors limit 1;
 update calendar_private.editors set revoked_at=null where user_id=editor;
 perform set_config('request.jwt.claim.sub',editor::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',editor,'role','authenticated','is_anonymous',false)::text,true);
 if not public.calendar_can_edit() then raise exception 'Editor fixture unavailable'; end if;
 if has_function_privilege('anon','public.calendar_save_batch(jsonb,boolean,boolean)','EXECUTE') then raise exception 'Guest can mutate'; end if;
 if has_table_privilege('service_role','public.calendar_events','INSERT') then raise exception 'Direct service writes still enabled'; end if;
 entry:=jsonb_build_object('title','Batch QA','category','Meeting','starts_at','2027-02-01T08:00:00+08:00','ends_at','2027-02-01T09:00:00+08:00','status','published','import_key','qa-batch-1','internal_notes','Private batch note');
 select count(*) into prior_count from public.calendar_events;
 r:=public.calendar_save_batch(jsonb_build_array(entry),true,true);
 if not (r->>'valid')::boolean or (r->>'committed')::boolean or (select count(*) from public.calendar_events)<>prior_count then raise exception 'Preview persisted changes or failed: %',r; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry),false,true);
 if not (r->>'committed')::boolean then raise exception 'Import failed: %',r; end if;
 new_id:=(r->'rows'->0->>'id')::uuid;
 if not exists(select 1 from public.calendar_events where id=new_id and status='draft' and created_by=editor) then raise exception 'CSV import draft or actor attribution incorrect'; end if;
 if not exists(select 1 from public.calendar_audit_events where event_id=new_id and actor_id=editor and action='import') then raise exception 'Import audit missing'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Duplicate key')),false,true);
 if (r->>'committed')::boolean or (select count(*) from public.calendar_events)<>prior_count+1 then raise exception 'Duplicate import committed'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Atomic valid','import_key','qa-batch-2','starts_at','2027-02-03T08:00:00+08:00','ends_at','2027-02-03T09:00:00+08:00'),jsonb_build_object('title','Broken')),false,true);
 if (r->>'committed')::boolean or exists(select 1 from public.calendar_events where import_key='qa-batch-2') then raise exception 'Invalid batch partially committed'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('id',new_id,'status','published')),false,false);
 if not (r->>'committed')::boolean or not exists(select 1 from jsonb_array_elements(public.calendar_public_events(2027)) j where j->>'id'=new_id::text) then raise exception 'Publish failed: %',r; end if;
 if public.calendar_public_events(2027)::text like '%Private batch note%' then raise exception 'Private notes leaked'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Overlap QA','import_key','qa-overlap')),true,false);
 token:=r->'rows'->0->'reviewed_conflicts';
 if not (r->>'valid')::boolean or jsonb_array_length(token)=0 then raise exception 'Overlap review token missing'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Overlap QA','import_key','qa-overlap','reviewed_conflicts',token)),false,false);
 if (r->>'committed')::boolean then raise exception 'Unacknowledged overlap committed'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Overlap QA','import_key','qa-overlap','acknowledge',true,'reviewed_conflicts',token)),false,false);
 if (r->>'committed')::boolean then raise exception 'High conflict without reason committed'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Overlap QA','import_key','qa-overlap','acknowledge',true,'override_reason','Synthetic test exception','reviewed_conflicts','[]'::jsonb)),false,false);
 if (r->>'committed')::boolean then raise exception 'Stale review committed'; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Overlap QA','import_key','qa-overlap','acknowledge',true,'override_reason','Synthetic test exception','reviewed_conflicts',token)),false,false);
 if not (r->>'committed')::boolean or not exists(select 1 from public.calendar_audit_events where action='override' and reason='Synthetic test exception') then raise exception 'Authorized override failed: %',r; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('id',new_id,'status','cancelled')),false,false);
 if not (r->>'committed')::boolean or not exists(select 1 from jsonb_array_elements(public.calendar_public_events(2027)) j where j->>'id'=new_id::text and j->>'status'='cancelled') then raise exception 'Published cancellation missing: %',r; end if;
 r:=public.calendar_save_batch(jsonb_build_array(entry||jsonb_build_object('title','Never Published QA','import_key','qa-unpublished','status','cancelled')),false,false);
 if not (r->>'committed')::boolean or exists(select 1 from jsonb_array_elements(public.calendar_public_events(2027)) j where j->>'title'='Never Published QA') then raise exception 'Unpublished cancellation leaked'; end if;
 if not exists(select 1 from jsonb_array_elements(public.calendar_admin_snapshot(2027)->'events') j where j->>'id'=new_id::text and j->>'internal_notes'='Private batch note') then raise exception 'Authorized admin projection failed'; end if;
end $qa$;

rollback;
