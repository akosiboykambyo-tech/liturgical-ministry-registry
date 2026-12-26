#!/usr/bin/env python3
"""Load only the captured renewal authorization prerequisite, preserving v2 core routines."""
import pathlib, re, sys
src=pathlib.Path("tests/qa/annual-validity-production-routines.fixture.sql").read_text()
name="check_renewal_admin_access"
fn=re.search(r"CREATE OR REPLACE FUNCTION public\."+name+r"\(\)[\s\S]*?\$function\$\s*;",src)
acl=re.search(r"REVOKE ALL ON FUNCTION public\."+name+r"\(\) FROM PUBLIC, anon, authenticated, service_role;\s*GRANT EXECUTE ON FUNCTION public\."+name+r"\(\) TO service_role;",src)
assert fn and acl
pathlib.Path(sys.argv[1]).write_text(fn.group()+"\n"+acl.group()+"\n")
print("Extracted exact captured renewal access prerequisite; no v2 routine replaced")
