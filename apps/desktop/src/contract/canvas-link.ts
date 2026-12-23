import type { Request } from "./request";
import { appScheme, linkIdentifier } from "./app-link";

export type CanvasWindowSource = {title:string; body:string | null};
export type ShowCanvasRequest = {showCanvas:Request<{id:string}>};

const alphabet = "0123456789abcdefghjkmnpqrstvwxyz";

export function canvasLink(id:string) {
  if (!linkIdentifier.test(id)) throw new Error("会議が見つかりません。");
  return `${appScheme}://meetings/${id}/canvas`;
}

export function canvasMeeting(href:string) {
  const prefix = `${appScheme}://meetings/`;
  if (!href.startsWith(prefix) || !href.endsWith("/canvas")) return;
  const id = href.slice(prefix.length, -7);
  if (linkIdentifier.test(id)) return id.toLowerCase();
  if (!/^mtg_[0-7][0-9a-hjkmnp-tv-z]{25}$/.test(id)) return;
  let value = 0n;
  for (const character of id.slice(4)) value = value * 32n + BigInt(alphabet.indexOf(character));
  const hex = value.toString(16).padStart(32,"0");
  return [hex.slice(0,8),hex.slice(8,12),hex.slice(12,16),hex.slice(16,20),hex.slice(20)].join("-");
}
