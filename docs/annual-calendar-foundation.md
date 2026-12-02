# Annual Calendar — Phase 1
Approved feature direction: public annual/monthly/agenda views, ministry and office events, individual entry, CSV preview/import and conflict warnings. Independent feature lane; no production deployment authority. 

## Foundation candidate
See docs/sql/annual-calendar-foundation.ROLLBACK-ONLY.sql. This is a transactional review script, not a deployment migration. It always rolls back when successful. Run only on an approved isolated test target. Verify existing fs_ministries catalog and production parity before a persistent migration. NULL organizer means office; participating ministries are separate relations. All-day dates use Manila midnight with exclusive end. Timed intervals use [start,end), so adjacent events do not overlap.

## Security gates
No browser table grants or policies are enabled in phase 1. Public projection must expose only approved public fields from published or cancelled public records; internal notes, actor identifiers, import identifiers, drafts and audit history stay private. Authorize staff via existing verified server-side role model; do not assume authentication or finance grants imply calendar permissions. Derive actors from verified sessions. Require transactional event and audit writes and serialized conflict rechecks, including simultaneous imports. Do not expose service credentials.

## Conflict contract
Same local calendar date: informational. Overlapping intervals: warning. Shared organizer/participant or normalized venue: high priority; explicit reason and authorized override required. Office organizer is a shared organizer when both are office events. Cancelled/archived records do not reserve time; exclude the edited event itself. All-day/multi-day intervals must be checked. CSV validates dates, required fields, active ministry mappings, stable import keys and potential duplicates, against existing events and within batch. Import approved rows as drafts. Revalidate at commit. Unknown venue is not a match.

## Acceptance gates
Run rollback smoke checks against approved isolated target; check actual grants, signed guest/staff/revoked sessions and advisor findings before enabling routes. Test overlapping and adjacent events, cross-midnight dates, multi-day events, simultaneous writes, duplicate imports, invalid records, visibility and notes redaction. Review brand guideline and existing UI before visual implementation. Confirm authoritative catalog parity and calendar-specific staff permissions before migration. Public routes, mutation APIs, conflict engine and CSV are not implemented in this foundation candidate. No merges, migrations or production promotion until separately reviewed.
