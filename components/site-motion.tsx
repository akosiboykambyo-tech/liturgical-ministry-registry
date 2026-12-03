"use client";

import { useEffect, useRef, type MouseEvent as ReactMouseEvent, type ReactNode } from "react";
import { usePathname } from "next/navigation";

const PUBLIC_EXCLUSIONS = ["/admin"];
const REVEAL_SELECTOR = "main > section, main [data-motion-card='true'], footer";

function isPublicPath(pathname: string) {
  return !PUBLIC_EXCLUSIONS.some(prefix => pathname === prefix || pathname.startsWith(`${prefix}/`));
}

export function SiteMotion({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const rootRef = useRef<HTMLDivElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const publicRoute = isPublicPath(pathname);

  // Let Next.js and the browser restore navigation/history scroll positions.
  useEffect(() => {
    function clearPending() {
      document.documentElement.removeAttribute("data-route-pending");
      if (timer.current !== null) clearTimeout(timer.current);
      timer.current = null;
    }
    clearPending();
    window.addEventListener("pageshow", clearPending);
    window.addEventListener("popstate", clearPending);
    return () => {
      window.removeEventListener("pageshow", clearPending);
      window.removeEventListener("popstate", clearPending);
      clearPending();
    };
  }, [pathname]);

  useEffect(() => {
    const root = rootRef.current;
    if (!publicRoute || !root || typeof IntersectionObserver === "undefined") return;
    const media = window.matchMedia("(prefers-reduced-motion: reduce)");
    const tracked = new WeakSet<HTMLElement>();
    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        const element = entry.target as HTMLElement;
        observer.unobserve(element);
        if (!media.matches && !element.matches(":focus-within")) element.setAttribute("data-motion-entered", "true");
      }
    }, { threshold: 0 });

    // Never pre-hide content; observation only adds optional visual polish.
    function register(scope: HTMLElement) {
      const candidates = [
        ...(scope.matches(REVEAL_SELECTOR) ? [scope] : []),
        ...Array.from(scope.querySelectorAll<HTMLElement>(REVEAL_SELECTOR)),
      ];
      for (const element of candidates) {
        if (tracked.has(element) || element.closest("[data-motion-ignore='true'], [hidden]")) continue;
        tracked.add(element);
        const rect = element.getBoundingClientRect();
        if (rect.height > 0 && rect.bottom > 0 && rect.top < window.innerHeight) continue;
        if (!media.matches) observer.observe(element);
      }
    }
    register(root);
    const mutations = new MutationObserver(records => {
      for (const record of records) {
        for (const node of Array.from(record.addedNodes)) {
          if (node instanceof HTMLElement) register(node);
        }
        for (const node of Array.from(record.removedNodes)) {
          if (!(node instanceof HTMLElement)) continue;
          observer.unobserve(node);
          node.querySelectorAll(REVEAL_SELECTOR).forEach(element => observer.unobserve(element));
        }
      }
    });
    mutations.observe(root, { childList: true, subtree: true });
    const onPreferenceChange = () => {
      if (media.matches) {
        observer.disconnect();
        root.querySelectorAll("[data-motion-entered]").forEach(element => element.removeAttribute("data-motion-entered"));
      }
      // Do not replay existing reveals when motion is re-enabled.
    };
    media.addEventListener("change", onPreferenceChange);
    return () => {
      observer.disconnect();
      mutations.disconnect();
      media.removeEventListener("change", onPreferenceChange);
    };
  }, [pathname, publicRoute]);

  function handleClick(event: ReactMouseEvent<HTMLDivElement>) {
    if (!publicRoute || event.defaultPrevented || event.button !== 0) return;
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const target = event.target instanceof Element ? event.target : null;
    const anchor = target?.closest<HTMLAnchorElement>("a[href]");
    if (!anchor || (anchor.target && anchor.target !== "_self") || anchor.hasAttribute("download")) return;
    const destination = new URL(anchor.href, window.location.href);
    if (destination.origin !== window.location.origin || destination.pathname === window.location.pathname) return;
    document.documentElement.setAttribute("data-route-pending", "true");
    if (timer.current !== null) clearTimeout(timer.current);
    timer.current = setTimeout(() => {
      document.documentElement.removeAttribute("data-route-pending");
      timer.current = null;
    }, 900);
  }

  if (!publicRoute) return <>{children}</>;
  return (
    <div key={pathname} ref={rootRef} className="public-page-motion" onClickCapture={handleClick}>
      {children}
    </div>
  );
}
