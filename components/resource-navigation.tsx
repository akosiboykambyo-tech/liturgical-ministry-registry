"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useRef } from "react";

// Only registered public routes are linked.
const resources = [
  { href:"/how-it-works", title:"How the Registry works", description:"Search and verification guide", enabled:true },
  { href:"/ordo", title:"Liturgical Ordo", description:"", enabled:false },
  { href:"/calendar", title:"Calendar of Activities", description:"", enabled:false },
];
export function ResourceNavigation({mobile=false,onNavigate}:{mobile?:boolean;onNavigate?:()=>void}) {
  const pathname=usePathname();
  const disclosure=useRef<HTMLDetailsElement>(null);
  const summary=useRef<HTMLElement>(null);
  useEffect(()=>{if(disclosure.current)disclosure.current.open=false;},[pathname]);
  useEffect(()=>{
    const outside=(event:PointerEvent)=>{if(disclosure.current && !disclosure.current.contains(event.target as Node))disclosure.current.open=false;};
    document.addEventListener("pointerdown",outside);
    return()=>document.removeEventListener("pointerdown",outside);
  },[]);
  return <details ref={disclosure} className="relative" onKeyDown={event=>{
    if(event.key==="Escape" && disclosure.current?.open){event.stopPropagation();disclosure.current.open=false;summary.current?.focus();}
  }}>
    <summary ref={summary} className="cursor-pointer list-none whitespace-nowrap py-3 text-[13px] font-semibold text-[#0B5C5A] focus-visible:outline focus-visible:outline-2 [&::-webkit-details-marker]:hidden">
      Resources <span aria-hidden="true">⌄</span>
    </summary>
    <div className={mobile?"border-b border-[#E6DADC] pb-2":"absolute right-0 top-full z-20 w-[280px] border border-[#E6DADC] bg-[#FCFAF7] p-2 shadow-lg"}>
      {resources.map(resource=>resource.enabled?<Link key={resource.href} href={resource.href} aria-current={pathname===resource.href?"page":undefined}
        className="block p-3 text-sm text-[#0B5C5A] hover:bg-white focus-visible:outline focus-visible:outline-2" onClick={()=>{if(disclosure.current)disclosure.current.open=false;onNavigate?.();}}>
        <strong>{resource.title}</strong><small className="block text-[#604E50]">{resource.description}</small>
      </Link>:<div key={resource.href} className="p-3 text-sm text-[#604E50]"><strong>{resource.title}</strong><small className="block">Not yet published</small></div>)}
    </div>
  </details>;
}
