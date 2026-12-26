-- Runs only through scripts/qa/rc1-v2-investigation-local.sh, after the complete
-- candidate is applied and activated: one secretary, no appointed reviewer.
\set ON_ERROR_STOP on
\set VERBOSITY terse
\o /dev/null
CREATE SCHEMA qa;GRANT USAGE ON SCHEMA qa TO authenticated;
CREATE TABLE qa.kv(k text PRIMARY KEY,v text);GRANT ALL ON qa.kv TO authenticated;
CREATE FUNCTION qa.day(n integer DEFAULT 0) RETURNS text LANGUAGE sql AS $$ SELECT ((now() AT TIME ZONE 'Asia/Manila')::date+n)::text $$;
CREATE FUNCTION qa.person(f text,l text,p text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('first_name',f,'last_name',l,'parish',p,'service_year',2026,'ministries',jsonb_build_array('Mother Butler Guild'),'notes',NULL) $$;
CREATE FUNCTION qa.login(n integer) RETURNS void LANGUAGE sql AS $$
 SELECT set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000000'||n,false) $$;
-- A complete record built only from what the case screen receives.
CREATE FUNCTION qa.full(c uuid) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object(
 'parish_contacts',(SELECT jsonb_agg(jsonb_build_object('parish',p,'contact','Synthetic parish secretary','contacted_on',qa.day())) FROM jsonb_array_elements_text(g->'required_parishes') p),
 'compared_member_ids',(SELECT coalesce(jsonb_agg(x->'member_id'),'[]') FROM jsonb_array_elements(g->'candidates') x),
 'identity_proof','baptismal_record_seen','identity_confirmed_on',qa.day(),'priest_name','Synthetic Priest','priest_recommended_on',qa.day(),
 'approval_reference','SYN-CASE-001','approved_on',qa.day()) FROM (SELECT public.registry_get_identity_review_v2(c) g) q $$;
CREATE FUNCTION qa.decide(c uuid,d text,i jsonb DEFAULT NULL,t uuid DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.registry_decide_identity_case_v2(gen_random_uuid(),c,(public.registry_get_identity_review_v2(c)->>'version')::int,d,t,'Synthetic documented reason',i) $$;
CREATE FUNCTION qa.refuse(q text,want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE m text; BEGIN
 BEGIN EXECUTE q; EXCEPTION WHEN OTHERS THEN m:=SQLERRM; END;
 IF m IS NULL OR m !~ want THEN RAISE EXCEPTION 'Expected refusal "%", got "%" for %',want,m,left(q,200); END IF; END $$;
CREATE FUNCTION qa.ok(b boolean,m text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF b IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %',m; END IF; END $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA qa TO authenticated;
SELECT qa.ok(NOT EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants),'no reviewer exists');

SELECT qa.login(1);SET ROLE authenticated;
INSERT INTO qa.kv SELECT 'c1',public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Marisol','Santoverde','Synthetic Parish B'))->>'case_id';
SELECT v AS c1 FROM qa.kv WHERE k='c1' \gset
SELECT qa.ok(public.registry_get_identity_review_v2(:'c1')->'required_parishes'='["Synthetic Parish A","Synthetic Parish B"]','both parishes are required');

-- 1. Every missing or invalid item refuses the decision.
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,NULL)',:'c1','different_person'),'Complete investigation');
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.full(%L)-%L)',:'c1','different_person',:'c1',k),w) FROM (VALUES
 ('parish_contacts','Parish contacts required'),('compared_member_ids','Compare every'),('identity_proof','matching name is not proof'),
 ('identity_confirmed_on','date required'),('priest_name','Priest recommendation'),('priest_recommended_on','date required'),
 ('approval_reference','approval reference'),('approved_on','date required')) x(k,w);
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.full(%L)||%L::jsonb)',:'c1','different_person',:'c1',j::text),w) FROM (VALUES
 (jsonb_build_object('parish_contacts',jsonb_build_array(jsonb_build_object('parish','Synthetic Parish A','contact','Only one','contacted_on',qa.day()))),'Contact every parish'),
 (jsonb_build_object('parish_contacts',jsonb_build_array(jsonb_build_object('parish','Synthetic Parish A','contact','x','contacted_on',qa.day()))),'who was contacted'),
 (jsonb_build_object('identity_proof','same_name'),'matching name is not proof'),
 (jsonb_build_object('approved_on',qa.day(1)),'future'),
 (jsonb_build_object('approved_on',qa.day(-1),'identity_confirmed_on',qa.day(-2),'priest_recommended_on',qa.day(-2)),'not an earlier approval'),
 (jsonb_build_object('identity_confirmed_on',qa.day(-400)),'one year'),
 (jsonb_build_object('identity_confirmed_on','2026-02-31'),'invalid'),
 (jsonb_build_object('compared_member_ids','[]'::jsonb),'Compare every'),
 (jsonb_build_object('unexpected','value'),'Complete investigation')) x(j,w);
SELECT qa.refuse(format('SELECT public.registry_decide_identity_case_v2(gen_random_uuid(),%L,1,%L,NULL,%L,qa.full(%L))',:'c1','different_person','short',:'c1'),'Invalid case decision');
SELECT qa.ok((SELECT count(*) FROM public.members WHERE first_name='Marisol')=1,'refusals created nobody');
\o
\echo PASS 1: each missing or invalid step refuses the decision
\o /dev/null

-- 2. The submitter can finish: a different person gets a separate Registry ID.
SELECT qa.ok(qa.decide(:'c1','hold')->>'status'='held','hold');
SELECT gen_random_uuid() AS rq,(public.registry_get_identity_review_v2(:'c1')->>'version') AS ver,qa.full(:'c1') AS inv \gset
INSERT INTO qa.kv SELECT 'r1',public.registry_decide_identity_case_v2(:'rq',:'c1',:ver,'different_person',NULL,'Synthetic documented reason',:'inv')::text;
SELECT qa.ok((SELECT v::jsonb->>'status'='resolved' AND v::jsonb->>'uid' LIKE 'LMD-%' FROM qa.kv WHERE k='r1'),'resolved with an ID');
SELECT qa.ok((SELECT count(DISTINCT uid)=2 FROM public.members WHERE first_name='Marisol'),'two people, two IDs');
SELECT qa.ok(public.registry_decide_identity_case_v2(:'rq',:'c1',:ver,'different_person',NULL,'Synthetic documented reason',:'inv')=(SELECT v::jsonb FROM qa.kv WHERE k='r1'),'identical retry is safe');
SELECT qa.ok((SELECT count(*)=2 FROM public.members WHERE first_name='Marisol'),'retry created nobody');
SELECT qa.refuse(format('SELECT qa.decide(%L,%L)',:'c1','discard'),'already closed');
\o
\echo PASS 2: submitter decides after every step; separate Registry IDs
\o /dev/null

-- 3. Same person: same ID, no second record. Another parish must be a transfer.
INSERT INTO qa.kv SELECT 'c2',public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Benigno','Halimbawa','Synthetic Parish A')||'{"ministries":["Ministry of Greeters and Collectors"]}')->>'case_id';
SELECT v AS c2 FROM qa.kv WHERE k='c2' \gset
SELECT qa.ok(qa.decide(:'c2','same_person',qa.full(:'c2'),'b0000000-0000-0000-0000-000000000002')->>'status'='resolved','same person');
SELECT qa.ok((SELECT count(*)=1 FROM public.members WHERE first_name='Benigno'),'one record');
SELECT qa.ok((SELECT count(*)=2 FROM public.member_ministries WHERE member_id='b0000000-0000-0000-0000-000000000002'),'ministry added');
INSERT INTO qa.kv SELECT 'c3',public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Benigno','Halimbawa','Synthetic Parish C'))->>'case_id';
SELECT v AS c3 FROM qa.kv WHERE k='c3' \gset
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.full(%L),%L)',:'c3','same_person',:'c3','b0000000-0000-0000-0000-000000000002'),'recorded as a transfer');
SELECT qa.ok(qa.decide(:'c3','refer_transfer')->>'status'='referred','refer');
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.full(%L))',:'c3','different_person',:'c3'),'Transfer decision required');
SELECT qa.ok(qa.decide(:'c3','hold')->>'status'='held' AND public.registry_get_identity_review_v2(:'c3')->>'status'='pending','mistaken referral returns to queue');
\o
\echo PASS 3: same person keeps one ID; other parish is not merged
\o /dev/null

-- 4. A name correction on an existing record, and a new match that appears late.
INSERT INTO qa.kv SELECT 'c4',public.registry_submit_identity_change_v2(gen_random_uuid(),'b0000000-0000-0000-0000-000000000002','{"first_name":"Benigna","last_name":"Halimbawa","parish":"Synthetic Parish A"}',public.registry_get_identity_subject_v2('b0000000-0000-0000-0000-000000000002'))->>'case_id';
SELECT v AS c4 FROM qa.kv WHERE k='c4' \gset
-- Case 3 is still open for a similar name, so its parish must be contacted too.
SELECT qa.ok(public.registry_get_identity_review_v2(:'c4')->'required_parishes' ? 'Synthetic Parish C','open similar case adds its parish');
SELECT qa.ok(qa.decide(:'c4','approve_identity_change',qa.full(:'c4'))->>'status'='resolved','correction approved');
SELECT qa.ok((SELECT first_name='Benigna' AND identity_revision=2 FROM public.members WHERE id='b0000000-0000-0000-0000-000000000002'),'name corrected once');
SELECT qa.ok(qa.decide(:'c3','different_person',qa.full(:'c3'))->>'status'='stale','changed match sends the case back');
SELECT qa.ok(qa.decide(:'c3','different_person',qa.full(:'c3'))->>'status'='resolved','then a fresh record is accepted');
\o
\echo PASS 4: corrections work; a changed match forces a fresh check
\o /dev/null

-- 5. Entry mistakes, the monthly list and permanent history.
INSERT INTO qa.kv SELECT 'c5',public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Marisol','Santoverde','Synthetic Parish D'))->>'case_id';
SELECT v AS c5 FROM qa.kv WHERE k='c5' \gset
SELECT qa.ok(qa.decide(:'c5','discard')->>'status'='discarded','discard');
SELECT qa.ok(jsonb_array_length(public.registry_list_decided_cases_v2(qa.day()::date))=5,'monthly list has all five');
SELECT qa.ok((SELECT count(*)=4 FROM jsonb_array_elements(public.registry_list_decided_cases_v2(qa.day()::date)) x WHERE (x->>'decided_own_submission')::boolean AND x->>'approval_reference'='SYN-CASE-001' AND x->>'reason' IS NOT NULL),'self-decided cases are marked');
SELECT qa.ok(jsonb_array_length(public.registry_get_identity_review_v2(:'c3')->'history')>=5,'history visible');
SELECT qa.refuse('SELECT * FROM registry_private.v2_case_investigations','permission denied');
SELECT qa.refuse('UPDATE public.members SET first_name=''X''','permission denied');
RESET ROLE;
SELECT qa.refuse('UPDATE registry_private.v2_case_investigations SET approval_reference=''changed''','cannot be destroyed');
SELECT qa.refuse('DELETE FROM registry_private.v2_case_investigations','cannot be destroyed');
SELECT qa.refuse('TRUNCATE registry_private.v2_case_investigations','cannot be destroyed');
SELECT qa.refuse('DELETE FROM registry_private.identity_review_events','append-only');
SELECT qa.ok((SELECT count(*)=0 FROM registry_private.identity_write_permits),'no leftover write permits');
\o
\echo PASS 5: monthly list is complete; history cannot be changed or erased
\o /dev/null

-- 6. Nobody else can decide.
SET ROLE authenticated;
SELECT qa.login(1);
INSERT INTO qa.kv SELECT 'c6',public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Marisol','Santoverde','Synthetic Parish E'))->>'case_id';
SELECT v AS c6 FROM qa.kv WHERE k='c6' \gset
SELECT qa.full(:'c6')::text AS inv6 \gset
SELECT qa.login(n),qa.refuse(format('SELECT public.registry_decide_identity_case_v2(gen_random_uuid(),%L,1,%L,NULL,%L,%L::jsonb)',:'c6','different_person','Synthetic documented reason',:'inv6'),'Registry access required'),
 qa.refuse(format('SELECT public.registry_get_identity_review_v2(%L)',:'c6'),'Registry access required'),
 qa.refuse('SELECT public.registry_list_decided_cases_v2(current_date)','Registry access required') FROM generate_series(2,5) n;
RESET ROLE;SET ROLE anon;
DO $$ BEGIN BEGIN PERFORM public.registry_list_decided_cases_v2(current_date); EXCEPTION WHEN insufficient_privilege THEN RETURN; END; RAISE EXCEPTION 'anon allowed'; END $$;
RESET ROLE;
\o
\echo PASS 6: finance, ordinary and signed-out users are refused
\o /dev/null

-- 7. Backup administrator: only an approved one keeps registration running.
SELECT qa.ok(registry_private.v2_release_ready(),'ready before');
SELECT qa.refuse('SELECT registry_private.v2_set_backup_administrator(''a0000000-0000-0000-0000-000000000002'',''appointed'',''Synthetic approval letter'')','separate, confirmed');
SELECT qa.refuse('SELECT registry_private.v2_set_backup_administrator(''a0000000-0000-0000-0000-000000000004'',''appointed'',''short'')','approval reference');
SELECT registry_private.v2_set_backup_administrator('a0000000-0000-0000-0000-000000000004','appointed','Synthetic approval letter');
SELECT qa.ok(registry_private.v2_release_ready(),'still ready with backup');
SET ROLE authenticated;SELECT qa.login(1);
SELECT qa.ok(jsonb_array_length(public.staff_access_launch_roster_v1()->'users')=3,'roster still opens');
SELECT qa.login(4);
SELECT qa.ok(qa.decide(:'c6','different_person',qa.full(:'c6'))->>'status'='resolved','backup finishes the secretary''s case');
SELECT qa.ok(public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Teodora','Kakaiba','Synthetic Parish B'))->>'status'='created','backup registers');
SELECT qa.refuse('SELECT registry_private.v2_set_backup_administrator(auth.uid(),''ended'',''Synthetic approval letter'')','permission denied');
RESET ROLE;
SELECT qa.ok((SELECT NOT decided_own_submission FROM registry_private.v2_case_investigations WHERE case_id=:'c6'),'second-person decision recorded');
SELECT registry_private.v2_set_backup_administrator('a0000000-0000-0000-0000-000000000004','ended','Synthetic approval letter');
SELECT qa.ok(registry_private.v2_release_ready(),'ready after backup ends');
SET ROLE authenticated;
SELECT qa.refuse('SELECT public.registry_list_identity_reviews_v2()','Registry access required');
RESET ROLE;
INSERT INTO registry_private.registration_administrators(user_id,active) VALUES('a0000000-0000-0000-0000-000000000005',true);
SELECT qa.ok(NOT registry_private.v2_release_ready(),'an unapproved administrator still stops the release');
\o
\echo PASS 7: approved backup works; an unapproved administrator is still blocked
\o /dev/null

-- 8. Transfers. Restore launch rules first.
UPDATE registry_private.registration_administrators SET active=false,revoked_at=now() WHERE user_id='a0000000-0000-0000-0000-000000000005';
SELECT qa.ok(registry_private.v2_release_ready(),'ready again');
SELECT id AS mem,uid AS muid FROM public.members WHERE first_name='Teodora' \gset
INSERT INTO public.member_ministries(member_id,ministry,status,start_date,expiration_date) VALUES(:'mem','Ministry of Altar Servers','New',qa.day()::date,(qa.day()::date+interval '1 year')::date);
CREATE FUNCTION qa.move(c uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT qa.full(c)||jsonb_build_object('transferred_on',qa.day(-30)) $$;
GRANT EXECUTE ON FUNCTION qa.move(uuid) TO authenticated;
SET ROLE authenticated;SELECT qa.login(1);
INSERT INTO qa.kv SELECT 't1',public.registry_submit_identity_change_v2(gen_random_uuid(),:'mem','{"first_name":"Teodora","last_name":"Kakaiba","parish":"Synthetic Parish F"}',public.registry_get_identity_subject_v2(:'mem'))->>'case_id';
SELECT v AS t1 FROM qa.kv WHERE k='t1' \gset
SELECT qa.ok(public.registry_get_identity_review_v2(:'t1')->'required_parishes'='["Synthetic Parish B","Synthetic Parish F"]','old and new parish are required');
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,%s)',:'t1','approve_transfer',x),w) FROM (VALUES
 ('NULL','Valid transfer date'),(format('qa.full(%L)',:'t1'),'Valid transfer date'),
 (format('qa.move(%L)||%L::jsonb',:'t1',jsonb_build_object('transferred_on',qa.day(1))),'Valid transfer date'),
 (format('qa.move(%L)||%L::jsonb',:'t1','{"transferred_on":"2026-02-31"}'),'Valid transfer date'),
 (format('qa.move(%L)-%L',:'t1','approval_reference'),'approval reference'),
 (format('qa.move(%L)-%L',:'t1','priest_name'),'Priest recommendation')) v(x,w);
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.move(%L),%L)',:'t1','approve_transfer',:'t1',:'mem'),'Select the existing member');
SELECT qa.ok((SELECT parish='Synthetic Parish B' FROM public.members WHERE id=:'mem'),'refusals moved nobody');
SELECT qa.ok(qa.decide(:'t1','approve_transfer',qa.move(:'t1'))->>'uid'=:'muid','transfer keeps the ID');
SELECT qa.ok((SELECT parish='Synthetic Parish F' AND uid=:'muid' AND identity_revision=2 FROM public.members WHERE id=:'mem'),'main parish changed once');
SELECT qa.ok((SELECT count(*)=2 AND bool_or(status='New' AND expiration_date>current_date) FROM public.member_ministries WHERE member_id=:'mem'),'ministries and validity kept');
SELECT qa.ok((SELECT h->0->>'from_parish'='Synthetic Parish B' AND h->0->>'to_parish'='Synthetic Parish F' AND h->0->>'transferred_on'=qa.day(-30) AND h->0->>'approval_reference'='SYN-CASE-001' FROM public.registry_get_parish_history_v2(:'mem') h),'parish history');
\o
\echo PASS 8: transfer keeps the ID, ministries and validity, and records both parishes
\o /dev/null

-- 9. The member registers again at a new parish, with a slightly different name.
INSERT INTO qa.kv SELECT 't2',public.registry_submit_registration_v2(gen_random_uuid(),qa.person('Teodorra','Kakaiba','Synthetic Parish G')||'{"ministries":["Ministry of Lectors and Commentators"]}')->>'case_id';
SELECT v AS t2 FROM qa.kv WHERE k='t2' \gset
SELECT count(*) AS n FROM public.members \gset
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.move(%L))',:'t2','approve_transfer',:'t2'),'Select the existing member');
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.move(%L),%L)',:'t2','approve_transfer',:'t2','b0000000-0000-0000-0000-000000000001'),'current candidate');
SELECT qa.ok(qa.decide(:'t2','refer_transfer')->>'status'='referred','waiting for confirmation');
SELECT qa.ok(qa.decide(:'t2','approve_transfer',qa.move(:'t2'),:'mem')->>'uid'=:'muid','referred registration completes');
SELECT qa.ok((SELECT count(*)=:n FROM public.members),'no second record');
SELECT qa.ok((SELECT parish='Synthetic Parish G' AND first_name='Teodora' FROM public.members WHERE id=:'mem'),'moved, not renamed');
SELECT qa.ok((SELECT status='Pending Verification' FROM public.member_ministries WHERE member_id=:'mem' AND ministry='Ministry of Lectors and Commentators'),'new ministry still needs verification');
SELECT qa.ok(jsonb_array_length(public.registry_get_parish_history_v2(:'mem'))=2,'both moves kept');
\o
\echo PASS 9: registering at the new parish completes as a transfer, with no second record
\o /dev/null

-- 10. A parish typed wrongly is a correction, not a transfer.
INSERT INTO qa.kv SELECT 't3',public.registry_submit_identity_change_v2(gen_random_uuid(),:'mem','{"first_name":"Teodora","last_name":"Kakaiba","parish":"Synthetic Parish  g"}',public.registry_get_identity_subject_v2(:'mem'))->>'case_id';
SELECT v AS t3 FROM qa.kv WHERE k='t3' \gset
SELECT qa.refuse(format('SELECT qa.decide(%L,%L,qa.move(%L))',:'t3','approve_transfer',:'t3'),'different parish');
SELECT qa.ok(qa.decide(:'t3','approve_identity_change',qa.full(:'t3'))->>'status'='resolved','spelling corrected');
SELECT qa.ok((SELECT h->2->>'kind'='correction' AND h->2->'transferred_on'='null'::jsonb FROM public.registry_get_parish_history_v2(:'mem') h),'recorded as a correction');
SELECT qa.ok((SELECT count(*)=2 FROM jsonb_array_elements(public.registry_list_decided_cases_v2(qa.day()::date)) x WHERE x->>'decision'='approve_transfer' AND x->>'from_parish' IS NOT NULL),'monthly list shows transfers');
SELECT qa.login(2);SELECT qa.refuse(format('SELECT public.registry_get_parish_history_v2(%L)',:'mem'),'Registry access required');
RESET ROLE;
SELECT qa.refuse('UPDATE registry_private.v2_parish_history SET to_parish=''X''','cannot be destroyed');
SELECT qa.refuse('DELETE FROM registry_private.v2_parish_history','cannot be destroyed');
-- Even a trusted database path cannot move someone without the documented decision.
SELECT qa.login(1);
SELECT qa.refuse(format('UPDATE public.members SET parish=''Synthetic Parish Z'' WHERE id=%L',:'mem'),'documented decision');
SELECT qa.ok((SELECT count(*)=0 FROM registry_private.identity_write_permits),'no leftover write permits');
\o
\echo PASS 10: entry mistakes are corrections; history is permanent; no undocumented move
