import type { LiveWork } from "./chat-work";

export type ChatCursor = {attempt:string; offset:number};
export type ChatProgress = ChatCursor & {text:string; more:boolean;work?:LiveWork};

const pageSize = 16_384;

function splitsPair(text:string, offset:number) {
  const previous = text.charCodeAt(offset-1);
  return previous>=0xd800 && previous<=0xdbff;
}

export function progressPage(attempt:string, text:string, cursor?:ChatCursor):ChatProgress {
  const offset = cursor?.attempt===attempt && Number.isSafeInteger(cursor.offset) && cursor.offset>=0 &&
    cursor.offset<=text.length && !splitsPair(text,cursor.offset) ? cursor.offset : 0;
  const limit = Math.min(text.length,offset+pageSize);
  const end = splitsPair(text,limit) ? limit-1 : limit;
  return {attempt,offset,text:text.slice(offset,end),more:limit<text.length};
}
