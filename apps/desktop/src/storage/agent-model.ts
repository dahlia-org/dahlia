import type { Database } from "bun:sqlite";
import { agentModelKinds, sameChoice, type AgentModelEdit, type AgentModelEdits, type AgentModelKind } from "../contract/agent-model";
import type { ModelChoice, Thinking } from "../contract/provider";

export function agentModel(db:Database, workspace:string, id:string, kind:AgentModelKind):ModelChoice | null {
  const row = db.query<{provider:string|null;model:string|null;thinking:Thinking|null}, [string,string,string]>(`
    SELECT provider,model,thinking FROM agents LEFT JOIN agent_models ON agent=id AND kind=?
    WHERE workspace=? AND id=?`).get(kind,workspace,id);
  if (!row) throw new Error("Bot が見つかりません。");
  return row.provider && row.model ? {provider:row.provider,model:row.model,thinking:row.thinking ?? undefined} : null;
}

export function saveAgentModels(db:Database, workspace:string, id:string, edits:AgentModelEdits) {
  for (const kind of agentModelKinds) {
    const edit=edits[kind];
    if (edit) saveAgentModel(db,workspace,id,kind,edit);
  }
}

export function saveAgentModel(db:Database, workspace:string, id:string, kind:AgentModelKind, {expected,choice}:AgentModelEdit) {
  const previous = agentModel(db,workspace,id,kind);
  if (expected===undefined || !sameChoice(previous,expected)) throw new Error("Bot のモデルが変更されました。最新の設定を確認してください。");
  if (sameChoice(previous,choice)) return;
  // Keep the reservation until the greeting runner reports the changed settings.
  db.run<[string]>("UPDATE agent_greetings SET revision=-1 WHERE agent=?",[id]);
  if (choice===null) db.run<[string,string]>("DELETE FROM agent_models WHERE agent=? AND kind=?",[id,kind]);
  else db.run<[string,string,string,string,string|null]>(`INSERT INTO agent_models(agent,kind,provider,model,thinking) VALUES (?,?,?,?,?)
    ON CONFLICT(agent,kind) DO UPDATE SET provider=excluded.provider,model=excluded.model,thinking=excluded.thinking`,
    [id,kind,choice.provider,choice.model,choice.thinking ?? null]);
}
