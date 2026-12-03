#!/usr/bin/env python3
"""Offline verification of catalog comparison: no database calls."""
import importlib.util
import pathlib
import json
import copy
p=pathlib.Path(__file__).with_name("rc1-build-operational-review.py")
spec=importlib.util.spec_from_file_location("review",p)
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
b=m.load("docs/release/rc1-gate5-production-catalog-baseline.json")
a=copy.deepcopy(b)
assert m.compare_catalog(a,b)==[]
a["catalog_fingerprints"][0]["sha256"]="0"*64
assert m.compare_catalog(a,b)==[a["catalog_fingerprints"][0]["section"]]
a=copy.deepcopy(b)
a["version"]="170007"
assert m.compare_catalog(a,b)==["server_version"]
try:
    m.compare_catalog({"version":b["version"],"catalog_fingerprints":[]},b)
except SystemExit:
    pass
else:
    raise AssertionError("Missing catalog evidence accepted")
print("PASS catalog evidence comparison: exact match, digest drift, version drift, missing evidence")
