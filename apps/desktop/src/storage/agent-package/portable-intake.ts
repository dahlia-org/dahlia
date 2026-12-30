import { intakeKind } from "../../contract/gateway";
import { normalizeRule, type IntakeSource } from "../../contract/intake";
import { invalid, type Definition, type Source } from "./definition";

function portableSource({connection,rule}:IntakeSource,id:string,connector:string):Source {
  const kind=intakeKind(connection.service);
  const service=kind==="mail" || kind==="slack" ? kind : "";
  const name=rule.name===connection.service ? "MCP" : rule.name;
  const options=rule.prompt!==undefined ? {naturalLanguage:true} : kind==="slack" ? {slackScope:rule.scope,includeChannels:rule.include,excludeChannels:rule.exclude}
    : {addressedOnly:rule.direct,allowedDomains:rule.domains};
  const conditions=rule.conditions?.filter(row=>row.field!=="sender");
  if (kind==="slack" && conditions?.length!==rule.conditions?.length) {
    try { normalizeRule(connection.service,{...rule,conditions,people:[]}); }
    catch { throw new Error("送信者の条件は書き出せません。Slack の対象チャンネルか送信者以外の条件を追加してください。"); }
  }
  if (conditions?.length) Object.assign(options,{conditions});
  return {kind:"mcp",id,connector,name,service,options,intervalMinutes:rule.minutes,instructions:rule.prompt ?? rule.instructions};
}

export function portableIntake(original:Definition["connectors"],retained:Source[],current:IntakeSource[]) {
  const connectors=original.slice();
  const sources=retained.slice();
  let next=0;
  for (const source of current) {
    if (source.binding) {
      const index=sources.findIndex(item=>item.kind==="mcp" && item.id===source.binding!.key);
      const entry=sources[index];
      if (!entry?.connector) throw invalid();
      sources[index]=portableSource(source,entry.id,entry.connector);
      continue;
    }
    while (sources.some(item=>item.id===`source-${next}`) || connectors.some(item=>item.id===`connector-${next}`)) next++;
    const item=portableSource(source,`source-${next}`,`connector-${next}`);
    connectors.push({id:item.connector!,kind:"mcp",name:item.name,required:true,purpose:{en:"Inbox intake",ja:"受信箱への取り込み"}});
    sources.push(item);
    next++;
  }
  if (sources.some(item=>item.kind==="mcp" && !["","mail","slack"].includes(item.service))) throw invalid();
  return {connectors,sources};
}
