"use client";

import { type ComponentProps, useEffect, useMemo, useRef, useState } from "react";
import Image from "next/image";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { ResourceNavigation } from "@/components/resource-navigation";
import { Menu, X } from "@/components/phosphor-icons";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

// A fresh document clears typed results and QR parameters together. Keep native
// link behavior for keyboard users and for opening a new tab.
function RegistryNavLink({ href, ...props }: ComponentProps<"a"> & { href: string }) {
  const pathname = usePathname();
  if (pathname === "/verify" && href === "/verify") {
    return <a href={href} {...props} />;
  }
  return <Link href={href} {...props} />;
}

type RegistryHeaderProps = {
  current?: "home" | "verify";
};

const MARQUEE_SETTING_KEY = "public_marquee";
const DEFAULT_MARQUEE_TEXT =
  "ROMAN CATHOLIC DIOCESE OF KALOOKAN · Diocesan Commission on Worship & Liturgy";

type PublicMarqueeSetting = {
  enabled: boolean;
  text: string;
  expires_at: string | null;
};

function normalizeMarqueeSetting(value: unknown): PublicMarqueeSetting {
  if (!value || typeof value !== "object") {
    return { enabled: true, text: DEFAULT_MARQUEE_TEXT, expires_at: null };
  }

  const record = value as Record<string, unknown>;
  return {
    enabled: record.enabled !== false,
    text:
      typeof record.text === "string" && record.text.trim()
        ? record.text.trim()
        : DEFAULT_MARQUEE_TEXT,
    expires_at:
      typeof record.expires_at === "string" && record.expires_at
        ? record.expires_at
        : null,
  };
}

export function RegistryHeader({ current }: RegistryHeaderProps) {
  const pathname = usePathname();
  const [marquee, setMarquee] = useState<PublicMarqueeSetting>({
    enabled: true,
    text: DEFAULT_MARQUEE_TEXT,
    expires_at: null,
  });
  const [dismissed, setDismissed] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const [marqueePaused, setMarqueePaused] = useState(false);
  useEffect(() => { setMenuOpen(false); }, [pathname]);
  // The maintenance gate may mount the destination after Next has tried to scroll.
  useEffect(() => {
    if (current !== "home" || window.location.hash !== "#commission") return;
    const frame = requestAnimationFrame(() => {
      if (window.location.hash !== "#commission") return;
      const section = document.getElementById("commission");
      section?.focus({ preventScroll: true });
      section?.scrollIntoView();
    });
    return () => cancelAnimationFrame(frame);
  }, [current]);
  const menuButton = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (!menuOpen) return;
    const close = (event: KeyboardEvent) => {
      if (event.key === "Escape") { setMenuOpen(false); menuButton.current?.focus(); }
    };
    document.addEventListener("keydown", close);
    return () => document.removeEventListener("keydown", close);
  }, [menuOpen]);
  const links = [
    { href: "/", label: "Home", active: current === "home" || pathname === "/" },
    { href: "/#commission", label: "The Commission", active: false },
    { href: "/verify", label: "Ministry Registry", active: current === "verify" || pathname === "/verify" },
    { href: "/report", label: "Inquiries", active: pathname === "/report" },
  ];


  useEffect(() => {
    let cancelled = false;

    const load = async () => {
      const supabase = getSupabaseBrowserClient();
      const { data, error } = await supabase
        .from("system_settings")
        .select("value")
        .eq("key", MARQUEE_SETTING_KEY)
        .maybeSingle();

      if (cancelled || error || !data) return;
      setMarquee(normalizeMarqueeSetting(data.value));
    };

    void load();
    return () => {
      cancelled = true;
    };
  }, []);

  const noticeKey = useMemo(
    () => `public-notice:${marquee.text}:${marquee.expires_at ?? "none"}`,
    [marquee.text, marquee.expires_at]
  );

  useEffect(() => {
    try {
      setDismissed(window.localStorage.getItem(noticeKey) === "dismissed");
    } catch {
      setDismissed(false);
    }
  }, [noticeKey]);

  const expired =
    marquee.expires_at !== null &&
    Number.isFinite(Date.parse(marquee.expires_at)) &&
    Date.now() >= Date.parse(marquee.expires_at);

  const showNotice = marquee.enabled && !expired && !dismissed;

  const dismissNotice = () => {
    setDismissed(true);
    try {
      window.localStorage.setItem(noticeKey, "dismissed");
    } catch {
      // Dismissal still works for the current page when storage is unavailable.
    }
  };

  const skipTarget = current === "home" || current === "verify" ? "#main" : null;
  return (
    <>
      {skipTarget && <a href={skipTarget} className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-50 focus:bg-white focus:px-4 focus:py-3 focus:text-[#0B5C5A] focus:outline focus:outline-2">Skip to content</a>}
      {showNotice && (
        <div className="bg-[#3A0010] text-white">
          <div className="mx-auto flex min-h-[44px] w-full max-w-[1120px] items-center gap-5 px-6 py-2 sm:px-8 lg:px-0">
            <div className="min-w-0 flex-1 overflow-hidden">
              <div className="registry-marquee-track flex w-max items-center" data-paused={marqueePaused}>
                {[0, 1, 2, 3].map((copy) => (
                  <p
                    key={copy}
                    className="shrink-0 pr-14 text-[14px] leading-6"
                    aria-hidden={copy > 0 ? "true" : undefined}
                  >
                    {marquee.text}
                  </p>
                ))}
              </div>
            </div>
            <button
              type="button"
              onClick={() => setMarqueePaused(value => !value)}
              aria-label={marqueePaused ? "Resume announcement" : "Pause announcement"}
              className="registry-marquee-pause shrink-0 min-h-10 px-2 text-xs font-semibold focus-visible:outline focus-visible:outline-2 focus-visible:outline-white"
            >
              {marqueePaused ? "Resume" : "Pause"}
            </button>
            <button
              type="button"
              onClick={dismissNotice}
              aria-label="Dismiss announcement"
              className="grid h-10 w-10 shrink-0 place-items-center text-white transition-opacity hover:opacity-70 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-white/80"
            >
              <X className="h-5 w-5" aria-hidden="true" />
            </button>
          </div>
        </div>
      )}

      <header className="relative z-20 border-b border-[#E6DADC] bg-[#FBF9F9]">
        <div className="mx-auto flex min-h-[96px] w-full max-w-[1280px] items-center justify-between gap-6 px-6 py-4 sm:px-8">
          <Link
            href="/"
            aria-label="COWL-DOK home"
            className="min-w-0 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#970E24]/35"
          >
            <Image
              src="/images/Asset_1.svg"
              alt="Roman Catholic Diocese of Kalookan — Diocesan Commission on Worship & Liturgy"
              width={460}
              height={120}
              priority
              className="h-auto w-[280px] max-w-[68vw] sm:w-[320px]"
            />
          </Link>

          <nav aria-label="Primary navigation" className="hidden items-center gap-4 xl:flex 2xl:gap-6">
            {links.slice(0,3).map(link => <RegistryNavLink key={link.href} href={link.href} aria-current={link.active ? "page" : undefined}
              className={`whitespace-nowrap border-b-2 py-3 text-[13px] font-semibold focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 ${link.active ? "border-[#890022] text-[#890022]" : "border-transparent text-[#0B5C5A] hover:border-[#0B5C5A]"}`}>{link.label}</RegistryNavLink>)}
            <ResourceNavigation />
            {links.slice(3).map(link => <RegistryNavLink key={link.href} href={link.href} aria-current={link.active ? "page" : undefined}
              className={`whitespace-nowrap border-b-2 py-3 text-[13px] font-semibold focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 ${link.active ? "border-[#890022] text-[#890022]" : "border-transparent text-[#0B5C5A] hover:border-[#0B5C5A]"}`}>{link.label}</RegistryNavLink>)}
          </nav>

          <button
            type="button"
            aria-label={menuOpen ? "Close navigation menu" : "Open navigation menu"}
            ref={menuButton}
            aria-expanded={menuOpen}
            aria-controls="mobile-public-navigation"
            onClick={() => setMenuOpen((value) => !value)}
            className="grid h-11 w-11 shrink-0 place-items-center focus-visible:outline focus-visible:outline-2 xl:hidden"
          >
            {menuOpen ? <X className="h-6 w-6" /> : <Menu className="h-7 w-7" />}
          </button>
        </div>

        {(
          <nav hidden={!menuOpen} id="mobile-public-navigation" aria-label="Mobile navigation" className="border-t border-[#E6DADC] px-6 py-3 xl:hidden">
            <div className="mx-auto flex max-w-[1120px] flex-col text-[15px] font-medium">
              {links.slice(0,3).map(link => <RegistryNavLink key={link.href} href={link.href} aria-current={link.active ? "page" : undefined} onClick={() => setMenuOpen(false)} className="border-b border-[#E6DADC] py-4 text-[#0B5C5A] focus-visible:outline focus-visible:outline-2">{link.label}</RegistryNavLink>)}
              <ResourceNavigation mobile onNavigate={() => setMenuOpen(false)} />
              {links.slice(3).map(link => <RegistryNavLink key={link.href} href={link.href} aria-current={link.active ? "page" : undefined} onClick={() => setMenuOpen(false)} className="border-b border-[#E6DADC] py-4 text-[#0B5C5A] focus-visible:outline focus-visible:outline-2">{link.label}</RegistryNavLink>)}
            </div>
          </nav>
        )}
      </header>

      <style jsx global>{`
        .registry-marquee-track {
          animation: registry-marquee-scroll 38s linear infinite;
          will-change: transform;
        }

        .registry-marquee-track[data-paused="true"] {
          animation-play-state: paused;
        }
        @keyframes registry-marquee-scroll {
          to {
            transform: translateX(-25%);
          }
        }

        @media (prefers-reduced-motion: reduce) {
          .registry-marquee-pause { display: none; }
          .registry-marquee-track {
            width: auto;
            animation: none;
            will-change: auto;
          }

          .registry-marquee-track p:not([aria-hidden="true"]) {
            flex-shrink: 1;
            white-space: normal;
            padding-right: 0;
          }
          .registry-marquee-track p[aria-hidden="true"] {
            display: none;
          }
        }
      `}</style>
    </>
  );
}
