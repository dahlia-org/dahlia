import type { Database } from "bun:sqlite";
import { agentModelKinds, sameChoice, type AgentModelEdit, type AgentModelEdits, type AgentModelKind } from "../contract/agent-model";
import { harnessName, type ModelChoice, type Thinking } from "../contract/provider";

export function migrateAgentModels(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('agent_models') WHERE name='kind'").get()) db.exec(`
      CREATE TABLE scoped_agent_models(
        agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
        kind TEXT NOT NULL CHECK(kind IN ('unattended','intake')),
        provider TEXT NOT NULL CHECK(provider<>''), model TEXT NOT NULL CHECK(model<>''),
        thinking TEXT CHECK(thinking IN ('off','minimal','low','medium','high','xhigh','max')),
        PRIMARY KEY(agent,kind)
      );
      INSERT INTO scoped_agent_models SELECT agent,'unattended',provider,model,thinking FROM agent_models;
      DROP TABLE agent_models;
      ALTER TABLE scoped_agent_models RENAME TO agent_models;
    `);
    db.exec("PRAGMA user_version=53");
  })();
}

export function migrateModelChoices(db:Database) {
  db.transaction(()=>{
    const rows=db.query<{workspace:string;value:string},[]>("SELECT workspace,value FROM preferences").all();
    for (const {workspace,value} of rows) {
      let stored:Record<string,unknown>;
      try { stored=JSON.parse(value); } catch { continue; }
      const {provider,model}=stored ?? {};
      if (typeof provider!=="string" || typeof model!=="string" || !provider || !model) continue;
      // Earlier versions sent these to the chat default while they were empty, without its reasoning level.
      // An empty review model reviewed with the Pi chat's own model, so only a Pi default can stand in for it.
      for (const kind of harnessName({provider})==="Pi" ? ["summary","dream","review"] : ["summary","dream"]) {
        if (!stored[`${kind}Model`]) Object.assign(stored,{[`${kind}Provider`]:provider,[`${kind}Model`]:model});
      }
      db.run("UPDATE preferences SET value=? WHERE workspace=?",[JSON.stringify(stored),workspace]);
      db.run(`INSERT INTO agent_models(agent,kind,provider,model,thinking) SELECT id,'unattended',?,?,NULL FROM agents
        WHERE workspace=? AND id NOT IN (SELECT agent FROM agent_models WHERE kind='unattended')`,[provider,model,workspace]);
    }
    db.exec("PRAGMA user_version=91");
  })();
}

export function agentModel(db:Database, workspace:string, id:string, kind:AgentModelKind):ModelChoice | null {
  const row = db.query<{provider:string|null;model:string|null;thinking:Thinking|null},[string,string,string]>(`
    SELECT provider,model,thinking FROM agents LEFT JOIN agent_models ON agent=id AND kind=?
    WHERE workspace=? AND id=?`).get(kind,workspace,id);
  if (!row) throw new Error("Agent が見つかりません。");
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
  if (expected===undefined || !sameChoice(previous,expected)) throw new Error(kind==="intake" ? "取り込みのモデルが変更されました。最新の設定を確認してください。" : "自動実行のモデルが変更されました。最新の設定を確認してください。");
  if (sameChoice(previous,choice)) return;
  if (choice===null) db.run("DELETE FROM agent_models WHERE agent=? AND kind=?",[id,kind]);
  else db.run(`INSERT INTO agent_models(agent,kind,provider,model,thinking) VALUES (?,?,?,?,?)
    ON CONFLICT(agent,kind) DO UPDATE SET provider=excluded.provider,model=excluded.model,thinking=excluded.thinking`,
    [id,kind,choice.provider,choice.model,choice.thinking ?? null]);
}
