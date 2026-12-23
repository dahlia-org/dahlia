import type { Database } from "bun:sqlite";
import type { ModelChoice, Thinking } from "../contract/provider";
import { taskDestinationChanged, type ManualDestination, type Task } from "../contract/tasks";
import { agentModel } from "./agent-model";
import type { PreferenceStore } from "./preferences";

type PinnedModel = {
  provider:string; model:string; thinking:Thinking|null; connection:string|null;
  manualDefaultProvider:string|null; manualDefaultModel:string|null;
};

export class TaskModels {
  private readonly session=crypto.randomUUID();
  private revision:()=>number|undefined=()=>undefined;

  constructor(private db:Database,private workspace:string,private preferences:PreferenceStore) {}

  observeConnection(revision:()=>number|undefined) {
    this.revision=revision;
  }

  manual():ManualDestination {
    const {provider,model}=this.preferences.read();
    return {provider,model,connection:`${this.session}:${this.revision() ?? 0}`};
  }

  verifyManual(expected?:ManualDestination) {
    const current=this.manual();
    if (!expected || expected.provider!==current.provider || expected.model!==current.model || expected.connection!==current.connection) {
      throw new Error(taskDestinationChanged);
    }
  }

  automatic(agent:string):ModelChoice {
    const {provider,model,thinking}:ModelChoice=agentModel(this.db,this.workspace,agent,"unattended") ?? this.preferences.read();
    return {provider,model,thinking};
  }

  pin(task:string,agent:string,destination:ModelChoice=this.automatic(agent)) {
    this.write(task,destination);
  }

  pinManual(task:string,selection?:ModelChoice) {
    const defaults=this.manual();
    this.write(task,selection ?? defaults,defaults);
  }

  pinQueued(task:string,approved:ManualDestination) {
    this.write(task,approved,approved);
  }

  private write(task:string,destination:ModelChoice,defaults?:ManualDestination) {
    this.db.run(`INSERT INTO task_models(task,provider,model,thinking,connection,manualDefaultProvider,manualDefaultModel)
      VALUES (?,?,?,?,?,?,?) ON CONFLICT(task) DO UPDATE SET provider=excluded.provider,model=excluded.model,
      thinking=excluded.thinking,connection=excluded.connection,manualDefaultProvider=excluded.manualDefaultProvider,
      manualDefaultModel=excluded.manualDefaultModel`,[task,destination.provider,destination.model,destination.thinking ?? null,
      defaults?.connection ?? null,defaults?.provider ?? null,defaults?.model ?? null]);
  }

  resolve(task:Task,defaults:ModelChoice):ModelChoice {
    const pinned=this.db.query<PinnedModel,[string,string,string]>(`
      SELECT m.* FROM task_models m JOIN tasks t ON t.id=m.task JOIN agents a ON a.id=t.agent
      WHERE a.workspace=? AND t.agent=? AND t.id=?`).get(this.workspace,task.agent,task.id);
    if (task.runMode==="manual") this.verifyManual(pinned?.connection ? {
      provider:pinned.manualDefaultProvider ?? pinned.provider,model:pinned.manualDefaultModel ?? pinned.model,connection:pinned.connection,
    } : undefined);
    if (!pinned) return {provider:defaults.provider,model:defaults.model};
    return {provider:pinned.provider,model:pinned.model,thinking:pinned.thinking ?? undefined};
  }
}
