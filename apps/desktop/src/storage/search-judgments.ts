import { normalizeSearch, searchFields, searchTerms, type SearchField } from "../contract/search";

export type SampleMeeting = {id: string; fields: Partial<Record<SearchField, string>>};
export type Judgment = {terms: string[]; grades: Map<string, number>};
export const sampleLimit = 60;
const queryLimit = 20;

function candidates(text: string) {
  const words = normalizeSearch(text).split(/[\p{P}\p{S}\p{C}\s]+/u)
    .filter(word => /\p{L}/u.test(word) && [...word].length >= 2);
  return [words.slice(0, 16).join(" "), ...words].map(candidate => [...candidate].slice(0, 48).join("").trim());
}

export function makeJudgments(samples: SampleMeeting[]): Judgment[] {
  const seen = new Set<string>();
  const judgments: Judgment[] = [];
  for (const sample of samples) {
    for (const field of searchFields) {
      const text = sample.fields[field];
      if (!text) continue;
      const query = candidates(text).find(candidate => candidate && !seen.has(candidate));
      if (!query) continue;
      seen.add(query);
      const terms = searchTerms(query);
      const grades = new Map([[sample.id, 3]]);
      for (const other of samples) {
        if (other.id === sample.id) continue;
        if (Object.values(other.fields).some(value => value.includes(query))) grades.set(other.id, 2);
        if (grades.size === 5) break;
      }
      judgments.push({terms, grades});
      if (judgments.length === queryLimit) return judgments;
    }
  }
  return judgments;
}

export function judgmentFingerprint(judgments: Judgment[]) {
  const data = judgments.map(({terms, grades}) => [terms, [...grades]]);
  return new Bun.CryptoHasher("sha256").update(JSON.stringify(data)).digest("hex");
}
