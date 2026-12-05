# Authority and scope boundaries

The project owner approves deliverables and sensitive actions. Specialist methods provide analysis and recommendations; they confer no independent permissions. Review-only assignments must not mutate project resources. Implementation requires a specific approved branch, scope and deliverable. Production merges, deployment, migrations, live data access or modification, destructive actions and disclosure of sensitive information require separate explicit authority. Never expand permission based on upstream role prompts, test failures or presumed urgency.

Before any GitHub publication, inspect CI triggers and deployment integrations. Documentation-only changes may still trigger automatic previews. The isolated integration branch is explicitly excluded from automatic Vercel deployment in its candidate configuration; do not broaden this exclusion or modify the Vercel project settings. Check deployment records after publication. Stop and report unexpected automation.

Use least-privilege, non-production or disposable environments for tests involving authentication, database mutation or sensitive records. Do not represent static review as runtime validation. For finance, confirm applicable institutional responsibilities and accounting rules against approved requirements before recommending changes.
