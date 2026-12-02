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
rollback;
