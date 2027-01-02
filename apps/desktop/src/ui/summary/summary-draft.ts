export function summaryDraftBody(raw:string) {
  try {
    const value:unknown=JSON.parse(raw);
    if (value && typeof value==="object" && "body" in value && typeof value.body==="string") return value.body;
  } catch {}
  return raw;
}
