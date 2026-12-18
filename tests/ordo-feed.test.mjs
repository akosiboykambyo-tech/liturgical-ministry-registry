// Node 24+; deliberately synthetic data, not liturgical texts.
import test from "node:test";
import assert from "node:assert/strict";
import {
  ORDO_FIELDS, blankOrdoEntry, ordoMonthDates, validOrdoDate, readOrdoCsvCells,
  validateOrdoBatch, entryFor, variantsFor, ordoSections, mayPublishOrdo,
} from "../lib/ordo-feed.ts";
const fixture=(date="2027-01-01",language="en",variant="day")=>({
  ...blankOrdoEntry(date,language),variant,
  celebration:"Synthetic test",season:"Ordinary Time",color:"green",rank:"Weekday",
  first_reference:"Test 1",first_text:"  Synthetic first line.\r\nNext line.  ",
  psalm_reference:"Test 2",psalm_response:" Synthetic response. ",psalm_text:"Line 1\nLine 2",
  second_reference:"",second_text:"",
  acclamation_reference:"Test 3",acclamation_text:"Synthetic acclamation",
  gospel_reference:"Test 4",gospel_text:"Synthetic gospel",
  prayer_of_the_faithful:"Synthetic petition\nResponse",source:"Internal test fixture",local_note:"  Synthetic note\n",
});
test("template generates valid dates, including leap years",()=>{
  assert.equal(ordoMonthDates("2028-02").length,29);
  assert.equal(ordoMonthDates("2027-02").length,28);
  assert.equal(ordoMonthDates("2027-13").length,0);
  assert.equal(validOrdoDate("2028-02-29"),true);
  for(const bad of ["2027-02-29","2027-04-31","2027-13-01","2027-01-32","1900-01-01","2027-1-1","2027-01-01T00:00:00Z"])
    assert.equal(validOrdoDate(bad),false);
});
test("contract accepts exact CSV header and multiline cells without changing passage text",()=>{
  const row=fixture();
  const cells=[Array.from(ORDO_FIELDS),ORDO_FIELDS.map(f=>row[f])];
  const result=readOrdoCsvCells(cells);
  assert.deepEqual(result,{rows:[row],issues:[]});
  assert.deepEqual(validateOrdoBatch(result.rows),{rows:[row],issues:[]});
});
test("CSV rejects malformed header, missing or extra cells, oversized and empty batches",()=>{
  const row=fixture(), line=ORDO_FIELDS.map(f=>row[f]), header=Array.from(ORDO_FIELDS);
  for(const cells of [[],[header], [header.slice(1),line],[header,line.slice(1)],[header,[...line,"extra"]],[header,...Array(251).fill(line)]])
    assert.ok(readOrdoCsvCells(cells).issues.length);
});
test("duplicate dates allowed across distinct languages and variants; normalized duplicates rejected atomically",()=>{
  const a=fixture(), b=fixture("2027-01-01","tl"), c=fixture("2027-01-01","en","vigil");
  assert.equal(validateOrdoBatch([a,b,c]).rows.length,3);
  const dup=validateOrdoBatch([a,{...a,variant:" DAY ",language:" EN "}]);
  assert.equal(dup.rows.length,0);
  assert.ok(dup.issues.some(i=>i.row===3&&i.message.includes("Duplicate")));
});
test("server validation fails the entire batch on malformed records",()=>{
  const a=fixture();
  for(const bad of [{...a,extra:"x"},{...a,first_text:null},{...a,date:"2027-02-30"},{...a,source:" "},
      {...a,language:"xx"},{...a,season:"unknown"},{...a,color:"unknown"},{...a,rank:"unknown"},
      {...a,variant:"<script>"},{...a,second_text:"orphan text"},{...a,gospel_reference:""},
      {...a,psalm_text:"x".repeat(25001)},{...a,psalm_response:"bad\0"},{...a,first_text:"\ud800"},
      {...a,first_reference:"x".repeat(501)}]){
    const result=validateOrdoBatch([a,bad]);
    assert.equal(result.rows.length,0);
    assert.ok(result.issues.length);
  }
  assert.ok(validateOrdoBatch({}).issues.length);
  assert.ok(validateOrdoBatch([]).issues.length);
});
test("selection never mixes languages, dates or variants",()=>{
  const a=fixture(),b=fixture("2027-01-01","tl","vigil"),c=fixture("2027-01-02","tl","day");
  assert.equal(entryFor([a,b,c],a.date,"en","day"),a);
  assert.equal(entryFor([a,b,c],a.date,"tl","day"),undefined);
  assert.equal(entryFor([a,b,c],a.date,"en","vigil"),undefined);
  assert.equal(entryFor([a,b,c],a.date,"tl","vigil"),b);
  assert.deepEqual(variantsFor([c,b,a],a.date),["day","vigil"]);
});
test("calendar and print sections retain the full supplied content, including psalm and optional texts",()=>{
  const row=fixture(),sections=ordoSections(row);
  assert.deepEqual(sections.map(s=>s.key),["first","psalm-response","psalm","acclamation","gospel","prayer"]);
  assert.deepEqual(sections.map(s=>s.text),[row.first_text,row.psalm_response,row.psalm_text,row.acclamation_text,row.gospel_text,row.prayer_of_the_faithful]);
  assert.equal(ordoSections(fixture("2027-01-01","tl"))[0].heading,"Unang Pagbasa");
});
test("publication authorization allows explicitly configured existing account IDs only, fail closed",()=>{
  const a="00000000-0000-4000-8000-000000000001",b="00000000-0000-4000-8000-000000000002";
  assert.equal(mayPublishOrdo(a,a),true);
  assert.equal(mayPublishOrdo(a,b+", "+a),true);
  for(const config of [undefined,"","*",b,a+",",a+",bad","authenticated"])
    assert.equal(mayPublishOrdo(a,config),false);
  assert.equal(mayPublishOrdo("not-a-uuid",a),false);
});
