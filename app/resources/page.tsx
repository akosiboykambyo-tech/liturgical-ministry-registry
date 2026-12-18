import Link from "next/link";
import type { Metadata } from "next";
import { RegistryHeader } from "@/components/registry-header";
import { RegistryFooter } from "@/components/registry-footer";
import { PublicMaintenanceGate } from "@/components/public-maintenance-gate";
import { CalendarDots, FileText, ArrowRight } from "@/components/phosphor-icons";
import { ebGaramond } from "@/app/fonts";

export const metadata:Metadata={title:"Resources | Diocese of Kalookan",description:"Calendar of activities and bilingual Ordo.",robots:{index:false,follow:false}};
const resources=[
  {href:"/calendar",title:"Calendar of Activities",description:"Diocesan, commission, ministry and parish schedules throughout the year.",Icon:CalendarDots,action:"Open calendar",notice:null},
  {href:"/ordo",title:"Bilingual Ordo",description:"Daily liturgical references and readings in Filipino and English, with print access.",Icon:FileText,action:"Open Ordo",notice:"Preview · not an official published Ordo"},
];
export default function ResourcesPage(){
  return <PublicMaintenanceGate><div className="min-h-screen bg-[#FBF9F9] text-[#1E1114]">
    <RegistryHeader current="resources"/>
    <main className="mx-auto w-full max-w-[1120px] px-6 py-12 sm:px-8 sm:py-16">
      <p className="text-xs font-semibold uppercase tracking-[0.14em] text-[#890022]">Diocesan Commission on Worship &amp; Liturgy</p>
      <h1 className={ebGaramond.className+" mt-2 text-[44px] font-medium leading-tight sm:text-[56px]"}>Resources</h1>
      <div className="mt-7 grid gap-5 sm:grid-cols-2">
        {resources.map(({href,title,description,Icon,action,notice})=><Link key={href} href={href} className="group flex min-w-0 flex-col border border-[#E6DADC] bg-white p-6 shadow-[0_12px_24px_-20px_rgba(58,0,16,0.4)] transition-colors hover:border-[#890022] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] motion-reduce:transition-none sm:p-8">
          <Icon className="h-8 w-8 text-[#890022]" aria-hidden="true"/>
          <h2 className={ebGaramond.className+" mt-5 text-3xl font-medium"}>{title}</h2>
          <p className="mt-2 max-w-sm text-[15px] leading-7 text-[#5F4A4F]">{description}</p>
          {notice&&<p className="mt-3 text-xs font-medium text-[#5F4A4F]">{notice}</p>}
          <span className="mt-auto pt-6 flex items-center gap-2 text-sm font-semibold text-[#890022]">{action}<ArrowRight className="h-4 w-4" aria-hidden="true"/></span>
        </Link>)}
      </div>
    </main><RegistryFooter/>
  </div></PublicMaintenanceGate>;
}
