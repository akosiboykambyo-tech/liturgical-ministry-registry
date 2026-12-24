-- Test the exact prior matching predicate, not an invented approximation.
-- All input is synthetic or from the populated disposable QA database.
BEGIN;
DO $local$
BEGIN
 IF current_database()<>'postgres' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
END $local$;
CREATE FUNCTION pg_temp.original_names_similar(p_a text,p_b text)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path TO ''
AS $guard$
DECLARE
  a text := registry_private.v2_name_normalize(p_a);
  b text := registry_private.v2_name_normalize(p_b);
  digits_a text[];
  digits_b text[];
  longest integer;
BEGIN
  IF a=b THEN RETURN true; END IF;
  SELECT COALESCE(pg_catalog.array_agg(m[1] ORDER BY n),ARRAY[]::text[])
  INTO digits_a FROM pg_catalog.regexp_matches(a,'[[:digit:]]+','g')
  WITH ORDINALITY AS v(m,n);
  SELECT COALESCE(pg_catalog.array_agg(m[1] ORDER BY n),ARRAY[]::text[])
  INTO digits_b FROM pg_catalog.regexp_matches(b,'[[:digit:]]+','g')
  WITH ORDINALITY AS v(m,n);
  IF digits_a IS DISTINCT FROM digits_b THEN RETURN false; END IF;
  IF pg_catalog.char_length(a)<=3 OR pg_catalog.char_length(b)<=3 THEN RETURN false; END IF;
  longest := greatest(pg_catalog.char_length(a),pg_catalog.char_length(b));
  IF pg_catalog.abs(pg_catalog.char_length(a)-pg_catalog.char_length(b))::numeric / longest > 0.2
  THEN RETURN false; END IF;
  RETURN 1 - registry_private.v2_name_edit_distance(a,b)::numeric/longest >= 0.8;
END
$guard$;
CREATE TEMP TABLE qa_distance_pairs(a text,b text) ON COMMIT DROP;
INSERT INTO qa_distance_pairs VALUES
 ('Maria','Maria'),('Maria','Mária'),('Maria','Marie'),('Maria','Marrie'),('Maria','Marta'),('Maria','Mia'),
 ('Ana','Anna'),('ANA','ana'),('José','Jose'),('José','José'),('Niño','Nino'),
 ('Dela Cruz','De la Cruz'),('De   la Cruz','de la cruz'),('Juan 12','Juan 13'),('Juan 12','Juna 12'),
 ('李明','李铭'),('山田太郎','山田次郎'),('محمد','محمود'),('🙂abcd','🙃abcd'),
 ('abcdefghi','abxyzfghi'),('abcdefghij','abxyefghij'),('abcdefghij','abxyzfghij'),
 (repeat('a',255),repeat('a',254)||'b'),(repeat('é',255),repeat('é',254)||'e'),
 (repeat('x',256),repeat('x',255)||'y'),(repeat('界',256),repeat('界',255)||'甲'),
 ('',''),('','abc'),(NULL,'Maria'),('Maria',NULL);
WITH names AS (SELECT DISTINCT first_name COLLATE "C" AS n FROM public.members),
 anchors AS (SELECT n FROM names ORDER BY n LIMIT 12)
INSERT INTO qa_distance_pairs SELECT a.n,b.n FROM anchors a CROSS JOIN names b;
DO $equivalence$
DECLARE total integer; mismatches integer; legacy_ms numeric; native_ms numeric; t timestamptz; matches integer; observed integer;
BEGIN
 SELECT count(*) INTO total FROM qa_distance_pairs;
 IF total<10000 THEN RAISE EXCEPTION 'Expected diverse comparison corpus'; END IF;
 t:=clock_timestamp();
 SELECT count(*) FILTER (WHERE pg_temp.original_names_similar(a,b)) INTO matches FROM qa_distance_pairs;
 legacy_ms:=extract(epoch FROM clock_timestamp()-t)*1000;
 t:=clock_timestamp();
 SELECT count(*) FILTER (WHERE registry_private.v2_names_similar(a,b)) INTO observed FROM qa_distance_pairs;
 native_ms:=extract(epoch FROM clock_timestamp()-t)*1000;
 SELECT count(*) INTO mismatches FROM qa_distance_pairs WHERE pg_temp.original_names_similar(a,b) IS DISTINCT FROM registry_private.v2_names_similar(a,b);
 IF mismatches<>0 OR matches<>observed THEN RAISE EXCEPTION 'Native matcher changed original predicate: % pairs',mismatches; END IF;
 RAISE NOTICE 'NATIVE DISTANCE EQUIVALENCE: pairs=% mismatches=% legacy_ms=% native_ms=%',total,mismatches,round(legacy_ms,2),round(native_ms,2);
END $equivalence$;
ROLLBACK;
