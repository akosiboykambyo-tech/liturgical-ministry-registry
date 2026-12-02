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
type Probe = { label: string; status: string; result: DayResult | null };

async function probe(date: string, direct: boolean, compareUserAgent = false): Promise<Probe> {
  const label = compareUserAgent ? "Known post ID 6249 — supplied User-Agent" : direct ? "Known post ID 6249 — default User-Agent" : "Date-range query";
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
      headers: compareUserAgent
        ? { Accept: "application/json", "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36" }
        : { Accept: "application/json" },
    });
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

type Props = { searchParams: Promise<{ date?: string | string[]; compare?: string | string[] }> };

export default async function OrdoSourcePreview({ searchParams }: Props) {
  const query = await searchParams;
  const requested = typeof query.date === "string" ? query.date : undefined;
  const date = requested ?? defaultDate();
  const valid = validDate(date);
  let result: DayResult | null = null;
  let probes: Probe[] = [];
  let directFallback = false;
  if (valid && requested !== undefined) {
    probes = await Promise.all(date === "2026-12-05" ? [probe(date, false), probe(date, true)] : [probe(date, false)]);
    // Opt-in compatibility check only; do not use this result as an automatic
    // access workaround or a production content ingestion mechanism.
    if (date === "2026-12-05" && query.compare === "ua") {
      probes.push(await probe(date, true, true));
    }
    result = probes[0].result;
    if ((!result || result.posts.length === 0) && probes[1]?.result?.posts.length) {
      result = probes[1].result;
      directFallback = true;
    }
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
          {valid && date === "2026-12-05" && query.compare !== "ua" && (
            <Link href="/ordo/source-preview?date=2026-12-05&compare=ua" className="mt-4 inline-flex min-h-11 items-center text-sm font-semibold text-[#0B5C5A] underline underline-offset-4">
              Compare User-Agent headers (known post only)
            </Link>
          )}
          {probes.length > 0 && (
            <section aria-label="Connection diagnostics" className="mt-6 border border-[#D2B8BC] bg-white p-5">
              <h2 className="font-semibold">Connection diagnostics</h2>
              <dl className="mt-3 space-y-3 text-sm">
                {probes.map((item) => <div key={item.label}><dt className="font-semibold">{item.label}</dt><dd className="mt-1">{item.status}</dd></div>)}
              </dl>
              {!result && <p className="mt-3 text-sm">The source could not be checked; this does not establish that readings are unavailable.</p>}
              {directFallback && <p className="mt-3 text-sm">Showing the known post only. Other entries on this date have not been verified.</p>}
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
