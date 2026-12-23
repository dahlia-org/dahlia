import type { intakeKind } from "../../contract/gateway";
import type { Args } from "../tool-input";
import { mailMessage } from "./mail";
import { identifier, record, type MessageFacts } from "./message";
import { slackMessage, slackTable } from "./slack";

type Kind=ReturnType<typeof intakeKind>;
type Page={data:Args; csv:boolean; items:unknown[]};

function* payloads(result:Args,kind:Kind) {
  if (result.structuredContent!==undefined) {
    yield {data:result.structuredContent,csv:false};
    return;
  }
  if (!Array.isArray(result.content)) return;
  for (const part of result.content) {
    if (part?.type!=="text" || typeof part.text!=="string") continue;
    try {
      yield {data:JSON.parse(part.text) as unknown,csv:false};
    } catch {
      yield {data:kind==="slack" ? slackTable(part.text) : undefined,csv:true};
    }
  }
}

function entries(data:Args,kind:Kind) {
  const messages=record(data.messages) ? data.messages.matches : data.messages;
  if (kind==="mail" && data.resultSizeEstimate===0 && data.messages===undefined && data.items===undefined) return [];
  return data.items ?? messages ?? data.matches ?? (kind==="mail" ? data.value : undefined);
}

export function* listings(result:Args,kind:Kind,input:Args):Generator<Page|MessageFacts|undefined> {
  for (const {data,csv} of payloads(result,kind)) {
    if (!record(data) || data.error || data.ok===false) { yield undefined; continue; }
    const items=entries(data,kind);
    if (Array.isArray(items)) yield {data,csv,items};
    else if (kind==="mail" && items===undefined && data.id===(input.id ?? input.message_id ?? input.messageId)) yield mailMessage(data);
    else yield undefined;
  }
}

export function messageFacts(item:unknown,kind:Kind,input:Args):MessageFacts|undefined {
  if (!record(item)) return;
  if (kind==="slack") return slackMessage(item,input);
  if (kind==="mail") return mailMessage(item);
  const key=identifier(item.id);
  if (kind==="other" && key) return {key,sender:identifier(item.sender)?.toLowerCase()};
}
