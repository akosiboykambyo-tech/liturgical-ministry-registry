-- DISPOSABLE DATABASE ONLY; use after docs/sql/ordo-feed-candidate.sql.
-- This transaction is intentionally rolled back, including all test content.
begin;
do $$
begin
  if not (select relrowsecurity from pg_class where oid='public.ordo_feed_entries'::regclass)
     then raise exception 'RLS not enabled'; end if;
  if not has_column_privilege('anon','public.ordo_feed_entries','first_text','SELECT')
     then raise exception 'public field not readable'; end if;
  if has_column_privilege('anon','public.ordo_feed_entries','updated_by','SELECT') or
     has_column_privilege('authenticated','public.ordo_feed_entries','updated_by','SELECT')
     then raise exception 'uploader identity exposed'; end if;
  if has_table_privilege('anon','public.ordo_feed_entries','INSERT,UPDATE,DELETE') or
     has_table_privilege('authenticated','public.ordo_feed_entries','INSERT,UPDATE,DELETE')
     then raise exception 'unexpected direct mutation grant'; end if;
end $$;
set local role service_role;
insert into public.ordo_feed_entries
 (date,variant,language,celebration,season,color,rank,first_reference,first_text,
  psalm_reference,psalm_response,psalm_text,second_reference,second_text,
  acclamation_reference,acclamation_text,gospel_reference,gospel_text,
  prayer_of_the_faithful,source,local_note,updated_at,updated_by)
 values ('2099-12-31','zz_ordo_test','en','Synthetic fixture','Christmas','white','Weekday',
  'Test 1',E'First\nLine','Test 2','Response','Verses','','','','','Test 3','Text','','Internal test','',now(),
  '00000000-0000-4000-8000-000000000001'),
 ('2099-12-31','zz_ordo_test','tl','Synthetic fixture','Christmas','white','Weekday',
  'Test 1','Text','Test 2','Response','Verses','','','','','Test 3','Text','','Internal test','',now(),
  '00000000-0000-4000-8000-000000000001')
 on conflict (date,variant,language) do update set first_text=excluded.first_text;
-- Exercise conflict update without removing the other language.
insert into public.ordo_feed_entries
 (date,variant,language,celebration,season,color,rank,first_reference,first_text,
  psalm_reference,psalm_response,psalm_text,second_reference,second_text,
  acclamation_reference,acclamation_text,gospel_reference,gospel_text,
  prayer_of_the_faithful,source,local_note,updated_at,updated_by)
 values ('2099-12-31','zz_ordo_test','en','Synthetic fixture','Christmas','white','Weekday',
  'Test 1',E'Updated\nLine','Test 2','Response','Verses','','','','','Test 3','Text','','Internal test','',now(),
  '00000000-0000-4000-8000-000000000001')
 on conflict (date,variant,language) do update set first_text=excluded.first_text;
reset role;
set local role anon;
do $$
begin
  if (select count(date) from public.ordo_feed_entries where date='2099-12-31' and variant='zz_ordo_test')<>2
    then raise exception 'variant/language upsert failed'; end if;
  if (select first_text from public.ordo_feed_entries where date='2099-12-31' and variant='zz_ordo_test' and language='en')
      is distinct from E'Updated\nLine' then raise exception 'expected exact text'; end if;
  begin
    update public.ordo_feed_entries set celebration='Unauthorized' where date='2099-12-31' and variant='zz_ordo_test';
    raise exception 'unauthorized write unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform updated_by from public.ordo_feed_entries where date='2099-12-31' and variant='zz_ordo_test';
    raise exception 'private uploader identity unexpectedly readable';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
set local role authenticated;
do $$
begin
  begin
    delete from public.ordo_feed_entries where date='2099-12-31' and variant='zz_ordo_test';
    raise exception 'unauthorized delete unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
rollback;
