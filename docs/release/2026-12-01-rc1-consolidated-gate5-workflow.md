# RC1 consolidated Gate 5 acceptance and operational release contract

**Verified baseline:** a2950502e8ef2b8445b7569b85ec7726ce4cc03e, six successful workflows, both recovery jobs passed. Previous separate CI runs are historical evidence. This commit consolidates orchestration only and adds a checksum-bound operational review inventory. Existing automated test job bodies remain unchanged. There is no executable Production migration or activation change in this commit.

## Single workflow

Use **RC1 consolidated Gate 5 acceptance** for PR and manual checks. It calls all six previous workflows in parallel, including both Auth/Storage recovery jobs. Standalone workflow-dispatch is retained for targeted diagnostics; standalone automatic triggers are removed to prevent duplicated runs. Other PR79 workflows are untouched. The original offline path-filtered main check is included unconditionally in the new master so nothing is lost. The final job always runs, requires all six child workflows to succeed, generates one GitHub Actions summary with the exact checkout SHA, per-suite verdict, operational HOLD, remaining evidence requirements and SHA-256s for all review-only inputs. No credentials, secret inheritance, remote access, automatic merge or promotion.

The previous branch-protection/rules status could not be verified through available GitHub read endpoints. Check required-status configuration before replacing branch-protection checks; no protection change is made.

## Consolidated operational work package

The JSON contract records the ordered review inputs and six remaining obligations. The inventory is **not executable migration DDL**: the review-only scripts still require disposable markers and include staged replacements and fixture-only issuer/account helpers. Actual operational SQL must be derived from the complete catalog and evaluated together with the actual deployed application before being promoted. Do not concatenate scripts or remove their guards to force activation. Source-derived observations in the report identify missing operational migration files and existing loopback-only switches. The workflow cannot independently verify private recovery/approval evidence; do not equate its successful automated acceptance verdict with a production GO.

Operational acceptance is a single reviewed change set: (1) full schema/dependency/Storage parity and reviewed migration plus target-bound activation; (2) complete signed compatibility and exact staff transfer verification; (3) complete encrypted independent Production recovery checkpoint/restore evidence; (4) independent technical disposition. Institutional direction already confirmed by owner, no repeated request for settled decisions. Actual final change window and exact artifact authorization remain separately documented; no Gate 6 live change performed by CI.

No live record access, operational migration, role grant, backup, domain promotion or deployment is authorized by this workflow.
