import { ordoSections, type OrdoEntry, type OrdoSection } from "./ordo-feed";

export type PrintDocument = {
  language: "en" | "tl";
  title: string;
  date: string;
  notice: string;
  sections: OrdoSection[];
  source: string[];
};

/** The calendar and legacy print link both use the same exact selected feed row. */
export function createOrdoPrintDocument(entry: OrdoEntry): PrintDocument {
  const language = entry.language;
  if (language !== "en" && language !== "tl") throw new Error("Invalid Ordo language");
  const tl = language === "tl";
  const formattedDate = new Intl.DateTimeFormat(tl ? "fil-PH" : "en-PH", {
    timeZone: "UTC", weekday: "long", year: "numeric", month: "long", day: "numeric",
  }).format(new Date(entry.date + "T00:00:00Z"));
  return {
    language,
    title: tl ? "Mga Pagbasa sa Misa" : "Daily Mass Readings",
    date: formattedDate + " · " + entry.celebration + " · " + entry.variant,
    notice: tl ? "PANIMULANG BERSYON LAMANG — Hindi pa ito opisyal na inilathalang Ordo."
      : "DESIGN PREVIEW ONLY — Not yet an officially released Ordo.",
    sections: ordoSections(entry),
    source: [(tl ? "Pinagmulan: " : "Source: ") + entry.source, ...(entry.local_note ? [entry.local_note] : [])],
  };
}
