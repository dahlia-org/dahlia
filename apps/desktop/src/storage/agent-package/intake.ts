import type { Database } from "bun:sqlite";
import { intakeKind } from "../../contract/gateway";
import { triggerOptions, initialRule, intakeChanged, normalizeIntake, sameRegistration, slackScopes,
  type IntakeAssignment, type IntakeConnector, type IntakeRule, type IntakeSource } from "../../contract/intake";
import { currentSources, insertSource, stopIntake } from "../intake-sources";
import { invalid, type Source } from "./definition";
import { installedDefinition } from "./installed";

type Entry={definition:Source; current?:IntakeSource};
const stale=()=>new Error(intakeChanged);

function kindOf({service}:Source):IntakeConnector["kind"] {
  return service==="mail" || service==="slack" ? service : service==="" ? "other" : null;
}

function packageRule(source:Source):IntakeRule {
  const {name,intervalMinutes:minutes,instructions,options,service}=source;
  if (options.naturalLanguage===true) return {...initialRule(service),name,minutes,prompt:instructions};
  const scope=slackScopes.find(value=>value===options.slackScope) ?? "mentions";
  const rule:IntakeRule={...initialRule(service),...triggerOptions(kindOf(source) ?? "other",options),name,minutes,instructions,direct:options.addressedOnly===true,
    domains:(options.allowedDomains ?? []) as string[],scope,include:(options.includeChannels ?? []) as string[],
    exclude:(options.excludeChannels ?? []) as string[]};
  if (service!=="mail" && rule.direct || service==="slack" && rule.domains.length ||
      service!=="slack" && (rule.include.length || rule.exclude.length || scope!=="mentions")) throw invalid();
  return rule;
}

function groups(db:Database,agent:string) {
  const installed=installedDefinition(db,agent);
  if (!installed) return [];
  const current=new Map(currentSources(db,agent).filter(source=>source.binding).map(source=>[source.binding!.key,source]));
  return installed.definition.connectors.flatMap(({id,name,required,purpose,kind})=>{
    if (kind!=="mcp") return [];
    const entries=installed.retained.filter(source=>source.kind==="mcp" && source.connector===id)
      .map(definition=>({definition,current:current.get(definition.id)}));
    if (!entries.length) return [];
    const first=entries[0].current;
    const expected=JSON.stringify(entries.map(({definition,current})=>[definition.id,current?.id,current?.revision]));
    const kinds=new Set(entries.map(({definition})=>kindOf(definition)));
    const connector:IntakeConnector={id,name,required,purpose,expected,configured:!!first,
      kind:kinds.size===1 ? kindOf(entries[0].definition) : null,
      sources:entries.map(({definition,current})=>({name:current?.rule.name ?? definition.name,minutes:current?.rule.minutes ?? definition.intervalMinutes})),
      connection:first?.binding?.state==="assigned" ? first.connection : undefined};
    return [{connector,entries}];
  });
}

export function intakeConnectors(db:Database,agent:string) {
  return groups(db,agent).map(group=>group.connector);
}

function replaceSource(db:Database,{agent,assignment}:IntakeAssignment,{definition,current}:Entry,now:number) {
  if (current) {
    stopIntake(db,current.id,now);
    db.run<[string|null,string]>("UPDATE intake_sources SET enabled=0,keepToolDetails=0,revision=revision+1,bindingState=? WHERE id=?",
      [assignment ? "retired" : "unbound",current.id]);
  }
  if (!assignment) return;
  const draft=normalizeIntake({agent,connection:assignment.connection,rule:current?.rule ?? packageRule(definition)});
  insertSource(db,draft,now,{enabled:false,key:definition.id});
}

export function assignIntake(db:Database,input:IntakeAssignment,now:number) {
  db.transaction(()=>{
    const {agent,assignment,expected}=input;
    const group=groups(db,agent).find(item=>item.connector.id===input.connector);
    if (!group || group.connector.expected!==expected) throw stale();
    const {connector,entries}=group;
    if (assignment===null) {
      if (!connector.connection) throw stale();
    } else if (!assignment || !connector.kind || intakeKind(assignment.connection.service)!==connector.kind ||
        connector.connection && sameRegistration(connector.connection,assignment.connection)) throw stale();
    for (const entry of entries) replaceSource(db,input,entry,now);
  })();
}

export function forgetSource(db:Database,{binding,agent}:IntakeSource) {
  if (!binding || binding.state==="retired") return;
  const definition=installedDefinition(db,agent)?.definition;
  if (!definition || !definition.automation.sources.some(item=>item.kind==="mcp" && item.id===binding.key)) throw stale();
  definition.automation.sources=definition.automation.sources.filter(item=>item.id!==binding.key);
  db.run<[string,string]>("UPDATE agent_packages SET definition=? WHERE agent=?",[JSON.stringify(definition),agent]);
}
