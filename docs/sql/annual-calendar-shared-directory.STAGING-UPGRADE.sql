-- STAGING ONLY: preserve referenced UUIDs; no changes to existing events, grants, or Finance tables.
do $guard$ begin
 if to_regclass('public.registry_parishes') is not null or to_regclass('public.registry_ministries') is not null then raise exception 'Registry directory already exists';end if;
 if (select count(*) from pg_constraint where contype='f' and conrelid in ('public.calendar_events'::regclass,'public.calendar_event_ministries'::regclass,'public.calendar_event_parishes'::regclass) and confrelid in ('public.fs_parishes'::regclass,'public.fs_ministries'::regclass))<>4 then raise exception 'Unexpected foreign-key layout';end if;
end $guard$;
create table public.registry_parishes(id uuid primary key default gen_random_uuid(),canonical_name text not null unique check(length(btrim(canonical_name)) between 3 and 200),active boolean not null default true,created_at timestamptz not null default now());
alter table public.registry_parishes enable row level security;
revoke all on public.registry_parishes from public,anon,authenticated,service_role;
with canonical(canonical_name) as (values  ('San Lorenzo & Companion Martyrs Parish'),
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
 ('Hearts of Jesus and Mary Parish'))
insert into public.registry_parishes(id,canonical_name,active,created_at)
select f.id,f.canonical_name,f.active,f.created_at from public.fs_parishes f where f.canonical_name in (select canonical_name from canonical) or (exists(select 1 from public.calendar_events e where e.organizer_parish_id=f.id) or exists(select 1 from public.calendar_event_parishes p where p.parish_id=f.id));
insert into public.registry_parishes(canonical_name) values  ('San Lorenzo & Companion Martyrs Parish'),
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
 ('Hearts of Jesus and Mary Parish') on conflict(canonical_name) do nothing;
create table public.registry_ministries(id uuid primary key default gen_random_uuid(),canonical_name text not null unique check(length(btrim(canonical_name)) between 3 and 200),active boolean not null default true,created_at timestamptz not null default now());
alter table public.registry_ministries enable row level security;
revoke all on public.registry_ministries from public,anon,authenticated,service_role;
with canonical(canonical_name) as (values  ('Mother Butler Guild'),
 ('Ministry of Greeters and Collectors'),
 ('Extraordinary Ministers of Holy Communion'),
 ('Ministry of Lectors and Commentators'),
 ('Ministry of Liturgical Music'),
 ('Ministry of Altar Servers'))
insert into public.registry_ministries(id,canonical_name,active,created_at)
select f.id,f.canonical_name,f.active,f.created_at from public.fs_ministries f where f.canonical_name in (select canonical_name from canonical) or (exists(select 1 from public.calendar_events e where e.organizer_ministry_id=f.id) or exists(select 1 from public.calendar_event_ministries m where m.ministry_id=f.id));
insert into public.registry_ministries(canonical_name) values  ('Mother Butler Guild'),
 ('Ministry of Greeters and Collectors'),
 ('Extraordinary Ministers of Holy Communion'),
 ('Ministry of Lectors and Commentators'),
 ('Ministry of Liturgical Music'),
 ('Ministry of Altar Servers') on conflict(canonical_name) do nothing;
alter table public.calendar_events drop constraint calendar_events_organizer_ministry_id_fkey, add constraint calendar_events_organizer_ministry_id_fkey foreign key(organizer_ministry_id) references public.registry_ministries(id) on delete restrict;
alter table public.calendar_events drop constraint calendar_events_organizer_parish_id_fkey, add constraint calendar_events_organizer_parish_id_fkey foreign key(organizer_parish_id) references public.registry_parishes(id) on delete restrict;
alter table public.calendar_event_ministries drop constraint calendar_event_ministries_ministry_id_fkey, add constraint calendar_event_ministries_ministry_id_fkey foreign key(ministry_id) references public.registry_ministries(id) on delete restrict;
alter table public.calendar_event_parishes drop constraint calendar_event_parishes_parish_id_fkey, add constraint calendar_event_parishes_parish_id_fkey foreign key(parish_id) references public.registry_parishes(id) on delete restrict;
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


