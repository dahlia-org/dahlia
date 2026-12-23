import type { Request } from "./request";

export const webPackage = {name:"pi-web-access", version:"0.47.0"} as const;
export const webProviders = {
  exaApiKey:"Exa", braveApiKey:"Brave Search", tavilyApiKey:"Tavily", perplexityApiKey:"Perplexity",
  geminiApiKey:"Gemini", openaiApiKey:"OpenAI", jinaApiKey:"Jina", firecrawlApiKey:"Firecrawl",
  kagiApiKey:"Kagi", parallelApiKey:"Parallel",
} as const;
export type WebKey = keyof typeof webProviders;
export const webKeys = Object.keys(webProviders) as WebKey[];
export type WebSettings = {revision:string; installed:boolean; search:boolean; configured:WebKey[]};
export type WebChange =
  | {action:"install"; id:string}
  | {action:"remove"}
  | {action:"search"; enabled:boolean}
  | {action:"key"; key:WebKey; value:string | null};

export type WebRequests = {
  webSettings: Request<{}, WebSettings>;
  changeWebAccess: Request<{revision:string; change:WebChange}, WebSettings>;
  cancelWebInstall: Request<{id:string}>;
};

export const webOperations = ["fetch_content", "get_search_content", "web_search", "source_check"] as const;
export type WebOperation = typeof webOperations[number];
export type WebReview = {kind:"web"; operation:WebOperation; arguments:string};
