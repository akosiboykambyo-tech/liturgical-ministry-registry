// Date-only links deliberately share no data sources or permissions.
export function parseResourceDate(value: string|string[]|undefined): string|null {
  if (typeof value!=="string" || !/^20\d{2}-\d{2}-\d{2}$/.test(value)) return null;
  const time=Date.parse(value+"T00:00:00.000Z");
  return Number.isFinite(time)&&new Date(time).toISOString().slice(0,10)===value?value:null;
}
export function calendarForDate(value:string):string {
  const date=parseResourceDate(value);
  return date?"/calendar?"+new URLSearchParams({year:date.slice(0,4),month:String(Number(date.slice(5,7))),view:"monthly",date}).toString()+"#selected-calendar-day":"/calendar";
}
export function ordoForDate(value:string):string {
  const date=parseResourceDate(value);
  return date?"/ordo?"+new URLSearchParams({date}).toString():"/ordo";
}
