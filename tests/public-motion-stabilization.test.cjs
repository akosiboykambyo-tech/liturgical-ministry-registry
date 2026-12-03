const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const read = p => fs.readFileSync(p, "utf8");

test("public motion never pre-hides content or takes over history scroll", () => {
  const motion = read("components/site-motion.tsx");
  const css = read("app/globals.css");
  assert.doesNotMatch(motion, /window\.scrollTo|data-motion-reveal/);
  assert.doesNotMatch(css, /data-motion-reveal/);
  assert.match(motion, /threshold: 0/);
  assert.match(motion, /prefers-reduced-motion/);
  assert.match(motion, /popstate/);
  assert.match(motion, /hasAttribute\("download"\)/);
  assert.match(motion, /destination\.origin !== window\.location\.origin/);
  assert.match(css, /publicPageEnter 240ms ease-out;/);
  const root = css.match(/\.public-page-motion\s*\{([^}]+)\}/)[1];
  assert.doesNotMatch(root, /transform|both|forwards/);
  assert.match(css, /html\[data-route-pending="true"\] \.public-page-motion \{\s*animation: none;\s*opacity: 0\.96;/);
});

test("record dialog uses accessible primitives, no delayed JS transitions", () => {
  const verify = read("app/verify/page.tsx");
  for (const name of ["Root", "Portal", "Overlay", "Content", "Title"]) assert.ok(verify.includes("<Dialog." + name));
  assert.match(verify, /onCloseAutoFocus/);
  assert.match(verify, /opener\.focus/);
  assert.doesNotMatch(verify, /detailsCloseTimerRef|detailContentTimerRef|createPortal/);
  assert.match(verify, /\/api\/verify\/certificate-design/);
});

test("carousel reacts to reduced-motion changes; marquee can pause", () => {
  const carousel = read("components/verification-depth-carousel.tsx");
  assert.match(carousel, /media\.addEventListener\("change", sync\)/);
  assert.match(carousel, /if \(!animate \|\| reducedMotionRef\.current\)/);
  assert.match(carousel, /tweenRef\.current\?\.kill\(\)/);
  const header = read("components/registry-header.tsx");
  assert.match(header, /Pause announcement/);
  assert.match(header, /animation-play-state: paused/);
  assert.match(header, /prefers-reduced-motion: reduce/);
  assert.match(read("components/public-maintenance-gate.tsx"), /Checking registry availability/);
});
