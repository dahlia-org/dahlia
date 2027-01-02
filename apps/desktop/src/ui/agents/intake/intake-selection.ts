import { intakeKind, isGmail, type IntakeConnection } from "../../../contract/gateway";
import { sameRegistration, type IntakeSource } from "../../../contract/intake";
import type { Model } from "../../../contract/provider";

export type Catalog={partial:boolean;connections:IntakeConnection[]; models:Model[]};
const rank=(connection:IntakeConnection)=>({mail:0,slack:1,other:2})[intakeKind(connection.service) ?? "other"];

export function intakeTrigger(service:string) {
  const kind=intakeKind(service);
  if (kind!=="mail") return kind;
  return isGmail(service) ? "gmail" : "other";
}

export function intakeSelection(connections:IntakeConnection[],kind:ReturnType<typeof intakeTrigger>,previous?:IntakeSource["connection"],partial=false) {
  const choices=connections.filter(item=>intakeTrigger(item.service)===kind);
  const connection=previous ?? (!partial && choices.length===1 ? choices[0] : undefined);
  const selected=connection && choices.find(item=>sameRegistration(item,connection));
  const picker=choices.length>0 && (partial || choices.length>1 || kind==="other" || !selected);
  return {choices,connection,selected,picker,unverified:partial && !selected && (!!previous || !choices.length)};
}

export function intakeConnections(sources:IntakeConnection[]) {
  return sources.filter(item=>intakeKind(item.service)).sort((left,right)=>rank(left)-rank(right));
}
