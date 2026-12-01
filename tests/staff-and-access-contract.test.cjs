const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const read=f=>fs.readFileSync(path.resolve(__dirname,"..",f),"utf8");
test("Staff and Access remains nested under System Management",()=>{
 assert.match(read("app/admin/administration/page.tsx"),/href: "\/admin\/staff-access"/);
 assert.match(read("app/admin/layout.tsx"),/pathname === "\/admin\/staff-access"/);
 assert.match(read("app/admin/staff-access/page.tsx"),/focus-visible:outline/);
});
test("Launch directory is JWT-scoped, loopback-only and has no provisioning path",()=>{
 const route=read("app/api/admin/staff-access/route.ts");
 assert.match(route,/auth\.getUser\(token\)/);
 assert.match(route,/staff_access_launch_roster_v1/);
 assert.match(route,/LMR_V2_DISPOSABLE !== "true"/);
 assert.match(route,/POST\(\)[\s\S]*?return reply\(403/);
 assert.doesNotMatch(route,/SERVICE_ROLE|inviteUserByEmail|listUsers|staff_access_change/);
 assert.doesNotMatch(read("app/admin/staff-access/page.tsx"),/Send Invitation|Grant Role|Revoke Role/);
});
test("Launch roster binds real approved account IDs and denies extra active grants",()=>{
 const sql=read("docs/sql/staff-access-provisioning.REVIEW-ONLY.sql");
 assert.match(sql,/actor uuid:=auth\.uid\(\)/);
 assert.match(sql,/registry_actor<>curia_actor AND registry_actor<>cowl_actor AND cowl_actor<>curia_actor/);
 assert.match(sql,/user_id=a.cowl_actor AND role_code='cowl_financial_workspace_viewer'/);
 assert.match(sql,/user_id=p_cowl AND role_code='cowl_financial_workspace_viewer'/);
 assert.match(read("app/api/admin/staff-access/route.ts"),/users.length !== 3/);
 assert.match(sql,/identity_reviewer_grants WHERE active/);
 assert.match(sql,/v2_batch_supervisor_grants WHERE active/);
 assert.match(sql,/cowl_financial_workspace_viewer/);
 assert.match(sql,/curia_financial_workspace_viewer/);
 assert.match(sql,/ENABLE ROW LEVEL SECURITY/);
 assert.match(sql,/FROM PUBLIC,anon,authenticated,service_role/);
 assert.match(sql,/CREATE FUNCTION registry_private\.v2_bind_launch_staff/);
 assert.match(sql,/v2_launch_binding_preflight/);
 assert.match(sql,/REVOKE ALL ON FUNCTION registry_private\.v2_launch_binding_preflight[\s\S]*?FROM PUBLIC,anon,authenticated,service_role/);
 assert.match(sql,/v2_launch_appointment_no_rewrite/);
 assert.doesNotMatch(sql,/staff_access_change_v1/);
 const roster=sql.slice(sql.indexOf("CREATE FUNCTION public.staff_access_launch_roster_v1"),sql.indexOf("-- Explicit initial appointment binding"));
 assert.doesNotMatch(roster,/INSERT INTO|UPDATE public\.fs_staff_grants/);
 assert.match(sql,/CREATE FUNCTION registry_private\.v2_reassign_launch_staff_fixture/);
 assert.match(sql,/REVOKE ALL ON FUNCTION registry_private\.v2_reassign_launch_staff_fixture\(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text\) FROM PUBLIC,anon,authenticated,service_role/);
});
