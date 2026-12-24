-- Compare complete JSON candidate snapshots, not counts alone.
\set ON_ERROR_STOP on
CREATE OR REPLACE FUNCTION pg_temp.v2_candidates_oracle(p jsonb) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'uid',m.uid,
 'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish,'identity_revision',m.identity_revision,
 'match_kind',CASE WHEN registry_private.v2_name_normalize(m.first_name)=registry_private.v2_name_normalize(p->>'first_name')
 AND registry_private.v2_name_normalize(m.last_name)=registry_private.v2_name_normalize(p->>'last_name')
 THEN CASE WHEN registry_private.v2_name_normalize(m.parish)=registry_private.v2_name_normalize(p->>'parish')
 THEN 'exact' ELSE 'cross_parish' END ELSE 'similar' END) ORDER BY m.id),'[]'::jsonb)
 FROM public.members m
 WHERE registry_private.v2_names_similar(m.first_name,p->>'first_name')
 AND registry_private.v2_names_similar(m.last_name,p->>'last_name')
$$;
DO $test$
DECLARE p jsonb; expected jsonb; actual jsonb; item text[]; rows integer:=0; c uuid; subject uuid; old_related uuid[]; new_related uuid[];
 pairs text[][]:=ARRAY[
 ['Mariana','Santos'],['MARIA','DE LA CRUZ'],['Ma.','Dela Cruz'],['María','Reyes'],
 [U&'Mari\0301a','Reyes'],['Nino','Cruz'],['Niño','Cruz'],['Sy','Uy'],['Uy','Sy'],
 ['Mariane','Santos'],['Batch1','Roster'],['Batch2','Roster'],['HardeningA','EvidenceTest'],
 ['Concurrency','Fixture'],['LegacyGovernance','FixtureOnly'],['NoMatchingName','NoMatchingSurname'],
 ['  Mariana  ','Santos'],['Mariana','Santo'],['Gabriela','Gonzales'],['Eduardo','Mercado']];
BEGIN
 FOREACH item SLICE 1 IN ARRAY pairs LOOP
  p:=jsonb_build_object('first_name',item[1],'last_name',item[2],'parish','Synthetic benchmark parish 1');
  expected:=pg_temp.v2_candidates_oracle(p); actual:=registry_private.v2_candidates(p);
  IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Candidate recall/snapshot divergence at test %',rows+1; END IF;
  SELECT id,target_member_id INTO c,subject FROM registry_private.identity_review_cases ORDER BY id LIMIT 1;
  SELECT coalesce(array_agg(q.id ORDER BY q.id),'{}'::uuid[]) INTO old_related FROM registry_private.identity_review_cases q
  WHERE q.id IS DISTINCT FROM c AND q.status IN ('pending','referred') AND ((subject IS NOT NULL AND q.target_member_id=subject)
   OR (registry_private.v2_names_similar(q.incoming_payload->>'first_name',p->>'first_name')
   AND registry_private.v2_names_similar(q.incoming_payload->>'last_name',p->>'last_name')));
  new_related:=registry_private.v2_case_related(p,c,subject);
  IF old_related IS DISTINCT FROM new_related THEN RAISE EXCEPTION 'Related case recall divergence at test %',rows+1; END IF;
  rows:=rows+1;
 END LOOP;
 -- Compare stored identity inputs as well, including actual synthetic member spelling.
 FOR p IN SELECT DISTINCT jsonb_build_object('first_name',first_name,'last_name',last_name,'parish',parish)
 FROM public.members ORDER BY 1 LIMIT 40 LOOP
  IF pg_temp.v2_candidates_oracle(p) IS DISTINCT FROM registry_private.v2_candidates(p)
  THEN RAISE EXCEPTION 'Existing-member candidate divergence'; END IF;
  rows:=rows+1;
 END LOOP;
 RAISE NOTICE 'PASS PERFORMANCE RECALL: % complete candidate snapshots identical to original oracle',rows;
END $test$;
