export const defaultWeights = {
  title: 10, event: 4, labels: 4, participants: 4, summary: 2, note: 2, canvas: 2, transcript: 1, image: 1,
};

export type SearchWeights = typeof defaultWeights;
export type SearchField = keyof SearchWeights;
export const searchFields = Object.keys(defaultWeights) as SearchField[];
export type SearchPreferences = {customRanking: boolean; searchWeights: SearchWeights};
export type ProjectFilter = {project?: string; projects?: string[]};
export const searchFacetLimit = 32;
export type TagLookup = {trash?: boolean} & ({query: string} | {exact: string[]});
export const defaultSearch: SearchPreferences = {customRanking: false, searchWeights: defaultWeights};

export function checkedWeights(value: unknown): SearchWeights {
  if (!value || typeof value !== "object") return {...defaultWeights};
  const weights = {...defaultWeights};
  for (const field of searchFields) {
    if (field === "labels" && !Object.hasOwn(value, field)) continue;
    const weight = (value as SearchWeights)[field];
    if (!Number.isInteger(weight) || weight < 0 || weight > 10) return {...defaultWeights};
    weights[field] = weight;
  }
  return Object.values(weights).some(Boolean) ? weights : {...defaultWeights};
}

export function normalizeSearch(text: string) {
  return text.normalize("NFKC").toLowerCase();
}

export function searchTerms(query: string) {
  const terms = [...new Set(normalizeSearch(query).split(/\s+/).filter(Boolean))];
  if (terms.length > 16) throw new Error("検索語は16個以内にしてください。");
  return terms;
}
