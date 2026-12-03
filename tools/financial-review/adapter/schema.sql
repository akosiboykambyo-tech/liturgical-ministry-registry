-- LOCAL SYNTHETIC SQLITE REVIEW ONLY. Not a PostgreSQL/Supabase migration.
PRAGMA foreign_keys=ON;
CREATE TABLE meta(id INTEGER PRIMARY KEY CHECK(id=1), institution TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>=0), receipt_state BLOB NOT NULL, format TEXT NOT NULL CHECK(format='fs07-local-v1')) STRICT;
CREATE TABLE staff(id TEXT PRIMARY KEY, name TEXT NOT NULL, actor BLOB NOT NULL) STRICT;
CREATE TABLE snapshots(id TEXT PRIMARY KEY, parish TEXT NOT NULL, source_revision TEXT NOT NULL, ministry TEXT NOT NULL, service_year INTEGER NOT NULL, payload BLOB NOT NULL, UNIQUE(parish,ministry,service_year)) STRICT;
CREATE TABLE evidence(id TEXT PRIMARY KEY, digest TEXT NOT NULL UNIQUE, parish TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN('claim','funds','receipt','remittance','decision','expenditure','expenditure_decision')), amount INTEGER, reference TEXT, owner TEXT NOT NULL REFERENCES staff(id), payload BLOB NOT NULL, CHECK((kind IN('receipt','remittance','decision','expenditure','expenditure_decision') AND amount IS NULL AND reference IS NULL) OR (kind IN('claim','funds') AND amount>0 AND reference IS NOT NULL))) STRICT;
CREATE TABLE consumed_evidence(id TEXT PRIMARY KEY REFERENCES evidence(id), command_key TEXT NOT NULL, actor TEXT NOT NULL REFERENCES staff(id)) STRICT;
CREATE TABLE obligations(id TEXT PRIMARY KEY, source_id TEXT NOT NULL UNIQUE REFERENCES snapshots(id), parish TEXT NOT NULL, amount INTEGER NOT NULL CHECK(amount>0), payload BLOB NOT NULL) STRICT;
CREATE TABLE claims(id TEXT PRIMARY KEY, obligation_id TEXT NOT NULL REFERENCES obligations(id), parish TEXT NOT NULL, maker TEXT NOT NULL REFERENCES staff(id), evidence_id TEXT NOT NULL UNIQUE REFERENCES evidence(id), amount INTEGER NOT NULL CHECK(amount>0), payload BLOB NOT NULL) STRICT;
CREATE TABLE collections(id TEXT PRIMARY KEY, claim_id TEXT NOT NULL UNIQUE REFERENCES claims(id), obligation_id TEXT NOT NULL UNIQUE REFERENCES obligations(id), parish TEXT NOT NULL, verifier TEXT NOT NULL REFERENCES staff(id), proof_id TEXT NOT NULL UNIQUE REFERENCES evidence(id), proof_reference TEXT NOT NULL UNIQUE, amount INTEGER NOT NULL CHECK(amount>0), posted_date TEXT NOT NULL, payload BLOB NOT NULL) STRICT;
CREATE TABLE allocations(collection_id TEXT PRIMARY KEY REFERENCES collections(id), obligation_id TEXT NOT NULL UNIQUE REFERENCES obligations(id), amount INTEGER NOT NULL CHECK(amount>0)) STRICT;
CREATE TABLE entries(id TEXT PRIMARY KEY, event TEXT NOT NULL UNIQUE, parish TEXT NOT NULL, posted_date TEXT NOT NULL, payload BLOB NOT NULL) STRICT;
CREATE TABLE lines(entry_id TEXT NOT NULL REFERENCES entries(id), ordinal INTEGER NOT NULL, account TEXT NOT NULL CHECK(account IN('1100','1110','1200','1210','2100','2200','1300','2300','1310','3100')), debit INTEGER NOT NULL CHECK(debit>=0), credit INTEGER NOT NULL CHECK(credit>=0), CHECK((debit>0) != (credit>0)), PRIMARY KEY(entry_id,ordinal)) STRICT;
CREATE TABLE periods(parish TEXT PRIMARY KEY, closed_through TEXT NOT NULL) STRICT;
CREATE TABLE commands(actor TEXT NOT NULL REFERENCES staff(id), key TEXT NOT NULL, parish TEXT NOT NULL, payload TEXT NOT NULL, caps BLOB NOT NULL, revision INTEGER NOT NULL UNIQUE CHECK(revision>0), result BLOB NOT NULL, kind TEXT NOT NULL, PRIMARY KEY(actor,key)) STRICT;
CREATE TABLE audit(revision INTEGER PRIMARY KEY REFERENCES commands(revision), actor TEXT NOT NULL REFERENCES staff(id), parish TEXT NOT NULL, kind TEXT NOT NULL, at INTEGER NOT NULL, result BLOB NOT NULL) STRICT;
CREATE INDEX collections_parish ON collections(parish);
CREATE INDEX obligations_parish ON obligations(parish);
CREATE INDEX entries_parish ON entries(parish,posted_date);
-- Defense in depth against mismatched relations. The trusted adapter still owns
-- authorization, balanced multi-row posting, transaction ordering and revisions.
CREATE TRIGGER obligation_source_scope BEFORE INSERT ON obligations
WHEN NOT EXISTS (SELECT 1 FROM snapshots s WHERE s.id=NEW.source_id AND s.parish=NEW.parish)
BEGIN SELECT RAISE(ABORT,'OBLIGATION_SCOPE'); END;
CREATE TRIGGER claim_source_match BEFORE INSERT ON claims
WHEN NOT EXISTS (SELECT 1 FROM obligations o JOIN evidence e ON e.id=NEW.evidence_id WHERE o.id=NEW.obligation_id AND o.parish=NEW.parish AND o.amount=NEW.amount AND e.kind='claim' AND e.parish=NEW.parish AND e.amount=NEW.amount AND e.owner=NEW.maker)
BEGIN SELECT RAISE(ABORT,'CLAIM_RELATION_MISMATCH'); END;
CREATE TRIGGER collection_source_match BEFORE INSERT ON collections
WHEN NOT EXISTS (SELECT 1 FROM claims c JOIN evidence e ON e.id=NEW.proof_id WHERE c.id=NEW.claim_id AND c.obligation_id=NEW.obligation_id AND c.parish=NEW.parish AND c.amount=NEW.amount AND c.maker<>NEW.verifier AND e.kind='funds' AND e.parish=NEW.parish AND e.amount=NEW.amount AND e.owner=NEW.verifier AND e.reference=NEW.proof_reference)
BEGIN SELECT RAISE(ABORT,'COLLECTION_RELATION_MISMATCH'); END;
CREATE TRIGGER allocation_source_match BEFORE INSERT ON allocations
WHEN NOT EXISTS (SELECT 1 FROM collections c JOIN obligations o ON o.id=NEW.obligation_id WHERE c.id=NEW.collection_id AND c.obligation_id=o.id AND c.amount=NEW.amount AND o.amount=NEW.amount)
BEGIN SELECT RAISE(ABORT,'ALLOCATION_RELATION_MISMATCH'); END;
