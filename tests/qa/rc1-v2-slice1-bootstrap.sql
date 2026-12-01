-- Synthetic SQL-role harness, not real Supabase Auth. Dedicated CI database only.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' THEN RAISE EXCEPTION 'Dedicated disposable DB required'; END IF;
END $$;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
CREATE SCHEMA storage;
CREATE TABLE storage.objects(bucket_id text,name text);
