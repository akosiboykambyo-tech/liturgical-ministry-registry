-- Runs only through scripts/qa/rc1-v2-investigation-local.sh on a throwaway cluster.
\set ON_ERROR_STOP on
\set VERBOSITY terse
\o /dev/null
CREATE SCHEMA qa;GRANT USAGE ON SCHEMA qa TO authenticated,service_role;
CREATE FUNCTION qa.ok(b boolean,m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF b IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',m; END IF; END $$;
CREATE FUNCTION qa.refuse(q text,want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE m text; BEGIN BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN m:=SQLERRM; END;
 IF m IS NULL OR m !~ want THEN RAISE EXCEPTION 'Expected refusal "%", got "%" for %',want,m,left(q,160); END IF; END $$;
CREATE FUNCTION qa.live() RETURNS text LANGUAGE sql AS $$ SELECT registry_private.v2_release_catalog_fingerprint() $$;
CREATE FUNCTION qa.approve(sha text) RETURNS text LANGUAGE sql AS $$ SELECT registry_private.v2_approve_release_version(qa.live(),repeat('a',64),sha,'synthetic-local-review-only','synthetic-local-recovery','synthetic-local-change') $$;
CREATE FUNCTION qa.versions() RETURNS jsonb LANGUAGE sql AS $$ SELECT public.registry_release_status_v1()->'approved_application_shas' $$;
-- A real registration as the signed-in secretary.
CREATE FUNCTION qa.register(n text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE o jsonb; BEGIN
 PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-000000000001',true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_registration_v2(gen_random_uuid(),jsonb_build_object('first_name',n,'last_name',n||'son','parish','Synthetic Parish B','service_year',2026,'ministries',jsonb_build_array('Mother Butler Guild'),'notes',NULL));
 RESET ROLE; RETURN o->>'status'; END $$;
SELECT repeat('b',40) AS v1,repeat('c',40) AS v2,repeat('d',40) AS v3 \gset

SELECT qa.ok(qa.versions()=jsonb_build_array(:'v1'),'first version approved by activation');
SELECT qa.ok(qa.register('Aldrina')='created','registration works on version 1');
SELECT qa.ok(qa.approve(:'v2')='approved','second version');
SELECT qa.ok(qa.versions()=jsonb_build_array(:'v2',:'v1'),'both versions approved, so a rollback works at once');
SELECT qa.ok(qa.register('Bertoldo')='created','registration never paused');
SELECT qa.refuse(format('SELECT qa.approve(%L)',:'v2'),'already approved');
\o
\echo PASS A: a second deployment is approved without stopping registration
\o /dev/null

SELECT qa.refuse(format('SELECT registry_private.v2_approve_release_version(%s)',a),w) FROM (VALUES
 ('repeat(''0'',64),repeat(''a'',64),repeat(''d'',40),''synthetic-local-review-only'',''synthetic-local-recovery'',''synthetic-local-change''','catalog mismatch'),
 ('NULL,repeat(''a'',64),repeat(''d'',40),''synthetic-local-review-only'',''synthetic-local-recovery'',''synthetic-local-change''','catalog mismatch'),
 ('qa.live(),''x'',repeat(''d'',40),''synthetic-local-review-only'',''synthetic-local-recovery'',''synthetic-local-change''','references required'),
 ('qa.live(),repeat(''a'',64),''main'',''synthetic-local-review-only'',''synthetic-local-recovery'',''synthetic-local-change''','references required'),
 ('qa.live(),repeat(''a'',64),repeat(''d'',40),''a-different-review-reference'',''synthetic-local-recovery'',''synthetic-local-change''','references required'),
 ('qa.live(),repeat(''a'',64),repeat(''d'',40),''synthetic-local-review-only'',''synthetic-local-review-only'',''synthetic-local-change''','references required'),
 ('qa.live(),repeat(''a'',64),repeat(''d'',40),''synthetic-local-review-only'',NULL,''synthetic-local-change''','references required')) x(a,w);
SELECT current_setting('lmr.release_target_fingerprint') AS tgt \gset
SET lmr.release_target_fingerprint='0000000000000000000000000000000000000000000000000000000000000000';
SELECT qa.refuse(format('SELECT qa.approve(%L)',:'v3'),'target mismatch');
SELECT qa.refuse(format('SELECT registry_private.v2_withdraw_release_version(%L,%L)',:'v2','synthetic-withdrawal'),'correct target');
SELECT set_config('lmr.release_target_fingerprint',:'tgt',false);
DO $$ DECLARE r text; q text; m text; BEGIN
 FOREACH r IN ARRAY ARRAY['authenticated','service_role','anon'] LOOP
  FOREACH q IN ARRAY ARRAY['SELECT registry_private.v2_approve_release_version(NULL,NULL,NULL,NULL,NULL,NULL)','SELECT registry_private.v2_withdraw_release_version(NULL,NULL)',
   'SELECT * FROM registry_private.v2_release_history','SELECT nextval(''registry_private.v2_release_history_id_seq'')'] LOOP
   EXECUTE 'SET LOCAL ROLE '||r; m:=NULL;
   BEGIN EXECUTE q; EXCEPTION WHEN insufficient_privilege THEN m:=SQLERRM; END;
   RESET ROLE; IF m IS NULL OR m NOT LIKE 'permission denied%' THEN RAISE EXCEPTION '% reached %',r,q; END IF;
  END LOOP; END LOOP; END $$;
SELECT qa.ok(qa.versions()=jsonb_build_array(:'v2',:'v1'),'refusals approved nothing');
\o
\echo PASS B: wrong database, structure, references or person cannot approve
\o /dev/null

-- An unreviewed structure change still stops registration.
CREATE TABLE registry_private.synthetic_change(id integer);
ALTER TABLE registry_private.synthetic_change ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.synthetic_change FROM PUBLIC,anon,authenticated,service_role;
SELECT qa.refuse('SELECT qa.register(''Corazonita'')','inactive or incompatible');
SELECT qa.ok(NOT (public.registry_release_status_v1()->>'activated')::boolean,'status closed');
SELECT qa.ok(qa.approve(:'v3')='approved','structure and version approved together');
SELECT qa.ok(qa.versions()=jsonb_build_array(:'v3'),'older versions need approval for the new structure');
SELECT qa.ok(qa.register('Corazonita')='created','registration resumes');
SELECT qa.ok(qa.approve(:'v2')='approved','an older version can be re-approved as the rollback');
-- A migration approved inside its own transaction never closes registration.
BEGIN;
CREATE INDEX synthetic_change_idx ON registry_private.synthetic_change(id);
SELECT qa.approve(:'v2'),qa.approve(:'v3');
COMMIT;
SELECT qa.ok(qa.versions()=jsonb_build_array(:'v3',:'v2') AND qa.register('Dalisayan')='created','migration approved in one step');
\o
\echo PASS C: unreviewed database changes stop registration; approved ones do not
\o /dev/null

-- Bad version 3: roll back to 2 (already approved), then withdraw 3.
SELECT qa.ok(registry_private.v2_withdraw_release_version(:'v3','synthetic-withdrawal')='withdrawn','withdraw');
SELECT qa.ok(qa.versions()=jsonb_build_array(:'v2') AND public.registry_release_status_v1()->>'application_sha'=:'v2','previous version is current');
SELECT qa.refuse(format('SELECT registry_private.v2_withdraw_release_version(%L,%L)',:'v3','synthetic-withdrawal'),'not approved now');
SELECT qa.refuse(format('SELECT registry_private.v2_withdraw_release_version(%L,%L)',:'v2','synthetic-withdrawal'),'replacement first');
SELECT qa.ok(qa.register('Estrelita')='created','registration works after the rollback');
SELECT qa.ok((SELECT prosrc LIKE '%server_version_num'')::int/10000%' AND prosrc NOT LIKE '%''version'',current_setting%' FROM pg_proc WHERE proname='v2_release_catalog_fingerprint'),'major version only');
\o
\echo PASS D: rollback and withdrawal work; only the major database version counts
\o /dev/null

-- Finance access and registration are separate after launch.
CREATE FUNCTION qa.staff() RETURNS boolean LANGUAGE sql AS $$ SELECT (public.registry_release_status_v1()->>'all_staff_accounts_match')::boolean $$;
CREATE FUNCTION qa.roster() RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE o jsonb; BEGIN
 PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-000000000001',true); SET LOCAL ROLE authenticated;
 o:=public.staff_access_launch_roster_v1(); RESET ROLE; RETURN o; END $$;
SELECT qa.ok(qa.staff() AND jsonb_array_length(qa.roster()->'users')=3,'all accounts match at first');
BEGIN;UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id='a0000000-0000-0000-0000-000000000002';
SELECT qa.ok(NOT qa.staff() AND qa.register('Gregoriana')='created','banned finance account');
SELECT qa.refuse('SELECT qa.roster()','grant mismatch');ROLLBACK;
BEGIN;UPDATE public.fs_staff_grants SET revoked_at=now(),revoked_by='a0000000-0000-0000-0000-000000000001' WHERE user_id='a0000000-0000-0000-0000-000000000003';
SELECT qa.ok(NOT qa.staff() AND qa.register('Hermogena')='created','ended finance access');ROLLBACK;
SELECT qa.ok(qa.staff(),'restored');
-- Registry accounts still matter.
BEGIN;UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id='a0000000-0000-0000-0000-000000000001';
SELECT qa.refuse('SELECT qa.register(''Isidorina'')','inactive or incompatible');ROLLBACK;
BEGIN;INSERT INTO registry_private.registration_administrators(user_id,active) VALUES('a0000000-0000-0000-0000-000000000005',true);
SELECT qa.refuse('SELECT qa.register(''Isidorina'')','inactive or incompatible');ROLLBACK;
BEGIN;INSERT INTO registry_private.identity_reviewer_grants(user_id,granted_by) VALUES('a0000000-0000-0000-0000-000000000005','a0000000-0000-0000-0000-000000000001');
SELECT qa.refuse('SELECT qa.register(''Isidorina'')','inactive or incompatible');ROLLBACK;
-- The backup can carry on if the secretary leaves; nobody is left if neither is active.
BEGIN;SELECT registry_private.v2_set_backup_administrator('a0000000-0000-0000-0000-000000000004','appointed','Synthetic approval letter');
UPDATE registry_private.registration_administrators SET active=false,revoked_at=now() WHERE user_id='a0000000-0000-0000-0000-000000000001';
SELECT qa.ok(registry_private.v2_release_ready(),'backup carries on');
SELECT qa.refuse('SELECT qa.register(''Isidorina'')','Registry access required');
SELECT registry_private.v2_set_backup_administrator('a0000000-0000-0000-0000-000000000004','ended','Synthetic approval letter');
SELECT qa.ok(NOT registry_private.v2_release_ready(),'nobody approved is left');ROLLBACK;
\o
\echo PASS E: finance accounts cannot stop registration; Registry accounts still can
\o /dev/null

SELECT qa.ok((SELECT string_agg(action,',' ORDER BY id)='activated,version_approved,version_approved,version_approved,version_approved,version_approved,version_withdrawn' FROM registry_private.v2_release_history),'complete history');
SELECT qa.refuse('UPDATE registry_private.v2_release_history SET change_reference=''changed''','cannot be destroyed');
SELECT qa.refuse('DELETE FROM registry_private.v2_release_history','cannot be destroyed');
SELECT qa.refuse('TRUNCATE registry_private.v2_release_history','cannot be destroyed');
SELECT qa.ok(registry_private.v2_freeze_release('synthetic-emergency-freeze')='frozen','freeze');
SELECT qa.ok(qa.versions()='[]','no version is approved while frozen');
SELECT qa.refuse(format('SELECT qa.approve(%L)',:'v3'),'stays frozen');
SELECT qa.refuse('SELECT qa.register(''Florantino'')','inactive or incompatible');
SELECT qa.ok((SELECT action='frozen' FROM registry_private.v2_release_history ORDER BY id DESC LIMIT 1),'freeze recorded');
\o
\echo PASS F: history is permanent; the emergency freeze still cannot be bypassed
