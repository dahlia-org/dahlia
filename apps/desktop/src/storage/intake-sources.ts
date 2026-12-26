import type { Database } from "bun:sqlite";
import { normalizeIntake, type IntakeDraft, type IntakeSource, type IntakeTarget } from "../contract/intake";

export type SourceRow=IntakeTarget & {
  connection:string; rule:string; destination:string; enabled:number; keepToolDetails:number; due:number; since:number|null;
  packageKey:string|null; bindingState:NonNullable<IntakeSource["binding"]>["state"]|null;
};

export function decodeSource(row:SourceRow):IntakeSource {
  const {connection,rule,destination,packageKey,bindingState,...state}=row;
  const binding=packageKey && bindingState ? {key:packageKey,state:bindingState} : undefined;
  return {...state,binding,enabled:!!row.enabled,keepToolDetails:!!row.keepToolDetails,...normalizeIntake({agent:row.agent,connection:JSON.parse(connection),
    rule:JSON.parse(rule),destination:JSON.parse(destination)})};
}

export function currentSources(db:Database,agent:string) {
  return db.query<SourceRow, [string]>(`SELECT * FROM intake_sources WHERE agent=? AND bindingState IS NOT 'retired' ORDER BY rowid`)
    .all(agent).map(decodeSource);
}

export function exportSources(db:Database,agent:string) {
  const versions=db.query<{id:string; revision:number}, [string]>(`SELECT id,revision FROM intake_sources WHERE agent=? AND bindingState IS NOT 'retired' ORDER BY rowid`);
  const snapshot=()=>JSON.stringify(versions.all(agent));
  const initial=snapshot();
  return {intake:currentSources(db,agent),intakeChanged:()=>snapshot()!==initial};
}

export function pauseAgentIntake(db:Database,agent:string,now:number) {
  db.run<[number|null,string]>(`UPDATE intake_runs SET status='stopped',finished=? WHERE finished IS NULL AND source IN
    (SELECT id FROM intake_sources WHERE agent=?)`,[now,agent]);
  db.run<[string]>("UPDATE intake_sources SET enabled=0,keepToolDetails=0,revision=revision+1 WHERE agent=? AND enabled=1",[agent]);
}

export function insertSource(db:Database,{agent,connection,rule,destination}:IntakeDraft,now:number,
  {enabled,keepToolDetails=false,key}:{enabled:boolean;keepToolDetails?:boolean;key?:string}) {
  const id=crypto.randomUUID();
  db.run<[string,string,string,string,string,number,number,number,string|null,string|null]>(`INSERT INTO intake_sources(id,agent,connection,rule,destination,enabled,keepToolDetails,due,packageKey,bindingState) VALUES(?,?,?,?,?,?,?,?,?,?)`,
    [id,agent,JSON.stringify(connection),JSON.stringify(rule),JSON.stringify(destination),Number(enabled),Number(keepToolDetails),now,key ?? null,key ? "assigned" : null]);
  return id;
}

export function stopIntake(db:Database,id:string,now:number) {
  db.run<[number|null,string]>("UPDATE intake_runs SET status='stopped',finished=? WHERE source=? AND finished IS NULL",[now,id]);
}
