import type { Conversation } from "../../contract/assistant";

export type HistoryPage = {before?:number; newer:number[]; match?:number};
export const latest: HistoryPage = {newer:[]};

export function matchedPage(position?:number):HistoryPage {
  return position ? {before:position+1,newer:[],match:position} : latest;
}

export function earlierPage(page:HistoryPage, {before,last}:Pick<Conversation,"before"|"last">):HistoryPage | undefined {
  if (!before || !last) return;
  return {...page,before, newer:[...page.newer, last + 1]};
}

export function laterPage(page:HistoryPage,nextBefore?:number):HistoryPage | undefined {
  const before = page.newer.at(-1) ?? (page.match ? nextBefore : undefined);
  if (before) return {...page,before,newer:page.newer.slice(0,-1)};
}
