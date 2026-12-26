-- Append diverse synthetic records to the preceding 10,001-member benchmark.
\set ON_ERROR_STOP on
DO $seed$
DECLARE n integer;
 g1 text[]:=ARRAY['Maria','Ana','Jose','Juan','Rafael','Gabriel','Miguel','Paolo','Daniel','Marco','Angelica','Beatriz','Camila','Catalina','Isabel','Cecilia','Teresa','Sofia','Luisa','Elena','Rosa','Clara','Adriana','Patricia','Andrea','Lucia','Esteban','Manuel','Alberto','Ricardo'];
 g2 text[]:=ARRAY['Grace','Luz','Carmen','Elise','Victoria','Renee','Nicole','Mariel','Cristina','Angela','Ysabel','Rose','Francis','Antonio','Andres','Luis','Javier','Carlos','Enrique','Ramon','Felipe','Martin','Rene','Dante','Benjamin','Emmanuel','Gabrielle','Monica','Pilar','Diana'];
 l1 text[]:=ARRAY['Santos','Reyes','Cruz','Garcia','Ramos','Torres','Rivera','Flores','Gonzales','Lopez','Aquino','Castillo','Villanueva','Mendoza','Romero','Navarro','Bautista','Valdez','Salazar','Mercado','De la Cruz','Dela Cruz','Niño','Suarez','Santiago'];
 l2 text[]:=ARRAY['Abad','Aguilar','Alvarez','Bernardo','Cabrera','Castro','David','Domingo','Espino','Fernandez','Herrera','Jimenez','Lorenzo','Martinez','Morales','Ocampo','Pascual','Perez','Rojas','Soriano'];
BEGIN
 IF current_database()<>'lmr_v2_disposable' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2') THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 SELECT 25000-count(*) INTO n FROM public.members;
 IF n NOT BETWEEN 14000 AND 15000 THEN RAISE EXCEPTION 'Unexpected baseline %',n; END IF;
 ALTER TABLE public.members DISABLE TRIGGER zz_v2_identity_guard;
 WITH seeded AS (
 INSERT INTO public.members(first_name,last_name,parish,ministries,service_year,uid,status)
 SELECT g1[1+(g-1)%30]||' '||g2[1+((g-1)/30)%30],
 l1[1+((g-1)/7)%25]||' '||l2[1+((g-1)/113)%20],
 'Synthetic diverse parish '||(1+g%60),ARRAY['Mother Butler Guild'],2026,'PENDING','Pending Verification'
 FROM generate_series(1,n) g RETURNING id)
 INSERT INTO public.member_ministries(member_id,ministry,status) SELECT id,'Mother Butler Guild','Pending Verification' FROM seeded;
 ALTER TABLE public.members ENABLE TRIGGER zz_v2_identity_guard;
 IF (SELECT count(*) FROM public.members)<>25000 OR (SELECT count(DISTINCT first_name) FROM public.members WHERE parish LIKE 'Synthetic diverse parish %')<850
 THEN RAISE EXCEPTION 'Diverse fixture cardinality failed'; END IF;
 RAISE NOTICE 'DIVERSE SEED: total=25000 compound_first_names=% compound_last_names=%',
 (SELECT count(DISTINCT first_name) FROM public.members WHERE parish LIKE 'Synthetic diverse parish %'),
 (SELECT count(DISTINCT last_name) FROM public.members WHERE parish LIKE 'Synthetic diverse parish %');
END $seed$;
ANALYZE public.members;
