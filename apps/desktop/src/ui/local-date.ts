export function localDate(time?: number) {
  if (time == null) return "";
  const date = new Date(time);
  return [String(date.getFullYear()).padStart(4, "0"), String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0")].join("-");
}

export function dayBoundary(value: string, next = false) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000")) return;
  const date = new Date(`${value}T00:00`);
  if (!Number.isFinite(date.getTime()) || localDate(date.getTime()) !== value) return;
  if (next) date.setDate(date.getDate() + 1);
  return date.getTime();
}
