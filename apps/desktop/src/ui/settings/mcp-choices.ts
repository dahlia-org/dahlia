import type { Candidate, Connection } from "../../contract/connections";

export type McpChoice={name:string;endpoint:string;sources:(Candidate["source"]|"Unity")[];item?:Candidate};
export type SavedMcp=Exclude<Connection,{source:"Unity"}>;

export function mcpChoices(items:Candidate[],servers:Connection[],filter:string,host?:string,catalog:string[]=[]):McpChoice[] {
  const groups=new Map<string,Candidate[]>();
  for (const item of items) {
    const group=groups.get(item.identity);
    if (group) group.push(item);
    else groups.set(item.identity,[item]);
  }
  const choices:McpChoice[]=[];
  for (const group of groups.values()) {
    if (group.some(item=>servers.some(row=>row.source==="Dahlia" && row.copiedFrom===item.source && (row.sourceName ?? row.name)===item.name))) continue;
    const item=filter ? group.find(row=>row.source===filter) : group.find(row=>!row.disabled) ?? group[0];
    if (!item) continue;
    const sources=filter ? [item.source] : group.map(row=>row.source);
    choices.push({name:item.name,endpoint:item.endpoint,item,sources});
  }
  if (host && (!filter || filter==="Unity")) for (const name of catalog) {
    if (!servers.some(row=>row.source==="Unity" && row.host===host && row.name===name))
      choices.push({name,endpoint:host,sources:["Unity"]});
  }
  return choices.sort((a,b)=>a.name.localeCompare(b.name));
}
