-- Synthetic disposable benchmark; no production records and no SLA claim.
-- Repeated common-name combinations deliberately exercise collision review.
\set ON_ERROR_STOP on
SET statement_timeout='180s';
SET plpgsql.check_asserts=on;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' THEN RAISE EXCEPTION 'Disposable benchmark required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2') THEN
  RAISE EXCEPTION 'Synthetic marker required'; END IF;
END $$;
CREATE FUNCTION pg_temp.seed_registry(target integer) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n integer; gnames text[]:=ARRAY['Mariana','Angelica','Gabriela','Isabella','Catalina','Beatriz','Patricia','Daniela','Adriana','Camila','Rafael','Miguel','Gabriel','Antonio','Roberto','Ricardo','Fernando','Eduardo','Manuel','Alberto'];
 snames text[]:=ARRAY['Santos','Reyes','Cruz','Garcia','Ramos','Torres','Rivera','Flores','Gonzales','Lopez','Aquino','Castillo','Villanueva','Mendoza','Romero','Navarro','Bautista','Valdez','Salazar','Mercado'];
BEGIN
 SELECT target-count(*) INTO n FROM public.members;
 IF n<0 OR target NOT IN (1001,10001) THEN RAISE EXCEPTION 'Unexpected fixture scale'; END IF;
 -- Only seed this disposable fixture; the production UID and audit triggers stay on.
 -- The guard is disabled only within this transaction and restored before API tests.
 ALTER TABLE public.members DISABLE TRIGGER zz_v2_identity_guard;
 WITH seeded AS (
  INSERT INTO public.members(first_name,last_name,parish,ministries,service_year,uid,status)
  SELECT gnames[1+((g-1)%20)],snames[1+(((g-1)/20)%20)],'Synthetic benchmark parish '||(1+g%40),
    ARRAY['Mother Butler Guild'],2026,'PENDING','Pending Verification'
  FROM generate_series(1,n) g RETURNING id
 )
 INSERT INTO public.member_ministries(member_id,ministry,status)
 SELECT id,'Mother Butler Guild','Pending Verification' FROM seeded;
 ALTER TABLE public.members ENABLE TRIGGER zz_v2_identity_guard;
 ASSERT (SELECT count(*) FROM public.members)=target;
END $$;
CREATE FUNCTION pg_temp.measure_registry(target integer, h text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE started timestamptz; single_ms numeric; chunk_ms numeric; result jsonb; rows jsonb; prior bigint; queued bigint;
 a uuid:='10000000-0000-0000-0000-000000000001';
 p jsonb:='{"first_name":"Mariana","last_name":"Santos","parish":"Synthetic benchmark parish 1","service_year":2026,"ministries":["Mother Butler Guild"]}';
 names text[]:=ARRAY['Mariana','Angelica','Gabriela','Isabella','Catalina','Beatriz','Patricia','Daniela','Adriana','Camila','Rafael','Miguel','Gabriel','Antonio','Roberto','Ricardo','Fernando','Eduardo','Manuel','Alberto'];
 snames text[]:=ARRAY['Santos','Reyes','Cruz','Garcia','Ramos','Torres','Rivera','Flores','Gonzales','Lopez','Aquino','Castillo','Villanueva','Mendoza','Romero','Navarro','Bautista','Valdez','Salazar','Mercado'];
BEGIN
 SELECT count(*) INTO prior FROM public.members;
 ASSERT prior=target;
 ASSERT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.members'::regclass AND tgname='zz_v2_identity_guard' AND tgenabled='O');
 SELECT jsonb_agg(jsonb_build_object('row_number',g,'data',jsonb_build_object(
  'first_name',names[1+((g-1)%20)],'last_name',snames[1+(((g-1)/20)%20)],
  'parish','Synthetic benchmark incoming','service_year',2026,'ministries',jsonb_build_array('Mother Butler Guild'))) ORDER BY g)
 INTO rows FROM generate_series(1,100) g;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 started:=clock_timestamp();
 result:=public.registry_submit_registration_v2(gen_random_uuid(),p);
 single_ms:=round(extract(epoch from clock_timestamp()-started)*1000,2);
 ASSERT result->>'status'='review_required';
 started:=clock_timestamp();
 result:=public.registry_submit_batch_v2(gen_random_uuid(),h,'benchmark-'||target||'.csv',100,rows);
 chunk_ms:=round(extract(epoch from clock_timestamp()-started)*1000,2);
 RESET ROLE;
 ASSERT result->'summary'->>'status'='completed';
 ASSERT (result->'summary'->>'review_required')::integer=100;
 ASSERT (result->'summary'->>'created')::integer=0;
 ASSERT (SELECT count(*) FROM public.members)=prior;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 RAISE NOTICE 'BENCHMARK: members=% single_collision_ms=% chunk_100_collision_ms=%',target,single_ms,chunk_ms;
END $$;
SELECT pg_temp.seed_registry(1001);
ANALYZE public.members;
SELECT pg_temp.measure_registry(1001,repeat('e',64));
SELECT pg_temp.seed_registry(10001);
ANALYZE public.members;
SELECT pg_temp.measure_registry(10001,repeat('f',64));
\echo 'PASS BENCHMARK: 1,001 and 10,001 member collision-heavy workload; all 100-row chunks preserved independent cases'
