import Link from "next/link";
import { ebGaramond } from "@/app/fonts";

export function RegistryFooter({
  label: _label,
}: {
  label?: string;
}) {
  return (
    <footer className="bg-[#FBF9F9] text-[#1E1114]">
      <div className="mx-auto flex w-full max-w-[1120px] flex-col gap-7 px-6 py-8 sm:px-8 md:flex-row md:items-start md:justify-between lg:px-0">
        <div>
          <p className={`${ebGaramond.className} text-[18px] font-semibold not-italic leading-6`}>
            Diocesan Commission on Worship and Liturgy
          </p>
          <p className="mt-1 text-[14px] leading-5 text-[#5F4A4F]">
            Roman Catholic Diocese of Kalookan
          </p>
          <p className="mt-1 text-[14px] leading-5 text-[#5F4A4F]">
            Registry questions:{" "}
            <a
              href="mailto:help@cowl-dok.online"
              className="text-[#0B5C5A] underline underline-offset-3 transition-colors hover:text-[#084644] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0B5C5A]/30"
            >
              help@cowl-dok.online
            </a>
          </p>
        </div>

        <nav
          aria-label="Footer navigation"
          className="flex flex-wrap gap-x-7 gap-y-3 text-[14px] text-[#5F4A4F]"
        >
          <Link href="/how-it-works" className="text-[#0B5C5A] underline underline-offset-3 focus-visible:outline focus-visible:outline-2">How the registry works</Link>
          <Link href="/privacy" className="text-[#0B5C5A] underline underline-offset-3 transition-colors hover:text-[#084644] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0B5C5A]/30">
            Privacy Policy
          </Link>
          <Link href="/terms" className="text-[#0B5C5A] underline underline-offset-3 transition-colors hover:text-[#084644] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0B5C5A]/30">
            Terms &amp; Conditions
          </Link>
          <Link href="/admin" className="text-[#0B5C5A] underline underline-offset-3 transition-colors hover:text-[#084644] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0B5C5A]/30">
            Admin sign-in
          </Link>
        </nav>
      </div>
    </footer>
  );
}