"use client";
import {useState} from "react";
import {Search,X,SlidersHorizontal} from "@/components/phosphor-icons";
import {MultiSelectCombobox} from "@/components/multi-select-combobox";
import {ACTIVITY_LEVELS,LEVEL_LABELS} from "@/lib/annual-calendar";

export function CalendarSearch({value,onChange,placeholder="Search activities...",name,maxLength=150}:{value:string;onChange:(v:string)=>void;placeholder?:string;name?:string;maxLength?:number}){
 return <div className="relative min-w-0">
  <Search aria-hidden="true" className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground"/>
  <input aria-label="Search activities" name={name} value={value} maxLength={maxLength} onChange={e=>onChange(e.target.value)} placeholder={placeholder} className="min-h-11 w-full border border-[#D7CACC] bg-white py-2.5 pl-10 pr-11 text-base transition-[border-color,box-shadow] placeholder:text-[#766D70] focus-visible:border-[#890022] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#890022] motion-reduce:transition-none sm:text-sm"/>
  {value&&<button type="button" aria-label="Clear search" onClick={()=>onChange("")} className="absolute right-0 top-1/2 grid h-11 w-11 -translate-y-1/2 place-items-center text-muted-foreground transition-colors hover:text-[#084644] motion-reduce:transition-none focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]"><X className="h-4 w-4" aria-hidden="true"/></button>}
 </div>;
}

export function DirectoryCombobox({options,selected,onChange,placeholder,searchPlaceholder,disabled=false,single=false}:{options:readonly {id:string;name:string}[];selected:string[];onChange:(v:string[])=>void;placeholder:string;searchPlaceholder?:string;disabled?:boolean;single?:boolean}){
 // Directory IDs are preserved; duplicate canonical names are explicitly disambiguated.
 const counts=new Map<string,number>();for(const o of options)counts.set(o.name,(counts.get(o.name)??0)+1);
 const items=options.map(o=>({id:o.id,label:counts.get(o.name)===1?o.name:o.name+" ("+o.id+")"}));
 const byLabel=new Map(items.map(o=>[o.label,o.id]));
 return <MultiSelectCombobox options={items.map(o=>o.label)} selected={items.filter(o=>selected.includes(o.id)).map(o=>o.label)} onChange={values=>onChange(values.flatMap(v=>{const id=byLabel.get(v);return id?[id]:[];}))} placeholder={placeholder} ariaLabel={placeholder} searchPlaceholder={searchPlaceholder} disabled={disabled} single={single}/>;
}

export function PublicCalendarFilters({year,month,view,levels,parishes,ministries,term,parishOptions,ministryOptions}:{year:number;month:number;view:string;levels:string[];parishes:string[];ministries:string[];term:string;parishOptions:string[];ministryOptions:string[]}){
 const [scope,setScope]=useState(levels.map(l=>LEVEL_LABELS[l as keyof typeof LEVEL_LABELS]).filter(Boolean));
 const [parish,setParish]=useState(parishes),[ministry,setMinistry]=useState(ministries),[search,setSearch]=useState(term);
 const control="min-h-11 min-w-0 w-full border border-[#D7CACC] bg-white px-3 py-2 text-base transition-colors hover:border-[#970E24] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#890022] motion-reduce:transition-none sm:text-sm";
 return <form method="get" action="/calendar" className="mt-4 border border-[#E6DADC] border-t-[3px] border-t-[#890022] bg-white" aria-label="Search and filter activities">
  <div className="flex items-center gap-2 border-b border-[#E6DADC] px-4 py-3 sm:px-5"><SlidersHorizontal className="h-4 w-4" aria-hidden="true"/><h2 className="text-sm font-semibold">Search &amp; Filters</h2></div>
  <div className="space-y-3 p-4 sm:p-5">
  <input type="hidden" name="view" value={view}/><input type="hidden" name="month" value={month}/>
  {scope.map(s=><input key={s} type="hidden" name="level" value={ACTIVITY_LEVELS.find(l=>LEVEL_LABELS[l]===s)??""}/>)}
  {parish.map(p=><input key={p} type="hidden" name="parish" value={p}/>)}
  {ministry.map(m=><input key={m} type="hidden" name="ministry" value={m}/>)}
  <CalendarSearch name="q" value={search} onChange={setSearch} placeholder="Search activity, organizer, parish or venue..."/>
  <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
   <MultiSelectCombobox options={ACTIVITY_LEVELS.map(l=>LEVEL_LABELS[l])} selected={scope} onChange={setScope} placeholder="All activity levels" searchPlaceholder="Search activity levels..."/>
   <MultiSelectCombobox options={parishOptions} selected={parish} onChange={setParish} placeholder="All parishes" searchPlaceholder="Type a parish name..."/>
   <MultiSelectCombobox options={ministryOptions} selected={ministry} onChange={setMinistry} placeholder="All ministries" searchPlaceholder="Search ministries..."/>
   <input aria-label="Calendar year" title="Calendar year" className={control} name="year" type="number" min="2000" max="2100" defaultValue={year} required/>
  </div>
  <div className="flex flex-wrap justify-end gap-2"><button type="submit" className="min-h-11 bg-[#890022] px-5 py-2 text-sm font-semibold text-white transition-colors hover:bg-[#3A0010] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] motion-reduce:transition-none">Apply filters</button></div>
  </div>
 </form>;
}
