# FS-08 — Disposable PostgreSQL persistence review
Status: REVIEW ONLY; not an operational migration or release authorization.
Parent: 705ea4c13fe8a98e0101202577455f8d98befb3a (FS-07 v0.8.0).
 
## Reproduce
Use a disposable Linux environment with PostgreSQL 18.6 binaries, Python 3 and bash. Read the scripts before running. Run `bash run-disposable.sh` in this directory as a non-root user. The runner creates a private temporary cluster using Unix sockets, no TCP listener, and dedicated fixture databases; it stops and removes the cluster on exit. Never point these scripts at an existing Supabase or institutional database. Fixture roles and identities are synthetic. Review SQL is deliberately outside operational migration directories.
 
## Verified acceptance
- Inherited FS-07 isolated suite: 415/415 passed independently (local inherited-test-output.txt SHA-256 aa7804c195d00c9d678b37f120f9372a416de86d5e3a2546490532f432acebf5).
- PostgreSQL 18.6 disposable suite: 88 named cases passed, including 10 actual independent-connection races (two revision/replay, eight business contention races); two additional dump/restore checks passed. See postgresql-test-output.txt. These are distinct suites, not a unified application build.
- Eight business races: collection duplication, competing receipt reservations, remittance allocation, excess acknowledgment, duplicate inspection, competing budget commitments, expenditure overdraw, duplicate liquidation. Losing transactions are rejected on stale revision and again on fresh retry by domain invariants.
- Final synthetic report: collections and validated remittances 505000 centavos; budget 400000; actual expenditure 270000; commitment zero; Curia-held balance null. All seven control account closing balances zero. 17 journal entries, gross debits and credits each 2415000 centavos.
- Dump/restore: journal digest 4805cb26c5d69b51fa709d2d000c39815f8f39f0ecf9cdf79d90e99ac1c894ca; identical report and denied direct table read after restore. Same disposable cluster, separate database; not encrypted production DB/Auth/Storage recovery.
 
## Seven assignment slices
1. Normalized private schema and composite scope/reference constraints.
2. Transactional collection, receipt reservation, calibration/print intent, stock custody/count hold.
3. Immutable remittance packets, documentary appointments/review, partial acknowledgment, receipt inspection and discrepancy control.
4. Budget commitments, requisition, release attestation, direct payment, expense, return and liquidation.
5. Balanced control journal, period seals, independently reconstructed financial report.
6. Actual concurrent and adversarial SQL sessions; capability and scope tests, evidence replay, late rollback, immutable journal/account pairs.
7. Fresh installation, isolated regression, dump/restore including fixture ACLs, and additive integration review.

Earlier disposable attempts identified search_path installation, composite FK arity and ambiguous release column defects. Corrected; final fifth rehearsal passed. First short-lived sandbox expired; replacement ran the verified suite. All fixtures are fictional.

## Boundary and remaining gates
This is a PostgreSQL vertical slice, not complete FS-07 semantic parity. The conservative institution-wide revision lock needs performance and deadlock review. The generic JSONB dispatcher requires a typed API contract and strict unknown-key rejection. Synthetic session_user identities and grants do not establish genuine signed JWT, RLS, Auth or Storage assurance. Need actual target catalog/version, scoped directory/fee/source mapping, production role provisioning and revocation, external evidence provenance, physical NCR print tests, fiscal/cost-center policy, immutable receipt field snapshots, historical/date-range reporting, approved correction/refund/reversal and partial-payment policies; optional Curia portal not implemented here. No actual Supabase migrations, staff grants, application wiring, real financial data, production recovery or independent human acceptance. No merge/deployment authorization. Next: independent PostgreSQL review and disposable parity/security gates before FS-09 integration. Branch-specific deployment guard must remain intact.
