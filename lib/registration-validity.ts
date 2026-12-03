/**
 * Canonical date-only annual registration policy. Dates are civil days,
 * never elapsed 365-day intervals or the viewer's local timezone.
 */
export function isRegistrationDate(value: unknown): value is string {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000-")) return false;
  const parsed = new Date(value + "T00:00:00Z");
  return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
}

export function todayInManila(now = new Date()): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Manila", year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(now);
  const part = (name: string) => parts.find(p => p.type === name)?.value ?? "";
  return `${part("year")}-${part("month")}-${part("day")}`;
}

export function expirationOneYearAfter(verifiedOrRenewedDate: string): string {
  if (!isRegistrationDate(verifiedOrRenewedDate)) throw new Error("Invalid verification or renewal date.");
  const [year, month, day] = verifiedOrRenewedDate.split("-").map(Number);
  const nextYear = year + 1;
  if (nextYear > 9999) throw new Error("Expiration exceeds supported calendar range.");
  const lastDay = new Date(Date.UTC(nextYear >= 100 ? nextYear : nextYear + 400, month, 0)).getUTCDate();
  return `${String(nextYear).padStart(4, "0")}-${String(month).padStart(2, "0")}-${String(Math.min(day, lastDay)).padStart(2, "0")}`;
}

export function registrationValidity(expiration: string | null, today: string): "pending_or_unknown" | "valid" | "expired" {
  if (!isRegistrationDate(today)) throw new Error("Invalid reference date.");
  if (!isRegistrationDate(expiration)) return "pending_or_unknown";
  return today <= expiration ? "valid" : "expired";
}

export function isCurrentRegistration(status: unknown, expiration: string | null, today: string): boolean {
  return (status === "New" || status === "Renewed") && registrationValidity(expiration, today) === "valid";
}
