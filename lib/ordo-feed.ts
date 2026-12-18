/** One CSV contract shared by the upload screen, save endpoint, calendar and print view. */
export const ORDO_FIELDS = [
  "date", "variant", "language", "celebration", "season", "color", "rank",
  "first_reference", "first_text", "psalm_reference", "psalm_response", "psalm_text",
  "second_reference", "second_text", "acclamation_reference", "acclamation_text",
  "gospel_reference", "gospel_text", "prayer_of_the_faithful", "source", "local_note",
] as const;
export type OrdoField = (typeof ORDO_FIELDS)[number];
export type OrdoEntry = Record<OrdoField,string>;
export type OrdoLanguage = "en" | "tl";
export const ORDO_COLORS = ["green","violet","white","red","rose","black","gold"];
export const ORDO_SEASONS = ["Advent","Christmas","Lent","Paschal Triduum","Easter","Ordinary Time"];
export const ORDO_RANKS = ["Weekday","Sunday","Optional Memorial","Memorial","Feast","Solemnity","Other"];
export const ORDO_MAX_ROWS = 250;
export const ORDO_MAX_CSV_BYTES = 3 * 1024 * 1024;
export const ORDO_MAX_REQUEST_BYTES = 4 * 1024 * 1024;
const required: OrdoField[] = ["date","variant","language","celebration","season","color","rank","first_reference","psalm_reference","gospel_reference","source"];
const longFields: OrdoField[] = ["first_text","psalm_response","psalm_text","second_text","acclamation_text","gospel_text","prayer_of_the_faithful","local_note"];
export type OrdoIssue = { row: number; message: string };

export function validOrdoDate(value: string): boolean {
  if (!/^20\d{2}-\d{2}-\d{2}$/.test(value)) return false;
  const time = Date.parse(value+"T00:00:00.000Z");
  return Number.isFinite(time) && new Date(time).toISOString().slice(0,10)===value;
}
export function validOrdoMonth(value: string): boolean { return /^20\d{2}-(0[1-9]|1[0-2])$/.test(value); }
export function ordoMonthDates(month: string): string[] {
  if (!validOrdoMonth(month)) return [];
  const [y,m] = month.split("-").map(Number);
  return Array.from({length:new Date(Date.UTC(y,m,0)).getUTCDate()},(_,i)=>month+"-"+String(i+1).padStart(2,"0"));
}
export function blankOrdoEntry(date:string, language:OrdoLanguage="tl"): OrdoEntry {
  const row={} as OrdoEntry;
  ORDO_FIELDS.forEach(f=>{row[f]="";}); row.date=date; row.variant="day"; row.language=language; return row;
}
export function ordoKey(row:OrdoEntry):string { return [row.date,row.variant,row.language].join("|"); }
export function readOrdoCsvCells(cells: unknown): { rows: OrdoEntry[]; issues: OrdoIssue[] } {
  if (!Array.isArray(cells) || !Array.isArray(cells[0])) return {rows:[],issues:[{row:1,message:"CSV header missing."}]};
  const header=cells[0] as unknown[];
  if (header.length!==ORDO_FIELDS.length || ORDO_FIELDS.some((field,i)=>typeof header[i]!=="string" || (header[i] as string).replace(/^\uFEFF/,"").trim()!==field)) {
    return {rows:[],issues:[{row:1,message:"Column names or order do not match the template."}]};
  }
  const input=cells.slice(1);
  if (!input.length || input.length>ORDO_MAX_ROWS) return { rows:[],issues:[{row:1,message:"Use 1–250 entries per upload."}] };
  const rows:OrdoEntry[]=[],issues:OrdoIssue[]=[];
  input.forEach((line,i)=>{
    if (!Array.isArray(line)||line.length!==ORDO_FIELDS.length||line.some(x=>typeof x!=="string")) {
      issues.push({row:i+2,message:"Wrong number of columns."}); return;
    }
    const row={} as OrdoEntry; ORDO_FIELDS.forEach((f,j)=>{row[f]=line[j];}); rows.push(row);
  });
  return issues.length?{rows:[],issues}:{rows,issues};
}
export function validateOrdoBatch(input:unknown): { rows:OrdoEntry[]; issues:OrdoIssue[] } {
  if (!Array.isArray(input)||!input.length||input.length>ORDO_MAX_ROWS)
    return {rows:[],issues:[{row:1,message:"Use 1–250 entries per upload."}]};
  const rows:OrdoEntry[]=[],issues:OrdoIssue[]=[];
  const keys=new Set<string>();
  input.forEach((value,i)=>{
    const rowNum=i+2;
    const flag=(message:string)=>issues.push({row:rowNum,message});
    if (!value||typeof value!=="object"||Array.isArray(value)||Object.keys(value).length!==ORDO_FIELDS.length||
        ORDO_FIELDS.some(f=>!Object.prototype.hasOwnProperty.call(value,f)||typeof (value as OrdoEntry)[f]!=="string")){
      flag("Invalid entry columns."); return;
    }
    const source=value as OrdoEntry;
    const row={} as OrdoEntry;
    for (const field of ORDO_FIELDS) {
      const text=source[field];
      if (text.includes("\0") || /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(^|[^\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(text))
        flag(field+" contains invalid characters.");
      if (text.length>(longFields.includes(field)?25000:500)) flag(field+" exceeds its length limit.");
      // Preserve reading, psalm, prayer and note text byte-for-byte; normalize only metadata.
      row[field]=longFields.includes(field)?text:text.trim();
    }
    row.variant=row.variant.toLowerCase();
    row.language=row.language.toLowerCase();
    row.color=row.color.toLowerCase();
    for(const field of required) if(!row[field].trim())flag(field+" is required.");
    if(!validOrdoDate(row.date))flag("Date must be YYYY-MM-DD (2000–2099).");
    if(!/^[a-z0-9][a-z0-9_-]{0,63}$/.test(row.variant))flag("Use a short Mass variant identifier, e.g. day or vigil.");
    if(!["en","tl"].includes(row.language))flag("Language must be en or tl.");
    if(!ORDO_COLORS.includes(row.color))flag("Unknown liturgical color.");
    if(!ORDO_SEASONS.includes(row.season))flag("Unknown liturgical season.");
    if(!ORDO_RANKS.includes(row.rank))flag("Unknown liturgical rank.");
    if(row.second_text.trim()&&!row.second_reference)flag("Second reading text requires its reference.");
    const key=ordoKey(row);
    if(keys.has(key))flag("Duplicate date + Mass variant + language.");
    keys.add(key); rows.push(row);
  });
  return issues.length?{rows:[],issues}:{rows,issues:[]};
}
export function variantsFor(rows:OrdoEntry[],date:string):string[] {
  return Array.from(new Set(rows.filter(x=>x.date===date).map(x=>x.variant))).sort((a,b)=>a==="day"?-1:b==="day"?1:a.localeCompare(b));
}
export function entryFor(rows:OrdoEntry[],date:string,language:OrdoLanguage,variant:string):OrdoEntry|undefined {
  return rows.find(row=>row.date===date&&row.language===language&&row.variant===variant);
}
export type OrdoSection={key:string;heading:string;reference:string;text?:string};
export function ordoSections(row:OrdoEntry):OrdoSection[] {
  const tl=row.language==="tl";
  const sections:OrdoSection[]=[
    {key:"first",heading:tl?"Unang Pagbasa":"First Reading",reference:row.first_reference,text:row.first_text},
    {key:"psalm-response",heading:tl?"Salmong Tugunan — Tugon":"Responsorial Psalm — Response",reference:row.psalm_reference,text:row.psalm_response},
    {key:"psalm",heading:tl?"Mga Saknong":"Psalm Verses",reference:"",text:row.psalm_text},
    {key:"second",heading:tl?"Ikalawang Pagbasa":"Second Reading",reference:row.second_reference,text:row.second_text},
    {key:"acclamation",heading:tl?"Aleluya / Pagbubunyi":"Gospel Acclamation",reference:row.acclamation_reference,text:row.acclamation_text},
    {key:"gospel",heading:tl?"Mabuting Balita":"Gospel",reference:row.gospel_reference,text:row.gospel_text},
    {key:"prayer",heading:tl?"Panalangin ng Bayan":"Prayer of the Faithful",reference:"",text:row.prayer_of_the_faithful},
  ];
  return sections.filter(s=>s.reference||s.text?.trim());
}
export function mayPublishOrdo(id:string,allowed:string|undefined):boolean {
  const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if(!allowed||!uuid.test(id))return false;
  const ids=allowed.split(",").map(s=>s.trim().toLowerCase());
  return ids.length>0&&ids.every(s=>uuid.test(s))&&ids.includes(id.toLowerCase());
}
