# Public motion stabilization — Trello FddPUh3d

Baseline: 967eb60eca0386a361b83b3f6f29bcf9d054f2df. EvidenceQA findings MOT-01–07. No database changes, registration policy edits or new runtime dependencies.

- MOT-01: never pre-hide content; observe only sections/explicit cards/footer, threshold zero; optional 0.98→1 fade, no transform.
- MOT-02: entry does not persist; pending suppresses entry animation and uses opacity only; clear on pathname/history/pageshow and timeout.
- MOT-03: no transform on route root; no hover translation on arbitrary articles.
- MOT-04: delegate history scroll to Next/browser; remove global smooth scrolling and forced scrollTo.
- MOT-05/07: use existing Radix modal, focus containment, Escape/outside dismissal and explicit focus return; CSS-only portal animations; correction view changes immediately.
- MOT-06: subscribe to reduced-motion changes and settle active carousel tween immediately; preserve direct pointer manipulation.
- Marquee: explicit pause/resume, reduced-motion static readable text. Maintenance loading now has a visible status.

Acceptance gate: run typecheck/build and browser regression against actual app with synthetic HTTP fixtures; verify home, verify, report, how-it-works, privacy, terms, custom 404, maintenance states, admin recovery routes (intentionally excluded). Capture route/viewport/motion evidence, test native history, anchors/download/external link handling, keyboard modal, dynamic results, report states and carousel. Production and live staging acceptance remain separate; never send synthetic reports or alter settings on production. Do not mark Trello Done without passing evidence.
