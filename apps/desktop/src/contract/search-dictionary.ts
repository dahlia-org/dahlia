import type { Request } from "./request";

export type DictionarySelection = {system: string | null; user: string | null};
export type SearchToken = {word: string; start: number; end: number};
export type SearchAnalyzer = {
  tokenize(fields: string[], signal?: AbortSignal): Promise<SearchToken[][]>;
  close(): void;
};
export type OpenAnalyzer = (selection: DictionarySelection, signal: AbortSignal) => Promise<SearchAnalyzer>;

export type DictionaryRelease = {id: string; version: string; size: number; installed: boolean};
export type IndexProgress = {remaining: number; failed: number; rebuilding: boolean; unavailable?: boolean};
export type DictionaryTask = {
  run: string; operation: DictionaryOperation;
  state: "running" | "done" | "cancelled" | "changed" | "invalid" | "failed";
  received?: number; total?: number;
};
export type DictionaryProgress = IndexProgress & {task?: DictionaryTask};
export type DictionaryStatus = {
  active: DictionarySelection;
  selected: DictionarySelection;
  revision: string;
  entries: number;
  invalid: boolean;
  releases: DictionaryRelease[];
  cached: boolean;
  progress: DictionaryProgress;
};
export type DictionaryOperation = "import" | "clear" | "rebuild" | "select";
export type DictionaryRequests = {
  searchDictionaries: Request<{}, DictionaryStatus>;
  refreshSearchCatalog: Request<{}, Pick<DictionaryStatus, "releases" | "cached">>;
  searchIndexProgress: Request<{}, DictionaryProgress>;
  changeSearchDictionary: Request<{operation: DictionaryOperation; run: string; system?: string | null; revision: string}>;
  cancelSearchDictionary: Request<{run: string}>;
  showSearchDictionary: Request<{}>;
};
