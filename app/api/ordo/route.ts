import { NextResponse, type NextRequest } from "next/server";
import { validOrdoDate, validOrdoMonth } from "@/lib/ordo-feed";
import { getOrdoDay, getOrdoMonth } from "@/lib/ordo-feed-server";

export const dynamic="force-dynamic";
const headers={"Cache-Control":"no-store"};
export async function GET(request:NextRequest) {
  const date=request.nextUrl.searchParams.get("date"), month=request.nextUrl.searchParams.get("month");
  if((!date&&!month)||(date!==null&&month!==null)||(date&&!validOrdoDate(date))||(month&&!validOrdoMonth(month)))
    return NextResponse.json({error:"Invalid date or month."},{status:400,headers});
  try {
    return NextResponse.json(date?{entries:await getOrdoDay(date)}:{dates:await getOrdoMonth(month!)},{headers});
  } catch {
    return NextResponse.json({error:"The Ordo feed is temporarily unavailable."},{status:503,headers});
  }
}
