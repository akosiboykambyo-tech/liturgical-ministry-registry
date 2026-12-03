\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database()<>'lmr_fs08_disposable' OR inet_server_addr() IS NOT NULL OR current_setting('port')<>'55438' THEN RAISE EXCEPTION 'disposable only'; END IF; END $$;
CREATE ROLE maker LOGIN IN ROLE fs08_client;
CREATE ROLE checker LOGIN IN ROLE fs08_client;
CREATE ROLE custodian LOGIN IN ROLE fs08_client;
CREATE ROLE reviewer LOGIN IN ROLE fs08_client;
CREATE ROLE reviewer2 LOGIN IN ROLE fs08_client;
CREATE ROLE observer LOGIN IN ROLE fs08_client;
CREATE ROLE outsider LOGIN IN ROLE fs08_client;
CREATE ROLE closer LOGIN IN ROLE fs08_client;
SET search_path=pg_catalog,finance_v2_review,pg_temp;
INSERT INTO institution(id) VALUES('fixture'),('other');
INSERT INTO scope VALUES('fixture','parish'),('fixture','second'),('other','parish');
INSERT INTO capability(i,s,actor,cap,expires) SELECT 'fixture','parish',a::name,c,clock_timestamp()+interval '1 day' FROM (VALUES ('maker','evidence'),('maker','obligation'),('maker','claim'),('maker','remit'),('maker','prepare'),('maker','record'),('checker','evidence'),('checker','verify'),('checker','custody'),('checker','approve'),('custodian','evidence'),('custodian','issue'),('custodian','expense'),('reviewer','evidence'),('reviewer','review'),('reviewer2','evidence'),('reviewer2','review'),('observer','report'),('closer','evidence'),('closer','close')) x(a,c);
INSERT INTO capability VALUES('fixture','second','closer','close',clock_timestamp()+interval '1 day',false);
INSERT INTO appointment VALUES('fixture','parish','curia-fixture',current_date-1,current_date+1);
