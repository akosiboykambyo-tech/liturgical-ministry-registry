import type { Metadata } from "next";
import Link from "next/link";
import { ebGaramond } from "@/app/fonts";
import { RegistryHeader } from "@/components/registry-header";
import { RegistryFooter } from "@/components/registry-footer";
import { PublicMaintenanceGate } from "@/components/public-maintenance-gate";

export const metadata: Metadata = {
  title: "Ordo source test | COWL-DOK",
  description: "Reference-only technical preview. Not an approved published Ordo.",
  robots: { index: false, follow: false },
};
export const dynamic = "force-dynamic";

const FIRST_DATE = "2026-11-19";
const LAST_DATE = "2027-03-28";
const ORIGIN = "https://www.awitatpapuri.com";
const SOURCE_NAME = "Awit at Papuri Communications";
const SECTION_NAMES = [
  "UNANG PAGBASA",
  "SALMONG TUGUNAN",
  "IKALAWANG PAGBASA",
  "ALELUYA",
  "MABUTING BALITA",
  "PANALANGIN NG BAYAN",
] as const;

type SectionName = (typeof SECTION_NAMES)[number];
type Section = { name: SectionName; reference: string | null };
type SourceEntry = {
  id: number;
  colors: string[];
  sections: Section[];
  hasCoreSections: boolean;
};
type DayResult = { posts: SourceEntry[]; unmatched: number; truncated: boolean };

function validDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(value + "T00:00:00Z");
  return !Number.isNaN(parsed.getTime()) &&
    parsed.toISOString().slice(0, 10) === value &&
    value >= FIRST_DATE && value <= LAST_DATE;
}

function defaultDate(): string {
  const date = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Manila", year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(new Date());
  const iso = ["year", "month", "day"].map((part) => date.find((p) => p.type === part)?.value).join("-");
  return validDate(iso) ? iso : FIRST_DATE;
}

// This narrow, fail-closed detector is not a general HTML sanitizer or a
// full-text parser. Never return rendered HTML, full paragraphs, or media.
// References must occur immediately after a recognized section heading.
function plainLabel(html: string): string {
  return html.replace(/<[^>]*>/g, "")
    .replace(/&nbsp;|&#160;/gi, " ")
    .replace(/&ndash;|&#8211;|&#x2013;/gi, "–")
    .replace(/&mdash;|&#8212;|&#x2014;/gi, "—")
    .replace(/&amp;/gi, "&")
    .replace(/\s+/g, " ").trim();
}

function inspectPost(id: number, html: string): SourceEntry {
  const sections: Section[] = [];
  const colors = new Set<string>();
  for (const paragraph of Array.from(html.matchAll(/<p\b[^>]*>([\s\S]*?)<\/p\s*>/gi))) {
    const inside = paragraph[1].trim();
    // Match a heading only at the beginning of a paragraph; an anchor
    // to the Prayer of the Faithful page must not become another heading.
    const heading = inside.match(/^<strong\b[^>]*>([\s\S]*?)<\/strong\s*>/i);
    if (!heading) continue;
    const label = plainLabel(heading[1]).toUpperCase();
    const name = SECTION_NAMES.find((candidate) => candidate === label);
    if (name) {
      const suffix = inside.slice(heading[0].length);
      const referenceLine = suffix.match(/^\s*<br\s*\/?>\s*([\s\S]*?)(?:<br\s*\/?>|$)/i);
      const candidate = referenceLine ? plainLabel(referenceLine[1]) : "";
      // A Bible citation needs digits and a chapter/verse separator.
      // Non-reference subtitles (e.g. the Prayer of the Faithful) stay null.
      const reference = name !== "PANALANGIN NG BAYAN" && candidate.length <= 120 &&
        new RegExp("^(?:[1-3]\\s*)?[\\p{L}][\\p{L}\\p{M}\\d .,:;()\\/–—-]*\\d[\\p{L}\\p{M}\\d .,:;()\\/–—-]*$", "u").test(candidate) &&
        /\d\s*[:,.]\s*\d/.test(candidate)
        ? candidate : null;
      sections.push({ name, reference });
      continue;
    }
    const color = inside.slice(heading[0].length).match(/^\s*<em\b[^>]*>\s*\((Violet|Purple|White|Red|Green|Rose|Gold|Black)\)\s*<\/em>/i);
    if (color) colors.add(color[1][0].toUpperCase() + color[1].slice(1).toLowerCase());
  }
  return {
    id, colors: Array.from(colors), sections,
    hasCoreSections: ["UNANG PAGBASA", "SALMONG TUGUNAN", "MABUTING BALITA"].every(
      (name) => sections.some((section) => section.name === name && section.reference !== null),
    ),
  };
}

// Keep the diagnostic uncached so we can distinguish source failures from
// cache failures. The page never renders or persists full article HTML.
const RESPONSE_HEADERS = [
  "server", "content-type", "cf-ray", "cf-mitigated", "retry-after",
  "via", "x-sucuri-id", "x-sucuri-block", "x-firewall-reason",
] as const;

type HeaderField = { name: string; value: string };
type Probe = {
  label: string;
  status: string;
  result: DayResult | null;
  responseHeaders?: HeaderField[];
  classification?: string;
};

function selectedHeaders(response: Response): HeaderField[] {
  return RESPONSE_HEADERS.map((name) => ({
    name,
    value: (response.headers.get(name) ?? "Not supplied")
      .replace(/[^\x20-\x7E]/g, " ").slice(0, 160),
  }));
}

// Inspect at most 8 KiB of an error body. Do not retain, display or log
// raw response text, cookies, challenge tokens, or arbitrary error messages.
async function classifyRefusal(response: Response): Promise<string> {
  if (!response.body) return "No response body";
  const reader = response.body.getReader();
  let sample = "";
  const decoder = new TextDecoder();
  let remaining = 8192;
  try {
    while (remaining > 0) {
      const chunk = await reader.read();
      if (chunk.done) break;
      const limited = chunk.value.subarray(0, remaining);
      sample += decoder.decode(limited, { stream: true });
      remaining -= limited.byteLength;
    }
    sample += decoder.decode();
  } catch {
    return "Error body could not be inspected";
  } finally {
    try { await reader.cancel(); } catch { /* best-effort cleanup */ }
  }
  const type = response.headers.get("content-type") ?? "";
  if (/json/i.test(type)) {
    try {
      const json = JSON.parse(sample) as { code?: unknown } | null;
      if (typeof json?.code === "string" && /^(?:rest_|wp_)[a-z0-9_]{1,80}$/i.test(json.code)) {
        return "WordPress-style JSON error code: " + json.code;
      }
    } catch { /* incomplete or invalid JSON */ }
    return "JSON error response; no recognized WordPress error code";
  }
  if (response.headers.get("cf-mitigated")?.toLowerCase() === "challenge") {
    return "Cloudflare challenge explicitly indicated by response header";
  }
  if (/cdn-cgi\/challenge-platform|cf-chl-|cloudflare ray id/i.test(sample)) {
    return "Cloudflare-related error-page markers detected";
  }
  if (/sucuri website firewall|sucuri cloudproxy|access denied - sucuri/i.test(sample)) {
    return "Sucuri firewall error-page markers detected";
  }
  if (/wordfence|generated by wordfence/i.test(sample)) {
    return "Wordfence-related error-page markers detected";
  }
  if (/access denied|forbidden|request blocked/i.test(sample)) {
    return "Generic access-denied response; issuer not established";
  }
  return "No recognized error-page marker in inspected sample";
}

async function probe(date: string, direct: boolean, headersOnly = false): Promise<Probe> {
  const label = headersOnly ? "Known post ID 6249 — response-header diagnostic" : direct ? "Known post ID 6249" : "Date-range query";
  const url = new URL(direct ? "/wp-json/wp/v2/posts/6249" : "/wp-json/wp/v2/posts", ORIGIN);
  if (!direct) {
    url.search = new URLSearchParams({
      after: date + "T00:00:00",
      before: date + "T23:59:59",
      per_page: "25",
      order: "asc",
      orderby: "date",
      _fields: "id,date,link,content",
    }).toString();
  }
  let stage = "network request";
  try {
    const response = await fetch(url.toString(), {
      cache: "no-store",
      redirect: "manual",
      signal: AbortSignal.timeout(10000),
      headers: { Accept: "application/json" },
    });
    if (headersOnly) {
      const responseHeaders = selectedHeaders(response);
      const status = "HTTP " + response.status;
      let classification: string;
      if (response.ok) {
        classification = "Successful response; content not inspected in header-only mode";
        try { await response.body?.cancel(); } catch { /* best-effort cleanup */ }
      } else {
        classification = await classifyRefusal(response);
      }
      console.info("[ordo-source-headers]", status, responseHeaders, classification);
      return { label, status, result: null, responseHeaders, classification };
    }
    if (!response.ok) {
      const status = "HTTP " + response.status +
        (response.status >= 300 && response.status < 400 ? " (redirect returned; not followed)" : "");
      console.warn("[ordo-source-preview]", label, date, status);
      return { label, status, result: null };
    }
    stage = "JSON decoding";
    const payload: unknown = await response.json();
    stage = "response shape";
    if (direct ? !payload || typeof payload !== "object" || Array.isArray(payload) : !Array.isArray(payload)) {
      console.warn("[ordo-source-preview]", label, date, "Unexpected JSON structure");
      return { label, status: "HTTP 200; unexpected JSON structure", result: null };
    }
    const items: unknown[] = direct ? [payload] : (payload as unknown[]);
    stage = "reference extraction";
    const pathPrefix = "/" + date.replace(/-/g, "/") + "/";
    const posts: SourceEntry[] = [];
    let unmatched = 0;
    for (const raw of items) {
      if (!raw || typeof raw !== "object") { unmatched++; continue; }
      const item = raw as { id?: unknown; link?: unknown; content?: { rendered?: unknown } };
      if (typeof item.id !== "number" || !Number.isSafeInteger(item.id) || item.id <= 0 ||
        typeof item.link !== "string" || typeof item.content?.rendered !== "string") {
        unmatched++;
        continue;
      }
      let link: URL;
      try { link = new URL(item.link); } catch { unmatched++; continue; }
      if (link.origin !== ORIGIN || !link.pathname.startsWith(pathPrefix) ||
        item.content.rendered.length > 500000) {
        unmatched++;
        continue;
      }
      const entry = inspectPost(item.id, item.content.rendered);
      if (entry.sections.length > 0) posts.push(entry);
      else unmatched++;
    }
    const status = "HTTP " + response.status + "; " + items.length + " returned; " + posts.length + " recognized";
    console.info("[ordo-source-preview]", label, date, status);
    return { label, status, result: { posts, unmatched, truncated: !direct && (Number(response.headers.get("X-WP-TotalPages") ?? "1") > 1 || items.length >= 25) } };
  } catch (error) {
    const e = error as { name?: unknown; cause?: { code?: unknown } };
    // Expose only a safe error category and recognized transport codes,
    // never URLs, headers, response bodies, stack traces or secrets.
    const name = ["TimeoutError", "AbortError", "TypeError", "SyntaxError"].includes(String(e?.name)) ? String(e.name) : "Error";
    const code = ["ENOTFOUND", "EAI_AGAIN", "ECONNRESET", "ECONNREFUSED", "ETIMEDOUT", "UND_ERR_CONNECT_TIMEOUT", "UND_ERR_SOCKET", "CERT_HAS_EXPIRED", "UNABLE_TO_VERIFY_LEAF_SIGNATURE"].includes(String(e?.cause?.code)) ? " (" + String(e.cause?.code) + ")" : "";
    const status = stage + " failed: " + name + code;
    console.warn("[ordo-source-preview]", label, date, status);
    return { label, status, result: null };
  }
}

type Props = { searchParams: Promise<{ date?: string | string[]; diagnostic?: string | string[] }> };

export default async function OrdoSourcePreview({ searchParams }: Props) {
  const query = await searchParams;
  const requested = typeof query.date === "string" ? query.date : undefined;
  const date = requested ?? defaultDate();
  const valid = validDate(date);
  let result: DayResult | null = null;
  let probes: Probe[] = [];
  const headerMode = valid && date === "2026-12-05" && query.diagnostic === "headers";
  if (valid && requested !== undefined) {
    // One request per explicit diagnostic; no automatic retry on denial.
    probes = [await probe(date, headerMode, headerMode)];
    result = probes[0].result;
  }

  return (
    <PublicMaintenanceGate>
      <div className="min-h-screen bg-[#FBF9F9] text-[#1E1114]">
        <RegistryHeader current="ordo" />
        <main className="mx-auto max-w-[960px] px-6 py-12 sm:px-8 sm:py-16">
          <Link href="/ordo" className="inline-flex min-h-11 items-center text-sm font-semibold text-[#0B5C5A] underline underline-offset-4">
            Back to the Ordo
          </Link>
          <p className="mt-4 text-xs font-bold uppercase tracking-[0.13em] text-[#890022]">Technical preview · References only</p>
          <h1 className={ebGaramond.className + " mt-2 text-[42px] leading-tight sm:text-[56px]"}>Ordo source test</h1>
          <p className="mt-4 max-w-[680px] text-[15px] leading-7 text-[#5F4A4F]">
            Test the Awit at Papuri WordPress source by liturgical date. This preview reports recognized section headings and Scripture references only. Full texts are withheld pending publication permission and COWL approval.
          </p>
          <form action="/ordo/source-preview" method="get" className="mt-8 flex flex-col gap-3 border border-[#E6DADC] bg-white p-5 sm:flex-row sm:items-end">
            <div className="min-w-0 flex-1">
              <label htmlFor="ordo-source-date" className="block text-sm font-semibold">Liturgical date</label>
              <input id="ordo-source-date" name="date" type="date" min={FIRST_DATE} max={LAST_DATE}
                required defaultValue={valid ? date : defaultDate()}
                className="mt-2 min-h-11 w-full border border-[#D8C5CA] bg-white px-3 text-[16px] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#970E24]" />
            </div>
            <button type="submit" className="min-h-11 bg-[#890022] px-5 text-sm font-semibold text-white hover:bg-[#75081B] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#970E24]">Check source</button>
          </form>
          <p className="mt-3 text-sm leading-6 text-[#5F4A4F]">Test window: November 19, 2026–March 28, 2027. Availability is checked per date; gaps are not treated as liturgical absences.</p>
          {!valid && <p role="alert" className="mt-6 border border-[#D2B8BC] bg-white p-4 text-[#890022]">Choose a valid date within the test window.</p>}
          {valid && requested === undefined && <p className="mt-6 text-sm">Choose a date and select Check source to run the diagnostic.</p>}
          <form action="/ordo/source-preview" method="get" className="mt-5">
            <input type="hidden" name="date" value="2026-12-05" />
            <input type="hidden" name="diagnostic" value="headers" />
            <button type="submit" className="min-h-11 border border-[#0B5C5A] px-4 text-sm font-semibold text-[#0B5C5A] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#0B5C5A]">
              Run response-header diagnostic (post 6249)
            </button>
            <p className="mt-2 text-xs leading-6 text-[#5F4A4F]">One ordinary request, without header impersonation or retries. Use only for troubleshooting.</p>
          </form>
          {probes.length > 0 && (
            <section aria-label="Connection diagnostics" className="mt-6 border border-[#D2B8BC] bg-white p-5">
              <h2 className="font-semibold">Connection diagnostics</h2>
              <dl className="mt-3 space-y-3 text-sm">
                {probes.map((item) => (
                  <div key={item.label}>
                    <dt className="font-semibold">{item.label}</dt>
                    <dd className="mt-1">{item.status}
                      {item.responseHeaders && (
                        <dl className="mt-4 divide-y divide-[#E6DADC] border-y border-[#E6DADC]">
                          {item.responseHeaders.map((field) => (
                            <div key={field.name} className="grid gap-1 py-2 sm:grid-cols-[180px_1fr]">
                              <dt className="font-mono text-xs font-semibold">{field.name}</dt>
                              <dd className="break-all">{field.value}</dd>
                            </div>
                          ))}
                        </dl>
                      )}
                      {item.classification && <p className="mt-4 font-semibold">{item.classification}</p>}
                    </dd>
                  </div>
                ))}
              </dl>
              {headerMode ? (
                <p className="mt-3 text-sm leading-6">Header and error-page signals are clues, not proof of the precise access-control rule. No full article text or raw error body is displayed.</p>
              ) : !result && <p className="mt-3 text-sm">The source could not be checked; this does not establish that readings are unavailable.</p>}
            </section>
          )}
          {result && (
            <section aria-labelledby="source-result" className="mt-8">
              <h2 id="source-result" className={ebGaramond.className + " text-[32px]"}>Source results</h2>
              <p className="mt-2 text-sm leading-6 text-[#5F4A4F]">{result.posts.length} recognized {result.posts.length === 1 ? "entry" : "entries"} for {date}. {result.unmatched > 0 ? result.unmatched + " returned entries could not be classified. " : ""}{result.truncated ? "Result may be incomplete (request limit reached)." : ""}</p>
              {result.posts.length === 0 && <p className="mt-4 border border-[#E6DADC] bg-white p-5">No matching reading structure was detected. The date, source category, or article format may require review.</p>}
              <div className="mt-5 space-y-5">
                {result.posts.map((post) => (
                  <article key={post.id} className="border border-[#E6DADC] border-t-4 border-t-[#890022] bg-white p-5 sm:p-7">
                    <h3 className={ebGaramond.className + " text-[27px]"}>Source post {post.id}</h3>
                    <p className="mt-2 text-sm text-[#5F4A4F]">Liturgical color detected: {post.colors.length ? post.colors.join(" / ") : "Not detected — review required"}</p>
                    <p className="mt-2 text-sm font-semibold">{post.hasCoreSections ? "Core reading references detected" : "Incomplete or unfamiliar structure — review required"}</p>
                    <dl lang="tl" className="mt-5 divide-y divide-[#E6DADC] border-y border-[#E6DADC]">
                      {post.sections.map((section, index) => (
                        <div key={index} className="py-4">
                          <dt className="text-xs font-bold tracking-wide text-[#890022]">{section.name}</dt>
                          <dd className="mt-2 text-[16px] leading-7">{section.reference ?? (section.name === "PANALANGIN NG BAYAN" ? "May natukoy na seksiyon." : "Kailangang suriin ang sanggunian.")}</dd>
                        </div>
                      ))}
                    </dl>
                    <p className="mt-4 text-xs leading-6 text-[#5F4A4F]">Source: {SOURCE_NAME}. Section detection is not verification of the full readings or diocesan precedence. No article HTML or media is rendered.</p>
                  </article>
                ))}
              </div>
            </section>
          )}
          <p className="mt-10 border-t border-[#E6DADC] pt-5 text-sm leading-6 text-[#5F4A4F]">Design and integration test only. Not for liturgical use. Diagnostics are uncached during troubleshooting; no Supabase storage or full-text republication has been enabled.</p>
        </main>
        <RegistryFooter />
      </div>
    </PublicMaintenanceGate>
  );
}
