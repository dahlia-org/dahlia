import type { Args } from "../tool-input";
import { identifier, record, type MessageFacts } from "./message";

function address(value:unknown) {
  if (record(value)) value=record(value.emailAddress) ? value.emailAddress.address : value.address ?? value.email;
  if (typeof value!=="string") return;
  const text=value.trim().toLowerCase();
  const mailbox=/^[^<>\r\n]*<([^<>]+)>$/.exec(text)?.[1] ?? text;
  if (/^[^@\s<>,;]+@[^@\s<>,;]+$/.test(mailbox)) return mailbox;
}

function sender(item:Args) {
  const values=[item.from,item.sender];
  const headers=record(item.payload) ? item.payload.headers : item.headers;
  if (Array.isArray(headers)) {
    for (const header of headers) {
      if (record(header) && typeof header.name==="string" && header.name.toLowerCase()==="from") values.push(header.value);
    }
  } else if (record(headers)) values.push(headers.From,headers.from);
  const addresses=new Set(values.filter(value=>value!=null).map(address));
  if (addresses.size>1) return null;
  return [...addresses][0];
}

export function mailMessage(item:Args):MessageFacts|undefined {
  const key=identifier(item.id);
  if (!key) return;
  const gmail=typeof item.threadId==="string" && /^[a-f0-9]+$/i.test(key);
  return {key,sender:sender(item),url:gmail ? `https://mail.google.com/mail/u/0/#all/${key}` : undefined};
}
