import Papa from "papaparse";
import { canonicalParish } from "./parish-normalization";
import { normalizeApprovedMinistries } from "./registration-ministry-validation";

export const MAX_CSV_BYTES = 2 * 1024 * 1024;
export const MAX_CSV_ROWS = 3000;
export const CSV_CHUNK_SIZE = 100;

export function parseRegistryCsv(bytes: Uint8Array, serviceYear: number) {
  if (!Number.isInteger(serviceYear) || serviceYear < 2000 || serviceYear > 2100)
    throw new Error("Select a valid service year.");
  if (bytes.length === 0 || bytes.length > MAX_CSV_BYTES || bytes.includes(0))
    throw new Error("CSV must be nonempty, at most 2 MiB, and contain no NUL bytes.");
  const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  const parsed = Papa.parse<string[]>(text, { delimiter: ",", header: false, skipEmptyLines: false });
  if (parsed.errors.length) throw new Error("Malformed CSV. Correct the file before submitting.");
  const records = parsed.data;
  // Papa emits an extra empty record after a final newline. Remove only that
  // terminator; blank records inside the file remain durable rejected rows.
  if (/(?:\r\n|\r|\n)$/.test(text) && records.at(-1)?.length === 1 && records.at(-1)?.[0] === "") records.pop();
  const header = records.shift()?.map(h => h.trim().toLowerCase().replace(/\s+/g, "_"));
  const required = ["first_name", "last_name", "parish", "ministry"];
  if (!header || header.length !== 4 || new Set(header).size !== 4 || required.some(h => !header.includes(h)))
    throw new Error("Use the current four-column template: First Name, Last Name, Parish, Ministry.");
  if (!records.length || records.length > MAX_CSV_ROWS) throw new Error("CSV must contain 1–3,000 source records.");
  const col = (name: string) => header.indexOf(name);
  return records.map(record => {
    if (record.some(v => new TextEncoder().encode(v).length > 4096))
      throw new Error("A CSV field exceeds 4 KiB.");
    // Malformed width and unknown values become explicit invalid-registration
    // outcomes in the server ledger, not dropped rows or guessed mappings.
    const shape = record.length === 4;
    const get = (name: string) => (record[col(name)] ?? "").trim();
    const ministry = normalizeApprovedMinistries(get("ministry").split(/[;,/]+/).map(s => s.trim()).filter(Boolean));
    return {
      first_name: shape ? get("first_name") : "",
      last_name: shape ? get("last_name") : "",
      parish: shape ? canonicalParish(get("parish")) ?? "" : "",
      ministries: shape && ministry.valid ? ministry.ministries : [],
      service_year: serviceYear,
      notes: null,
    };
  });
}
