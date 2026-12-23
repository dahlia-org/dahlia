import type { Args } from "../tool-input";
import { record, type MessageFacts } from "./message";

export function slackTable(text:string) {
  if (!text.startsWith("MsgID,") && !text.slice(0,1024).includes("Permalink")) return;
  const rows:string[][]=[];
  let row:string[]=[], field="", quoted=false, closed=false;
  for (let offset=0;offset<text.length;offset++) {
    const char=text[offset];
    if (quoted) {
      if (char==='"' && text[offset+1]==='"') { field+='"'; offset++; }
      else if (char==='"') { quoted=false; closed=true; }
      else field+=char;
    } else if (char==="," || char==="\n" || char==="\r") {
      row.push(field);
      field="";
      closed=false;
      if (char!==",") {
        rows.push(row);
        row=[];
        if (char==="\r" && text[offset+1]==="\n") offset++;
      }
    } else if (char==='"' && !field && !closed) quoted=true;
    else if (closed || char==='"') return;
    else field+=char;
  }
  if (quoted) return;
  if (field || row.length || closed) rows.push([...row,field]);
  const header=rows.shift() ?? [];
  const id=header.indexOf("MsgID"), link=header.indexOf("Permalink"), cursor=header.indexOf("Cursor");
  const channel=header.indexOf("ChannelID");
  if (id<0 || link<0 || new Set(header).size!==header.length || rows.some(row=>row.length!==header.length)) return;
  const cursors=new Set(rows.map(row=>row[cursor]).filter(Boolean));
  if (cursors.size>1) return;
  return {messages:rows.map(row=>({ts:row[id],channel:row[channel],permalink:row[link]})),nextCursor:[...cursors][0] ?? ""};
}

function slackLink(timestamp:string,value:unknown) {
  if (typeof value!=="string" || !/^\d+\.\d{6}$/.test(timestamp)) return;
  let url:URL;
  try { url=new URL(value); } catch { return; }
  if (url.protocol!=="https:" || !/^[a-z0-9-]+\.slack\.com$/.test(url.hostname) || url.username || url.password || url.port) return;
  const match=/^\/archives\/([A-Z0-9]+)\/p(\d+)$/.exec(url.pathname);
  if (!match || match[2]!==timestamp.replace(".","")) return;
  return {channel:match[1],url:url.href};
}

export function slackMessage(item:Args,input:Args):MessageFacts|undefined {
  const {ts}=item;
  if (typeof ts!=="string" || !/^\d+\.\d{6}$/.test(ts)) return;
  const link=slackLink(ts,item.permalink);
  const channels=[record(item.channel) ? item.channel.id : item.channel,item.channel_id,input.channel,input.channel_id,link?.channel]
    .filter(value=>value!==undefined);
  if (new Set(channels).size>1) return;
  const channel=channels[0];
  if (channel===undefined) return {key:ts,alias:ts};
  if (typeof channel!=="string" || !/^[A-Z0-9]+$/.test(channel)) return;
  return {key:`${channel}/${ts}`,alias:ts,url:link?.url};
}
