"""FS-09E E02-A: genuine local Supabase identity/session probe.
Review-only. No financial transaction acceptance, no production transport.
No external projects, service keys or user records. Run only inside the
dedicated GitHub-hosted disposable workflow after its isolation preflight.
"""
import base64
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

BASE = "http://127.0.0.1:54321"
ISSUER = BASE + "/auth/v1"

class Denied(Exception):
    pass

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

HTTP = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

def require(condition, reason):
    if not condition:
        raise Denied(reason)

def canonical_uuid(value):
    try:
        require(isinstance(value, str) and str(uuid.UUID(value)) == value,
                "noncanonical UUID")
        return value
    except (ValueError, TypeError, AttributeError):
        raise Denied("invalid UUID") from None

def decode_segment(segment):
    return json.loads(base64.urlsafe_b64decode(segment + "=" * (-len(segment) % 4)))

def validate_claims(claims, user, now):
    require(isinstance(claims, dict) and isinstance(user, dict), "invalid identity")
    require(claims.get("iss") == ISSUER, "wrong issuer")
    require(claims.get("aud") in ("authenticated", ["authenticated"]), "wrong audience")
    require(claims.get("role") == "authenticated", "wrong role")
    require(claims.get("is_anonymous") is False and user.get("is_anonymous") is False,
            "anonymous or ambiguous identity")
    require(type(claims.get("exp")) is int and type(claims.get("iat")) is int,
            "invalid token time")
    require(claims["iat"] <= now < claims["exp"], "expired or future token")
    sub = canonical_uuid(claims.get("sub"))
    sid = canonical_uuid(claims.get("session_id"))
    require(user.get("id") == sub, "provider subject mismatch")
    return sub, sid

def request(path, key, token=None, method="GET", payload=None):
    require(path.startswith(("/auth/v1/", "/rest/v1/")), "invalid endpoint")
    headers = {"apikey": key, "Accept": "application/json"}
    if token is not None:
        headers["Authorization"] = "Bearer " + token
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode()
    try:
        with HTTP.open(urllib.request.Request(BASE + path, data=data,
                       headers=headers, method=method), timeout=15) as response:
            body = response.read(2_000_001)
            if len(body) > 2_000_000:
                raise RuntimeError("oversized response")
            return response.status, json.loads(body) if body else None
    except urllib.error.HTTPError as error:
        # Do not expose request headers, response bodies or tokens.
        return error.code, None

def denied(fn):
    try:
        fn()
    except Denied:
        return
    raise AssertionError("unexpectedly accepted")

def self_test():
    sub, sid = str(uuid.uuid4()), str(uuid.uuid4())
    claims = dict(iss=ISSUER, aud="authenticated", role="authenticated",
                  is_anonymous=False, exp=200, iat=100, sub=sub, session_id=sid)
    user = dict(id=sub, is_anonymous=False,
                user_metadata={"role": "administrator"})
    assert validate_claims(claims, user, 150) == (sub, sid)
    for change in (
        {"iss": "https://wrong.invalid/auth/v1"}, {"aud": "anon"},
        {"role": "service_role"}, {"is_anonymous": True}, {"exp": 150},
        {"iat": 151}, {"session_id": "invalid"}, {"sub": str(uuid.uuid4())},
        {"exp": True}, {"is_anonymous": None}
    ):
        denied(lambda: validate_claims(claims | change, user, 150))
    denied(lambda: validate_claims(claims, user | {"is_anonymous": True}, 150))
    print("PASS E02-A offline claim contract (12 assertions)")

def run(status_file, project):
    require(os.environ.get("GITHUB_ACTIONS") == "true" and
            os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted",
            "GitHub-hosted runner required")
    require(project.startswith("lmr-e02-") and project[8:].isalnum(),
            "invalid isolated project id")
    config = json.loads(Path(status_file).read_text())
    require(config.get("API_URL") == BASE, "unexpected provider endpoint")
    anon = config["ANON_KEY"]
    admin = config["SERVICE_ROLE_KEY"]
    db = "supabase_db_" + project
    # Only the unique local database created by the dedicated CI job.
    inspect = subprocess.run(["docker", "inspect", "--format",
                              "{{.State.Running}}", db], capture_output=True,
                              text=True, timeout=10, check=True)
    require(inspect.stdout.strip() == "true", "isolated database unavailable")

    def live_session(sub, sid):
        # UUID values are normalized before interpolation; no arbitrary SQL
        # or database connection details are accepted from callers.
        sub, sid = canonical_uuid(sub), canonical_uuid(sid)
        sql = (
            "select exists(select 1 from auth.sessions s "
            "join auth.users u on u.id=s.user_id "
            "where s.id='" + sid + "'::uuid and u.id='" + sub + "'::uuid "
            "and (s.not_after is null or s.not_after>clock_timestamp()) "
            "and (u.banned_until is null or u.banned_until<=clock_timestamp()) "
            "and u.is_anonymous=false and u.deleted_at is null)"
        )
        result = subprocess.run(
            ["docker", "exec", db, "psql", "-X", "-qAt", "-v",
             "ON_ERROR_STOP=1", "-U", "postgres", "-d", "postgres", "-c", sql],
            capture_output=True, text=True, timeout=10, check=True
        )
        if result.stdout.strip() not in ("t", "f"):
            raise RuntimeError("unexpected session lookup")
        return result.stdout.strip() == "t"

    def verify(token):
        require(isinstance(token, str) and len(token) <= 16000 and
                token.count(".") == 2, "invalid token envelope")
        # Provider verification precedes claim decoding. No local signing key.
        code, user = request("/auth/v1/user", anon, token)
        if code in (400, 401, 403):
            raise Denied("provider rejected token")
        if code != 200 or not isinstance(user, dict):
            raise RuntimeError("provider verification unavailable")
        try:
            claims = decode_segment(token.split(".")[1])
        except (ValueError, UnicodeError):
            raise Denied("malformed verified claims") from None
        sub, sid = validate_claims(claims, user, int(time.time()))
        require(live_session(sub, sid), "inactive provider session")
        return sub, sid

    def create(label):
        email = label + "-" + secrets.token_hex(8) + "@example.invalid"
        password = secrets.token_urlsafe(32)
        code, user = request("/auth/v1/admin/users", admin, admin, "POST",
                             {"email": email, "password": password, "email_confirm": True})
        if code not in (200, 201) or not isinstance(user, dict):
            raise RuntimeError("synthetic user provisioning failed")
        sub = canonical_uuid(user.get("id"))
        code, session = request("/auth/v1/token?grant_type=password", anon,
                                method="POST", payload={"email": email, "password": password})
        if code != 200 or not isinstance(session, dict):
            raise RuntimeError("provider password login failed")
        token = session["access_token"]
        require(verify(token)[0] == sub, "login subject mismatch")
        return sub, token

    count = 0
    def check(label, fn):
        nonlocal count
        fn()
        count += 1
        print("PASS E02-A " + label, flush=True)

    maker, token = create("maker")
    observer, observer_token = create("observer")
    outsider, outsider_token = create("outsider")
    check("three distinct genuine password logins",
          lambda: require(len({maker, observer, outsider}) == 3, "duplicate identity"))
    check("provider session bound to authenticated subject",
          lambda: require(verify(token)[0] == maker, "wrong subject"))
    check("distinct observer session", lambda: require(
        verify(observer_token)[0] == observer and verify(token)[1] != verify(observer_token)[1],
        "session collision"))
    header, payload, signature = token.split(".")
    # Change an actual signature character, not an ignored base64 padding bit.
    forged = ".".join((header, payload, ("A" if signature[0] != "A" else "B") + signature[1:]))
    check("tampered signature denied", lambda: denied(lambda: verify(forged)))
    altered = decode_segment(payload) | {"sub": observer}
    altered_payload = base64.urlsafe_b64encode(json.dumps(altered).encode()).decode().rstrip("=")
    check("substituted subject denied", lambda: denied(
        lambda: verify(".".join((header, altered_payload, signature)))))
    check("anonymous API credential denied", lambda: denied(lambda: verify(anon)))
    code, _ = request("/auth/v1/user", anon, token, "PUT",
                      {"data": {"role": "administrator", "institution": "forged"}})
    if code != 200:
        raise RuntimeError("synthetic metadata update failed")
    # Demonstrates only the trusted-identity contract, not actual FS grants.
    fixture_grants = {maker: {"stage"}, observer: {"report"}}
    def permits(jwt, cap):
        sub, _ = verify(jwt)
        require(cap in fixture_grants.get(sub, set()), "fixture capability denied")
    check("maker synthetic capability allowed", lambda: permits(token, "stage"))
    check("mutable metadata cannot grant synthetic capability",
          lambda: denied(lambda: permits(token, "report")))
    check("observer cannot assume maker capability",
          lambda: denied(lambda: permits(observer_token, "stage")))
    check("unassigned authenticated identity denied",
          lambda: denied(lambda: permits(outsider_token, "report")))
    _, revoked_sid = verify(token)
    code, _ = request("/auth/v1/logout?scope=local", anon, token, "POST")
    if code not in (200, 204):
        raise RuntimeError("provider signout failed")
    for _ in range(20):
        if not live_session(maker, revoked_sid):
            break
        time.sleep(.25)
    check("provider signout removes live session",
          lambda: require(not live_session(maker, revoked_sid), "session remains live"))
    check("old signed token denied after live-session revocation",
          lambda: denied(lambda: verify(token)))
    check("unrelated observer session remains valid",
          lambda: require(verify(observer_token)[0] == observer, "observer affected"))
    print("E02_A_LIVE_NAMED_CASES=" + str(count), flush=True)
    print("FINANCIAL_GATEWAY_INTEGRATION=NOT_RUN", flush=True)
    print("FULL_E02_ACCEPTANCE=PENDING", flush=True)

if __name__ == "__main__":
    try:
        self_test()
        if sys.argv[1:] == ["--self-test"]:
            sys.exit(0)
        if len(sys.argv) != 3:
            raise RuntimeError("provide private status JSON and isolated project id")
        run(sys.argv[1], sys.argv[2])
    except Exception as error:
        # Never emit tracebacks or exception representations containing credentials.
        print("E02_A_FAIL=" + type(error).__name__, file=sys.stderr)
        sys.exit(1)
