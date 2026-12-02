-- ORDO STORAGE PROPOSAL ONLY. DO NOT APPLY to production.
-- This file is not an executable deployment migration. Review against current main,
-- approved editorial roles, and a non-production database before adoption.
-- No application role grants or public policies are defined at this stage.
begin;

create table public.ordo_entries (
  id uuid primary key default gen_random_uuid(),
  liturgical_date date not null,
  mass_variant text not null check (mass_variant ~ '^[a-z0-9][a-z0-9_-]{0,63}$'),
  scope_key text not null default 'diocese' check (length(scope_key) between 1 and 100),
  created_at timestamptz not null default now(),
  unique (liturgical_date, mass_variant, scope_key)
);

-- Immutable revisions: do not overwrite a published revision via a later import.
-- An edition belongs to a date/variant/scope and has an independent language.
create table public.ordo_editions (
  id uuid primary key default gen_random_uuid(),
  entry_id uuid not null references public.ordo_entries(id) on delete restrict,
  language text not null check (language in ('tl','en')),
  revision integer not null check (revision > 0),
  celebration text not null check (length(btrim(celebration)) > 0),
  season text not null check (season in ('Advent','Christmas','Lent','Paschal Triduum','Easter','Ordinary Time')),
  color text not null check (color in ('green','violet','white','red','rose','black','gold')),
  rank text not null check (rank in ('Weekday','Sunday','Optional Memorial','Memorial','Feast','Solemnity','Other')),
  first_reference text not null,
  first_text text,
  psalm_reference text not null,
  psalm_response text,
  psalm_text text,
  second_reference text,
  second_text text,
  acclamation_reference text,
  acclamation_text text,
  gospel_reference text not null,
  gospel_text text,
  prayer_of_the_faithful text,
  local_note text,
  source text not null check (length(btrim(source)) > 0),
  rights_reference text,
  state text not null default 'draft' check (state in ('draft','in_review','published','superseded','withdrawn')),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  reviewed_by uuid,
  reviewed_at timestamptz,
  published_by uuid,
  published_at timestamptz,
  unique (entry_id,language,revision),
  check (length(btrim(first_reference)) > 0 and length(btrim(psalm_reference)) > 0 and length(btrim(gospel_reference)) > 0),
  check (state <> 'published' or (
    reviewed_by is not null and reviewed_at is not null and
    published_by is not null and published_at is not null and
    published_by <> created_by and length(btrim(coalesce(rights_reference,''))) > 0
  ))
);
create unique index ordo_one_live_edition
  on public.ordo_editions(entry_id,language) where state = 'published';

create table public.ordo_editorial_events (
  id uuid primary key default gen_random_uuid(),
  edition_id uuid not null references public.ordo_editions(id) on delete restrict,
  actor_id uuid not null,
  event_type text not null check (event_type in ('imported','edited','submitted','approved','published','superseded','withdrawn')),
  reason text,
  occurred_at timestamptz not null default now()
);
create index ordo_editorial_events_edition on public.ordo_editorial_events(edition_id,occurred_at);

alter table public.ordo_entries enable row level security;
alter table public.ordo_editions enable row level security;
alter table public.ordo_editorial_events enable row level security;
revoke all on public.ordo_entries,public.ordo_editions,public.ordo_editorial_events from public,anon,authenticated,service_role;

-- Deliberately deny all API roles until the following gates are completed:
-- 1. Integrate with the current main branch's server-verified admin roles.
-- 2. Decide editor/reviewer/publisher authority with COWL. Do not rely on user_metadata.
-- 3. Implement atomic import, revision, approval and audit transactions with trusted actor IDs.
-- 4. Enforce immutability for published revisions and editorial events in write procedures.
-- 5. Add publication-specific grants/RLS, expose only approved public fields,
--    and test as anon, unauthorized authenticated, editor and publisher.
-- 6. Validate authoritative parish scope, alternative Masses, bilingual editions,
--    full-text rights, and coverage before any public rollout.
-- 7. Run security/advisor checks and rollback rehearsal in isolated staging.
commit;
