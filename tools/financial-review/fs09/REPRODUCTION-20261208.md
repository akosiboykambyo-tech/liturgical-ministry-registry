# FS-09D supplementary reproducibility evidence — 8 December 2026

Tested implementation candidate: b9ec42fee6a8c0621bce2cd4385ac2ea2cd3478f.
Pre-canonical regression source: 91e1a4eb84dbf3141bd19e94d60efaa53dbc4a74.
Approved FS08 ancestor: 4f461fe5b3b1a5e44b499e24d22437d7a1bd2b4a.

This is a separate disposable execution in the current assistant context, not a CI run, seven independent reviewer signatures, institutional acceptance, or authorization to release. No implementation changes are included. PostgreSQL 18.7, non-root, private Unix sockets, synthetic fixtures only; nonpersistent Vercel sandbox with no exposed ports. The five inherited database runners executed together (command cmd_06b1ae521e084b2183cc6bd9db67, exit 0); the exact new canonical runner executed separately (command cmd_d33fc90454804d13b99d4ccc853d, exit 0). All original 28 PostgreSQL/FS09 manifest entries and all 12 newly published canonical manifest entries verified. 290 historical named database cases plus 44 new canonical cases = 334 freshly reproduced distinct suite-qualified database cases, with two additional FS08 restore checks; the 41 documentary cases repeated in the canonical run are not counted twice. The 415 published domain log identities and outcomes were reconciled against the earlier domain log; the domain suite was NOT freshly run in this context. Consequently the 749 published inventory is not claimed as 749 fresh tests in this context.

The new canonical test definitions, published PASS output, and fresh PASS output contain the same 44 case identities in identical order. Existing database PASS records match historical identities and order; the FS08 restore digest is intentionally run-specific. The provider CLI install failed with EAI_AGAIN registry.npmjs.org; GitHub release host resolution also failed. No genuine provider Auth/PostgREST/Storage run. Integrated period sealing, P0/P1 runtime regressions, inherited dynamic SQL hardening, exact historical domain toolchain, and independent acceptance remain open. This evidence supports retaining the review-only checkpoint, not full FS09 acceptance.

Fresh log SHA256 values (raw execution output):
- FS08: 97 named cases; 3f66c11302f4d8c44863a968e62a4ef447779662867e9f4d42477eee9b89376d
- FS09: 82 named cases; a9bf59f55fd92f22602f84bcebbfee21ed8ea3973668bb01b687e20eb6323854
- bridge: 24 named cases; f1a42808a97e2f59e457f674cbb40a7ecf709b46d01a0654b3f71c85d6330cbe
- operations: 46 named cases; 97f0132487b8fafe9d8ee235daf7095a3741cbe7cbfdecd67c6eedf11c098aac
- documents: 41 named cases; 726ba686871b4633ced1a8a645bd1dc9e5f73d80898333ce258f0d9c82a29dfe
- canonical: 44 new named cases + 41 repeated documentary cases; 0c91a34aef527122ec4a6497c028631c5d7325f191a1db11b69428b3d87fd49b

## Fresh canonical identities and outcomes

- PASS canonical report exposes only one external revision
- PASS old gateway entrypoints inaccessible
- PASS canonical event and projection raw reads denied
- PASS canonical helper execution denied
- PASS canonical tables forced RLS
- PASS canonical forged assertion rejected
- PASS canonical wrong scope rejected
- PASS canonical stale verification denied
- PASS canonical verification increments revision
- PASS canonical proof replay does not increment revision
- PASS canonical changed verification replay denied
- PASS canonical stale financial apply denied after verification
- PASS canonical financial apply increments same revision
- PASS canonical financial replay is idempotent
- PASS canonical changed apply replay denied
- PASS canonical failed operation rolls back both revisions and proof consumption
- PASS canonical cross-channel request conflict denied
- PASS canonical document stage increments same revision
- PASS canonical document verify increments same revision
- PASS canonical document recording increments same revision
- PASS canonical documentary cancellation increments same revision
- PASS canonical signed scope hold increments shared revision
- PASS canonical hold blocks financial mutation
- PASS canonical signed hold release increments shared revision
- PASS canonical authorized retry after hold release succeeds
- PASS canonical nonmonetary correction docket advances revision
- PASS canonical correction requester cannot review own docket
- PASS canonical independent correction review does not post money
- PASS canonical incomplete period seal not exposed
- PASS canonical competing connections share one revision
- PASS canonical scoped operation revocation advances revision
- PASS canonical action revocation denies operation replay
- PASS canonical signed scoped revocation replay is idempotent
- PASS canonical scoped document revocation advances revision
- PASS canonical revoked document action denies stage
- PASS canonical scoped revocation private audit is complete
- PASS canonical scoped revocation self-target denied
- PASS canonical signed grant revocation advances revision
- PASS canonical revoked grant denies prior exact financial replay
- PASS canonical signed session revocation advances revision
- PASS canonical revoked session denies proof replay
- PASS canonical immutable event history matches revision
- PASS canonical event history denies owner update
- PASS canonical integrated dump restore preserves report and denies raw access

Full raw implementation logs are already in the tested checkpoint. Fresh log digests identify the separate observed execution; the transient raw log files are not included in this compact record.
