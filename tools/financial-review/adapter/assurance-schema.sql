-- Local review only. No production migration.
CREATE TABLE period_closures(revision INTEGER PRIMARY KEY REFERENCES commands(revision) DEFERRABLE INITIALLY DEFERRED, parish TEXT NOT NULL, through_date TEXT NOT NULL, prior_through TEXT, actor TEXT NOT NULL REFERENCES staff(id), journal_digest TEXT NOT NULL CHECK(length(journal_digest)=64), entry_count INTEGER NOT NULL CHECK(entry_count>=0), UNIQUE(parish,through_date)) STRICT;
CREATE TRIGGER period_insert_guard BEFORE INSERT ON entries WHEN EXISTS(SELECT 1 FROM periods p WHERE p.parish=NEW.parish AND NEW.posted_date<=p.closed_through) BEGIN SELECT RAISE(ABORT,'PERIOD_CLOSED'); END;
CREATE TRIGGER period_forward_guard BEFORE UPDATE ON periods WHEN NEW.parish<>OLD.parish OR NEW.closed_through<=OLD.closed_through BEGIN SELECT RAISE(ABORT,'PERIOD_NOT_FORWARD'); END;
CREATE TRIGGER period_delete_guard BEFORE DELETE ON periods BEGIN SELECT RAISE(ABORT,'PERIOD_DELETE_DENIED'); END;
-- Read-only report assignment, provisioned only by trusted local fixture creation.
CREATE TABLE financial_report_grants(actor TEXT NOT NULL REFERENCES staff(id), parish TEXT NOT NULL, starts_at INTEGER NOT NULL, expires_at INTEGER, revoked_at INTEGER, PRIMARY KEY(actor,parish), CHECK(expires_at IS NULL OR expires_at>starts_at), CHECK(revoked_at IS NULL OR revoked_at>=starts_at)) STRICT;
