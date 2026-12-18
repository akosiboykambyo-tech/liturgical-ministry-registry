import type { Metadata } from "next";
import Link from "next/link";
import { ebGaramond } from "@/app/fonts";
import { OrdoNativePrintButton } from "@/components/ordo-print-trigger";
import { PublicMaintenanceGate } from "@/components/public-maintenance-gate";
import { type ReadingLanguage } from "@/lib/ordo-reading-data";
import { entryFor, variantsFor, validOrdoDate } from "@/lib/ordo-feed";
import { createOrdoPrintDocument } from "@/lib/ordo-print-document";
import { getOrdoDay } from "@/lib/ordo-feed-server";
import "./print.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Printable Mass Readings (Preview) | COWL-DOK",
  description:
    "A print-friendly COWL-DOK Ordo readings sheet. This preview is not an official published liturgical text.",
  robots: { index: false, follow: false },
};

type QueryValue = string | string[] | undefined;
type Props = {
  searchParams: Promise<{
    date?: QueryValue;
    lang?: QueryValue;
    variant?: QueryValue;
  }>;
};

function first(value: QueryValue): string {
  return typeof value === "string"
    ? value
    : Array.isArray(value) ? value[0] ?? "" : "";
}

export default async function OrdoPrintPage({ searchParams }: Props) {
  const params = await searchParams;
  const date = first(params.date);
  const lang=first(params.lang);
  const language: ReadingLanguage = lang === "tl" ? "tl" : "en";


  if (!validOrdoDate(date) || (lang && lang!=="tl" && lang!=="en")) {
    return (
      <main className="mx-auto max-w-[720px] px-6 py-14 text-[#1E1114]">
        <h1 className={ebGaramond.className + " text-[36px]"}>Date unavailable</h1>
        <p className="mt-4 text-[15px] leading-7">
          Choose a valid date from the Ordo calendar before opening the print view.
        </p>
        <Link href="/ordo" className="mt-4 inline-block text-[#0B5C5A] underline">
          Return to the Ordo
        </Link>
      </main>
    );
  }

  let entries;
  try { entries=await getOrdoDay(date); }
  catch {
    return <PublicMaintenanceGate><main className="mx-auto max-w-[720px] px-6 py-14">
      <h1 className={ebGaramond.className+" text-[36px]"}>{language==="tl"?"Hindi makuha ang Ordo":"Ordo feed unavailable"}</h1>
      <Link href="/ordo" className="mt-4 inline-block underline">{language==="tl"?"Bumalik sa Ordo":"Back to the Ordo"}</Link>
    </main></PublicMaintenanceGate>;
  }
  const selectedVariant=first(params.variant)||variantsFor(entries,date)[0]||"";
  const entry=entryFor(entries,date,language,selectedVariant);
  const tl=language==="tl";
  // Backward-compatible direct links; the calendar itself prints without navigating.
  return (
    <PublicMaintenanceGate>
      <main className="mx-auto max-w-[720px] px-6 py-14 text-[#1E1114]" lang={language}>
        <Link href="/ordo" className="inline-block text-[#0B5C5A] underline">{tl?"Bumalik sa Ordo":"Back to the Ordo"}</Link>
        <h1 className={ebGaramond.className+" mt-6 text-[36px]"}>{tl?"Mga Pagbasa sa Misa":"Daily Mass Readings"}</h1>
        {entry ? <>
          <p className="mt-3 text-[15px] leading-7">{createOrdoPrintDocument(entry).date}</p>
          <p className="mt-3 text-[15px] leading-7">{tl?"Piliin ang mga setting sa print dialog.":"Choose paper and orientation in the print dialog."}</p>
          <OrdoNativePrintButton document={createOrdoPrintDocument(entry)} className="mt-6 inline-flex min-h-11 items-center justify-center gap-2 rounded-[3px] bg-[#970E24] px-5 font-semibold text-white hover:bg-[#75081B] disabled:opacity-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#970E24]"/>
        </> : <p className="mt-4 text-[15px] leading-7">{tl?"Hindi pa available ang mga pagbasa para sa napiling araw at Misa.":"Readings are not available for the selected date and Mass variant."}</p>}
      </main>
    </PublicMaintenanceGate>
  );
}
