import { intakeChoice } from "../contract/ai-preferences";
import type { Database } from "bun:sqlite";
import type { ModelChoice, Thinking } from "../contract/provider";
import { taskDestinationChanged, type ManualDestination, type Task } from "../contract/tasks";
import { sameChoice } from "../contract/agent-model";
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

  private get connection() { return `${this.session}:${this.revision() ?? 0}`; }

  intake() { return intakeChoice(this.preferences.read()); }

  manual():ManualDestination {
    const {taskProvider:provider,taskModel:model}=this.preferences.read();
    return {provider,model,connection:this.connection};
  }

  verifyManual(expected?:ManualDestination) {
    this.verifyDestination(this.manual(),expected);
  }

  private verifyDestination(current:ManualDestination,expected?:ManualDestination) {
    if (!expected || expected.provider!==current.provider || expected.model!==current.model ||
        expected.thinking!==current.thinking || expected.connection!==current.connection) {
      throw new Error(taskDestinationChanged);
    }
  }

  automatic(agent:string):ModelChoice {
    return agentModel(this.db,this.workspace,agent,"unattended") ?? {provider:"",model:""};
  }

  verifyAutomatic(agent:string,expected?:ModelChoice|null) {
    const current=this.automatic(agent);
    if (expected===undefined || !sameChoice(expected ?? {provider:"",model:""},current)) throw new Error(taskDestinationChanged);
  }

  automaticRetry(agent:string):ManualDestination {
    return {...this.automatic(agent),connection:this.connection};
  }

  pinRetry(task:string,agent:string,expected?:ManualDestination) {
    const destination=this.automaticRetry(agent);
    this.verifyDestination(destination,expected);
    this.write(task,destination,undefined,destination.connection);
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

  private write(task:string,destination:ModelChoice,defaults?:ManualDestination,connection=defaults?.connection) {
    this.db.run<[string,string,string,string|null,string|null,string|null,string|null]>(`INSERT INTO task_models(task,provider,model,thinking,connection,manualDefaultProvider,manualDefaultModel)
      VALUES (?,?,?,?,?,?,?) ON CONFLICT(task) DO UPDATE SET provider=excluded.provider,model=excluded.model,
      thinking=excluded.thinking,connection=excluded.connection,manualDefaultProvider=excluded.manualDefaultProvider,
      manualDefaultModel=excluded.manualDefaultModel`,[task,destination.provider,destination.model,destination.thinking ?? null,
      connection ?? null,defaults?.provider ?? null,defaults?.model ?? null]);
  }

  start(task:Task) {
    const choice=this.resolve(task);
    if (task.runMode==="automatic") {
      this.db.run<[string,string,string|null,string]>("UPDATE task_models SET provider=?,model=?,thinking=? WHERE task=?",[choice.provider,choice.model,choice.thinking ?? null,task.id]);
    }
    return choice;
  }

  resolve(task:Task):ModelChoice {
    const pinned=this.db.query<PinnedModel, [string,string,string]>(`
      SELECT m.* FROM task_models m JOIN tasks t ON t.id=m.task JOIN agents a ON a.id=t.agent
      WHERE a.workspace=? AND t.agent=? AND t.id=?`).get(this.workspace,task.agent,task.id);
    if (task.runMode==="manual") this.verifyManual(pinned?.connection ? {
      provider:pinned.manualDefaultProvider ?? pinned.provider,model:pinned.manualDefaultModel ?? pinned.model,connection:pinned.connection,
    } : undefined);
    else if (pinned?.connection && pinned.connection!==this.connection) throw new Error(taskDestinationChanged);
    if (!pinned || (task.runMode==="automatic" && !pinned.connection)) return this.automatic(task.agent);
    return {provider:pinned.provider,model:pinned.model,thinking:pinned.thinking ?? undefined};
  }
}
