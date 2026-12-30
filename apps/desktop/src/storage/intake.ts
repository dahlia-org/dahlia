import type { Database } from "bun:sqlite";
import type { DisplayLanguage } from "../contract/appearance";
import { canResume, intakeChanged, intakeLimit, intakeRequest, normalizeDestination, normalizeIntake, sameRegistration, type IntakeAssignment,
  type IntakeHistory, type IntakeRequests, type IntakeResult, type IntakeRun, type IntakeSource } from "../contract/intake";
import { assignIntake, forgetSource, intakeConnectors } from "./agent-package/intake";
import type { AssistantStore } from "./assistant";
import { decodeSource, insertSource, stopIntake, type SourceRow } from "./intake-sources";
import { IntakeItems, type IntakeItem, type RunningSource } from "./intake-items";
import type { ReadObservation } from "../contract/provider";
import { appendIntakeTool, IntakeToolLog } from "./intake-tool-log";
import type { TaskModels } from "./task-models";

type HistoryRow=Omit<IntakeHistory,"destination"> & {destination:string};
export type IntakeAttempt={source:RunningSource; id:string; started:number; prompt:string};
type Outcome={status:Exclude<IntakeResult,"running">; observed:number; items:IntakeItem[]; response:string};
const sources="FROM intake_sources s JOIN agents a ON a.id=s.agent WHERE a.workspace=?";
const overview="id,started,since,finished,status,observed,added";
const stale=()=>new Error(intakeChanged);

export class IntakeStore {
  readonly items:IntakeItems;
  readonly tools:IntakeToolLog;

  constructor(private db:Database,private workspace:string,private assistant:AssistantStore,private models:TaskModels) {
    this.items=new IntakeItems(db,workspace,assistant,models);
    this.tools=new IntakeToolLog(db,workspace);
    db.run<[number|null,string]>(`UPDATE intake_runs SET status='stopped',finished=? WHERE finished IS NULL
      AND source IN (SELECT s.id ${sources})`,[Date.now(),workspace]);
  }

  requireModel() {
    const model=this.models.intake();
    if (!model) throw new Error("「設定」→「チャット」で取り込みのモデルを選択してください。");
    return model;
  }

  list(agent:string) {
    const last=this.db.query<IntakeRun, [string]>(`SELECT ${overview} FROM intake_runs WHERE source=? ORDER BY rowid DESC LIMIT 1`);
    return this.db.query<SourceRow, [string,string]>(`SELECT s.* ${sources} AND s.agent=? ORDER BY s.rowid`).all(this.workspace,agent)
      .map(row=>({...decodeSource(row),last:last.get(row.id) ?? undefined}));
  }

  connectors(agent:string) {
    this.assistant.agent(agent);
    return intakeConnectors(this.db,agent);
  }

  assign(input:IntakeAssignment,now:number) {
    this.assistant.agent(input.agent);
    assignIntake(this.db,input,now);
  }

  get(agent:string,id:string) {
    const row=this.db.query<SourceRow, [string,string,string]>(`SELECT s.* ${sources} AND s.agent=? AND s.id=?`).get(this.workspace,agent,id);
    if (!row) throw stale();
    return decodeSource(row);
  }

  history({agent,id,before}:IntakeRequests["intakeHistory"]["params"]):IntakeHistory[] {
    this.get(agent,id);
    return this.db.query<HistoryRow, [string,string|null]>(`SELECT ${overview},prompt,response,destination,
      (SELECT count(*) FROM intake_tool_calls WHERE run=intake_runs.id) AS toolCount,
      (SELECT count(input) FROM intake_tool_calls WHERE run=intake_runs.id) AS detailsCount FROM intake_runs
      WHERE source=?1 AND (?2 IS NULL OR rowid<(SELECT rowid FROM intake_runs WHERE source=?1 AND id=?2)) ORDER BY rowid DESC LIMIT 20`)
      .all(id,before ?? null).map(row=>({...row,destination:normalizeDestination(JSON.parse(row.destination))}));
  }

  save(input:IntakeRequests["saveIntake"]["params"],now:number) {
    const {agent,rule,connection}=normalizeIntake(input);
    const {previous,enabled}=input;
    if (enabled) this.requireModel();
    this.assistant.agent(agent);
    if (typeof enabled!=="boolean" || input.keepToolDetails!==undefined && typeof input.keepToolDetails!=="boolean") throw stale();
    const keepToolDetails=enabled && input.keepToolDetails===true;
    return this.db.transaction(()=>{
      if (!previous) return insertSource(this.db,{agent,connection,rule},now,{enabled,keepToolDetails});
      const source=this.get(agent,previous.id);
      if (source.revision!==previous.revision || !sameRegistration(source.connection,connection) || enabled && !canResume(source)) throw stale();
      stopIntake(this.db,source.id,now);
      this.db.run<[string,number,number,number,string]>(`UPDATE intake_sources SET rule=?,enabled=?,keepToolDetails=?,revision=revision+1,due=? WHERE id=?`,
        [JSON.stringify(rule),Number(enabled),Number(keepToolDetails),now,source.id]);
      return source.id;
    })();
  }

  change({agent,id,revision,action}:IntakeRequests["changeIntake"]["params"],now:number) {
    this.db.transaction(()=>{
      const source=this.get(agent,id);
      if (source.revision!==revision) throw stale();
      if (action==="run") {
        this.requireModel();
        if (!source.enabled || this.assistant.agent(agent).paused || this.db.query<{"1":number}, [string]>("SELECT 1 FROM intake_runs WHERE source=? AND finished IS NULL").get(id)) throw stale();
        this.db.run<[number,string]>("UPDATE intake_sources SET due=? WHERE id=?",[now,id]);
        return;
      }
      stopIntake(this.db,id,now);
      if (action==="delete") {
        forgetSource(this.db,source);
        this.db.run<[string]>("DELETE FROM intake_sources WHERE id=?",[id]);
      } else if (action==="pause") this.db.run<[string]>("UPDATE intake_sources SET enabled=0,keepToolDetails=0,revision=revision+1 WHERE id=?",[id]);
      else if (action!=="stop") throw stale();
    })();
  }

  begin(now:number):IntakeAttempt|undefined {
    return this.db.transaction(()=>{
      const row=this.db.query<SourceRow, [string,number]>(`SELECT s.* ${sources} AND s.enabled=1 AND s.due<=? AND a.paused=0
        AND NOT EXISTS(SELECT 1 FROM intake_runs WHERE finished IS NULL) ORDER BY s.due,s.rowid LIMIT 1`).get(this.workspace,now);
      if (!row) return;
      const destination=this.models.intake();
      if (!destination) return;
      const source=decodeSource(row);
      const since=source.since ?? now-86400000;
      const prompt=intakeRequest(source.connection.service,source.rule,since);
      const id=crypto.randomUUID();
      this.db.run<[number|null,number,string]>("UPDATE intake_sources SET since=?,due=? WHERE id=?",[since,now+source.rule.minutes*60000,source.id]);
      this.db.run<[string,string,number,number,string,string]>(`INSERT INTO intake_runs(id,source,started,since,status,prompt,destination) VALUES(?,?,?,?,'running',?,?)`,
        [id,source.id,now,since,prompt,JSON.stringify(destination)]);
      return {source:{...source,since,destination},id,started:now,prompt};
    })();
  }

  current({id,source}:IntakeAttempt) {
    return !!this.db.query<{"1":number}, [string,string,string,number,string]>(`SELECT 1 ${sources} AND s.id=? AND s.agent=? AND s.revision=? AND s.enabled=1 AND a.paused=0
      AND EXISTS(SELECT 1 FROM intake_runs WHERE id=? AND source=s.id AND finished IS NULL)`)
      .get(this.workspace,source.id,source.agent,source.revision,id);
  }

  logTool(attempt:IntakeAttempt,name:string,observation:ReadObservation,local:boolean) {
    if (!this.current(attempt)) throw stale();
    appendIntakeTool(this.db,attempt.id,name,observation,attempt.source.keepToolDetails,local);
  }

  finish(attempt:IntakeAttempt,outcome:Outcome,now:number,display:DisplayLanguage="en") {
    return this.db.transaction(()=>{
      const {source,id,started}=attempt;
      if (!this.current(attempt) || outcome.status==="stopped") {
        this.db.run<[number|null,string]>("UPDATE intake_runs SET status='stopped',finished=? WHERE id=? AND finished IS NULL",[now,id]);
        return 0;
      }
      if (outcome.items.length>intakeLimit) throw stale();
      let added=0;
      for (const item of outcome.items) if (this.items.deliver(source,item,now,display)) added++;
      const status=added===intakeLimit ? "limit" : outcome.status;
      this.db.run<[number|null,string,number,number,string,string]>(`UPDATE intake_runs SET finished=?,status=?,observed=?,added=?,response=? WHERE id=?`,
        [now,status,outcome.observed,added,outcome.response.slice(0,16000),id]);
      if (status==="success") this.db.run<[number|null,string]>("UPDATE intake_sources SET since=max(since,?) WHERE id=?",[started,source.id]);
      if (status==="disconnected") this.db.run<[string]>("UPDATE intake_sources SET enabled=0,keepToolDetails=0,revision=revision+1 WHERE id=?",[source.id]);
      return added;
    })();
  }
}
