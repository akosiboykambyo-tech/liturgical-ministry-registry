"use client";

import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { Printer } from "@/components/phosphor-icons";
import type { PrintDocument } from "@/lib/ordo-print-document";

export function OrdoNativePrintButton({ document: content, className }: {
  document: PrintDocument;
  className?: string;
}) {
  const [mounted, setMounted] = useState(false);
  const available = content.sections.length > 0;
  const ready = mounted && available;
  useEffect(() => { setMounted(true); }, []);
  useEffect(() => {
    if (!ready) return;
    document.body.classList.add("ordo-native-ready");
    return () => { document.body.classList.remove("ordo-native-ready"); };
  }, [ready]);

  return <>
    <button type="button" disabled={!ready} className={className}
      onClick={() => {
        if (!ready) return;
        // The portal is already rendered from the selected record. Stay on this page.
        // Preserve the user gesture; leave page size and pagination to the print dialog.
        document.body.classList.add("ordo-native-ready");
        window.print();
      }}>
      <Printer className="h-[18px] w-[18px]" aria-hidden="true" />
      {content.language === "tl" ? "I-print / I-save bilang PDF" : "Print / Save as PDF"}
    </button>
    {ready && createPortal(
      <article className="ordo-native-print" lang={content.language}>
        <header className="ordo-native-header">
          <img className="ordo-native-logo" src="/images/Asset_1.svg"
            alt="Diocese of Kalookan · Commission on Worship and Liturgy" loading="eager"/>
          <h1 className="ordo-native-title">{content.title}</h1>
          <p className="ordo-native-date">{content.date}</p>
          <p className="ordo-native-notice">{content.notice}</p>
        </header>
        {content.sections.map(section => (
          <section className="ordo-native-reading" key={section.key}>
            <h2 className="ordo-native-label">{section.heading}</h2>
            {section.reference && <p className="ordo-native-reference">{section.reference}</p>}
            {section.text && <p className="ordo-native-copy">{section.text}</p>}
          </section>
        ))}
        <footer className="ordo-native-source">
          {content.source.map((line, i) => <p key={i}>{line}</p>)}
        </footer>
      </article>, document.body)}
  </>;
}
