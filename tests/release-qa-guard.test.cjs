// RC1 excludes the TEST-only preview. Guard against its return under other roots or route groups.
const {test} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const root = path.resolve(__dirname, "..");
const files = ["app", "pages", "src", "components", "lib", "public"].flatMap(dir => {
  const base = path.join(root, dir);
  return fs.existsSync(base) ? fs.readdirSync(base, {recursive:true, withFileTypes:true})
    .filter(entry => !entry.isDirectory())
    .map(entry => path.relative(root, path.join(entry.parentPath, entry.name)).split(path.sep).join("/")) : [];
});
assert.ok(files.includes("app/page.tsx"));
test("Release cannot expose a release-qa route or public asset", () => {
  assert.deepEqual(files.filter(f => /(^|\/)release-qa([./]|$)/i.test(f)), []);
});
const sources = files.filter(f => /\.[cm]?[jt]sx?$/.test(f)).map(f => [f,fs.readFileSync(path.join(root,f),"utf8")]);
for (const [name, pattern] of [
  ["client", /release-qa-client|__release_qa_invalid/i],
  ["storage", /storage-transfer-qa|synthetic-private-access-v1/i],
  ["certificate", /certificate-persistence-qa|certificate_template_releaseqa_/i],
  ["negative access", /negative-access-qa|NegativeAccessQa|EXISTING_TEST_STAFF/i],
]) {
  test("Release excludes preview-only " + name + " probes", () => {
    assert.deepEqual(sources.filter(([f,s]) => pattern.test(f) || pattern.test(s)).map(([f])=>f), []);
  });
}
