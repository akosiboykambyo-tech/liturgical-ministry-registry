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

rollback;
