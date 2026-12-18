-- Review-only DDL. Apply solely on an explicitly authorized disposable target.
-- Register as a normal migration only after controlled review/CLI generation.
begin;
create table public.ordo_feed_entries (
  date date not null check (date between date '2000-01-01' and date '2099-12-31'),
  variant text not null check (variant ~ '^[a-z0-9][a-z0-9_-]{0,63}$'),
  language text not null check (language in ('en','tl')),
  celebration text not null check (char_length(celebration) between 1 and 500 and btrim(celebration) <> ''),
  season text not null check (season in ('Advent','Christmas','Lent','Paschal Triduum','Easter','Ordinary Time')),
  color text not null check (color in ('green','violet','white','red','rose','black','gold')),
  rank text not null check (rank in ('Weekday','Sunday','Optional Memorial','Memorial','Feast','Solemnity','Other')),
  first_reference text not null check (char_length(first_reference) between 1 and 500 and btrim(first_reference) <> ''),
  first_text text not null check (char_length(first_text) <= 25000),
  psalm_reference text not null check (char_length(psalm_reference) between 1 and 500 and btrim(psalm_reference) <> ''),
  psalm_response text not null check (char_length(psalm_response) <= 25000),
  psalm_text text not null check (char_length(psalm_text) <= 25000),
  second_reference text not null check (char_length(second_reference) <= 500),
  second_text text not null check (char_length(second_text) <= 25000),
  acclamation_reference text not null check (char_length(acclamation_reference) <= 500),
  acclamation_text text not null check (char_length(acclamation_text) <= 25000),
  gospel_reference text not null check (char_length(gospel_reference) between 1 and 500 and btrim(gospel_reference) <> ''),
  gospel_text text not null check (char_length(gospel_text) <= 25000),
  prayer_of_the_faithful text not null check (char_length(prayer_of_the_faithful) <= 25000),
  source text not null check (char_length(source) between 1 and 500 and btrim(source) <> ''),
  local_note text not null check (char_length(local_note) <= 25000),
  updated_at timestamptz not null,
  updated_by uuid not null,
  primary key(date,variant,language),
  check (btrim(second_text) = '' or btrim(second_reference) <> '')
);
alter table public.ordo_feed_entries enable row level security;
revoke all on public.ordo_feed_entries from public, anon, authenticated, service_role;
-- Expose only actual public feed content, not uploader identity.
grant select (date,variant,language,celebration,season,color,rank,
  first_reference,first_text,psalm_reference,psalm_response,psalm_text,
  second_reference,second_text,acclamation_reference,acclamation_text,
  gospel_reference,gospel_text,prayer_of_the_faithful,source,local_note)
  on public.ordo_feed_entries to anon, authenticated;
create policy ordo_public_read on public.ordo_feed_entries
  for select to anon, authenticated using (true);
-- No direct authenticated or anonymous mutation policy/grant.
grant select, insert, update on public.ordo_feed_entries to service_role;
commit;
