#!/usr/bin/env python3
"""Extract pinned routine and explicit grant statements for local QA only."""
import pathlib,re,sys
src=pathlib.Path("docs/sql/pr79-staging-tested-certificate-and-verification.CANDIDATE.sql").read_text()
m=re.search(r"CREATE OR REPLACE FUNCTION public\.allocate_certificate_issuance\([^\n]+\)[\s\S]*?\$function\$\s*;",src)
assert m
grants=re.search(r"REVOKE ALL ON FUNCTION public\.allocate_certificate_issuance\(text,uuid\)[\s\S]*?TO service_role;",src)
assert grants
src2=pathlib.Path("supabase/migrations/202611100001_independent_recommendation_letter_attachments.sql").read_text()
m2=re.search(r"CREATE OR REPLACE FUNCTION public\.registry_attach_ministry_letters_v2\([^\n]+\)[\s\S]*?\$function\$\s*;",src2)
assert m2
grants2=re.search(r"REVOKE ALL ON FUNCTION public\.registry_attach_ministry_letters_v2\(uuid\[\],text\)[\s\S]*?TO authenticated;",src2)
assert grants2
pathlib.Path(sys.argv[1]).write_text("\n".join(x.group() for x in [m,grants,m2,grants2]))
print("Extracted pinned attachment and certificate allocator definitions for synthetic module QA")
