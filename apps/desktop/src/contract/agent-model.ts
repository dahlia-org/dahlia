import { sameModel } from "./generation-models";
import type { ModelChoice, Thinking } from "./provider";

export const agentModelKinds=["unattended","intake"] as const;
export const manualModelMissing="「設定」→「チャット」で手動タスクのモデルを選択してください。";
export function requireManualModel(choice:ModelChoice) {
  if (!choice.provider || !choice.model) throw new Error(manualModelMissing);
}
export const unattendedModelMissing="Agent の設定で自動実行のモデルを選択してください。";
export type AgentModelKind=typeof agentModelKinds[number];
export type AgentModelState = Record<AgentModelKind,ModelChoice | null> & {defaultModel:ModelChoice | null; accountRevision?:number};
export type AgentModelEdit = {expected:ModelChoice | null; choice:ModelChoice | null};
export type AgentModelEdits=Partial<Record<AgentModelKind,AgentModelEdit>>;

export type AgentModelFields = Record<`${AgentModelKind}Provider`|`${AgentModelKind}Model`,string> &
  Record<`${AgentModelKind}Thinking`,Thinking | "">;

export function agentModelKind(id:unknown) {
  return agentModelKinds.find(kind=>id===`agent.${kind}Model` || id===`agent.${kind}Effort`);
}

export function agentChoice(fields:AgentModelFields,kind:AgentModelKind):ModelChoice | null {
  const provider=fields[`${kind}Provider`],model=fields[`${kind}Model`],thinking=fields[`${kind}Thinking`];
  if (!model && !provider && !thinking) return null;
  if (!provider || !model) throw new Error(kind==="intake" ? "取り込みのモデルを確認してください。" : "自動実行のモデルを選択してください。");
  return {provider,model,thinking:thinking || undefined};
}

export function agentModelFields(unattended:ModelChoice | null,intake:ModelChoice | null):AgentModelFields {
  return {
    unattendedProvider:unattended?.provider ?? "",unattendedModel:unattended?.model ?? "",unattendedThinking:unattended?.thinking ?? "",
    intakeProvider:intake?.provider ?? "",intakeModel:intake?.model ?? "",intakeThinking:intake?.thinking ?? "",
  };
}

export function sameChoice(left:ModelChoice | null,right:ModelChoice | null) {
  return sameModel(left ?? undefined,right ?? undefined) && left?.thinking===right?.thinking;
}
