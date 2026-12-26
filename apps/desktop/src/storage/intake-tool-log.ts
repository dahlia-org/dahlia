import type { Database } from "bun:sqlite";
import { intakeChanged, intakeToolPageSize, type IntakeRequests, type IntakeRunTarget, type IntakeToolDetails } from "../contract/intake";
import type { ReadObservation } from "../contract/provider";
import { intakeToolDetails, checkToolPreview } from "./intake-tool-details";

type ToolRow={ordinal:number; name:string; failed:number; hasDetails:number};
type DetailsRow={input:string; result:string|null; inputTruncated:number; resultTruncated:number};

export function appendIntakeTool(db:Database,run:string,name:string,observation:ReadObservation,keepDetails:boolean,local:boolean) {
  const details=keepDetails ? intakeToolDetails(observation,local) : undefined;
  db.run<[string,string,number,string|null,string|null,number,number]>(`INSERT INTO intake_tool_calls(run,ordinal,name,failed,input,result,inputTruncated,resultTruncated)
    VALUES(?1,(SELECT coalesce(max(ordinal),0)+1 FROM intake_tool_calls WHERE run=?1),?2,?3,?4,?5,?6,?7)`,
    [run,name,Number(observation.failed),details?.input ?? null,details?.result ?? null,
      Number(!!details?.inputTruncated),Number(!!details?.resultTruncated)]);
}

export class IntakeToolLog {
  constructor(private db:Database,private workspace:string) {}

  private requireRun({agent,id,run}:IntakeRunTarget) {
    const row=this.db.query<{finished:number|null}, [string,string,string,string]>(`SELECT r.finished FROM intake_runs r
      JOIN intake_sources s ON r.source=s.id JOIN agents a ON s.agent=a.id
      WHERE a.workspace=? AND a.id=? AND s.id=? AND r.id=?`).get(this.workspace,agent,id,run);
    if (!row) throw new Error(intakeChanged);
    return row;
  }

  list(target:IntakeRequests["intakeToolCalls"]["params"]) {
    this.requireRun(target);
    return this.db.query<ToolRow, [string,number,number]>(`SELECT ordinal,name,failed,input IS NOT NULL AS hasDetails
      FROM intake_tool_calls WHERE run=? AND ordinal>? ORDER BY ordinal LIMIT ?`)
      .all(target.run,target.after ?? 0,intakeToolPageSize).map(row=>({...row,failed:!!row.failed,hasDetails:!!row.hasDetails}));
  }

  details(target:IntakeRequests["intakeToolDetails"]["params"]):IntakeToolDetails {
    this.requireRun(target);
    const row=this.db.query<DetailsRow, [string,number]>(`SELECT input,result,inputTruncated,resultTruncated
      FROM intake_tool_calls WHERE run=? AND ordinal=? AND input IS NOT NULL`).get(target.run,target.ordinal);
    if (!row) throw new Error(intakeChanged);
    checkToolPreview(row.input,row.inputTruncated);
    checkToolPreview(row.result,row.resultTruncated);
    return {...row,inputTruncated:!!row.inputTruncated,resultTruncated:!!row.resultTruncated};
  }

  clear(target:IntakeRunTarget) {
    if (this.requireRun(target).finished===null) throw new Error(intakeChanged);
    this.db.run<[string]>("UPDATE intake_tool_calls SET input=NULL,result=NULL,inputTruncated=0,resultTruncated=0 WHERE run=?",[target.run]);
  }
}
