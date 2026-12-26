# Approving a new version of the Registry

REVIEW ONLY. These steps apply after the Registry has been launched. They do not authorise a launch.

Registration runs only on app versions that the database owner has approved. A new deployment pauses registration, import and review until its version is approved. The public website is not affected.

## Before you start

You need the full commit ID of the new version, a completed review, a recovery reference and a change reference. The three references must be different.

## Approve a new app version

Run this as the database owner. Set the target fingerprint to the approved value recorded at launch, not to one copied from the database you are connected to.

```sql
BEGIN;
SET LOCAL lmr.release_target_fingerprint = '<approved target fingerprint>';
SET LOCAL lmr.release_review_reference = '<review reference>';
SELECT registry_private.v2_approve_release_version(
  '<reviewed database fingerprint>', '<release file SHA-256>', '<full commit ID>',
  '<review reference>', '<recovery reference>', '<change reference>');
COMMIT;
```

The result should be `approved`. If you approve the version before it goes live, registration does not pause. No Vercel setting needs to change.

The previous version stays approved, so you can roll back to it immediately.

## Change the database structure

Put the reviewed migration and the approval in the same transaction. After a structure change, only versions approved for the new structure count. Approve the version that is live now and the new version, in that order.

## Roll back

1. Return to the previous deployment in Vercel.
2. Withdraw the bad version:

```sql
BEGIN;
SET LOCAL lmr.release_target_fingerprint = '<approved target fingerprint>';
SELECT registry_private.v2_withdraw_release_version('<bad commit ID>', '<withdrawal reference>');
COMMIT;
```

## What still stops registration

- An app version that is not approved.
- A database structure change that is not approved, or a new major PostgreSQL version. Minor PostgreSQL updates do not.
- No approved Registry administrator can sign in, or someone who was not approved has administrator access.
- The emergency freeze. It is still one-way and needs a separately reviewed migration to reopen.

Expired or banned finance accounts do not stop registration. The release status shows them as `all_staff_accounts_match: false`, and the Staff and Access page stays closed until they are fixed.

Every approval, withdrawal and freeze is kept in `registry_private.v2_release_history`, which cannot be edited or erased.
