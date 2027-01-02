import { linkIdentifier } from "./app-link";

export const summaryImagePrefix = "dahlia://images/";

export function summaryImageId(url:string) {
  if (!url.startsWith(summaryImagePrefix)) return;
  const id=url.slice(summaryImagePrefix.length);
  if (linkIdentifier.test(id)) return id.toLowerCase();
}

export function summaryImageLink(id:string) {
  return summaryImagePrefix+id;
}

export function summaryImageFallback(url:string) {
  return /^[^:/?#]*:/.test(url) && !/^(?:https?|ircs?|mailto|xmpp):/i.test(url) ? "" : url;
}
