import { createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { sameChoice, type AgentModelEdit, type AgentModelState } from "../../contract/agent-model";
import type { Client } from "../../contract/api";
import type { ChatDestination } from "../../contract/assistant";
import { sameModel } from "../../contract/generation-models";
import type { ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import { ChatModel } from "../chat/ChatModel";
import { chatModelChoice, reasoningSteps } from "../chat/chat-model-options";
import { translate as t } from "../language-core";
import { availableDestination, destinationLabel, intensity, resolveDestination } from "../reasoning";
import { createLatestRequest } from "../latest-request";
import { observeWorkspace } from "../workspace-changes";
import { savedModelState } from "./automation-model";
import "./automation-model.css";

export function createBotModel(api:Pick<Client,"models"|"agentModels">,changes:EventTarget,id?:string) {
  const [state,receive]=createSignal<AgentModelState>();
  const [catalog,show]=createSignal<ModelOption[]>([]);
  const [failed,fail]=createSignal(false);
  const [edit,update]=createSignal<AgentModelEdit>();
  const [greeting,greet]=createSignal<ChatDestination>();
  const request=createLatestRequest();
  function load() {
    void request.run(()=>Promise.all([api.agentModels({id}),api.models({})]),([value,options])=>{
      const previous=greeting();
      if (previous && (value.accountRevision!==previous.accountRevision || !availableDestination(options,previous))) greet(undefined);
      receive(value);show(options);fail(false);
    },()=>{fail(true);greet(undefined);});
  }
  load();
  onCleanup(request.cancel);
  onCleanup(observeWorkspace(changes,event=>{
    if (event.kind==="preferences" || event.kind==="agents" && id && (!event.id || event.id===id)) load();
  }));
  const saved=()=>id ? state()?.unattended ?? null : null;
  const choice=createMemo(()=>edit() ? edit()!.choice : saved());
  const conflict=()=>!!edit() && !sameChoice(edit()!.expected,saved());
  function select(next:ModelChoice|null) {
    if (!state() || failed() || conflict()) return;
    if (!sameChoice(next,choice())) greet(undefined);
    update(sameChoice(next,saved()) ? undefined : {expected:saved(),choice:next});
  }
  function savedEdit(unattended:AgentModelEdit) {
    receive(current=>current && savedModelState(current,{unattended}));
    load();
  }
  const blocked=()=>conflict() || !!edit() && failed();
  return {state,catalog,failed,load,savedEdit,choice,select,edit,conflict,blocked,reset:()=>update(undefined),greeting,greet};
}

export function BotModel(props:{model:ReturnType<typeof createBotModel>;creating:boolean}) {
  const {state,catalog,failed,load,choice,select,conflict,reset,greeting,greet}=props.model;
  const selected=createMemo(()=>catalog().find(item=>sameModel(item,choice() ?? undefined)));
  const steps=createMemo(()=>reasoningSteps(selected()));
  return <div class="automation-model" data-setting="agent.unattendedModel">
    <Show when={!failed()} fallback={<div role="alert">{t("自動実行の設定を読み込めませんでした。")}
      <button type="button" onClick={load}>{t("再試行")}</button></div>}>
      <Show when={state()} fallback={<small role="status">{t("読み込み中…")}</small>}>
        <Show when={!conflict()} fallback={<div role="alert">
          <p>{t("別の画面で変更されました。現在の設定：{0}",destinationLabel(state()?.unattended ?? null,catalog()))}</p>
          <button type="button" onClick={reset}>{t("現在の設定を使う")}</button>
        </div>}>
          <div class="bot-model">
            <ChatModel label={t("モデル")} empty={t("未選択")} catalog={catalog()} current={choice() ?? undefined}
              custom={!!choice()} disabled={!choice() && !catalog().length}
              choose={item=>select(item ? chatModelChoice(item,choice() ?? undefined) : null)}/>
            <Show when={steps().length}><label>{t("推論強度")}
              <select value={choice()?.thinking ?? ""} onChange={event=>select({...choice()!,thinking:steps().find(level=>level===event.currentTarget.value)})}>
                <For each={steps()}>{level=><option value={level ?? ""} selected={level===choice()?.thinking}>
                  {level ? t(intensity[level!]) : t("自動")}
                </option>}</For>
              </select>
            </label></Show>
            {choice() && !availableDestination(catalog(),choice()!) && <small>{t("利用不可")}</small>}
          </div>
          <small>{t(props.creating ? "チャットと自動実行で使います。Bot の設定とチャットのどちらからでも変更できます。" :
            "この Bot のチャットと自動実行に反映されます。取り込みには全 Bot 共通のモデルを使います。")}</small>
          <Show when={props.creating && choice()}>{current=>
            <div class="agent-greeting">
              <label><input type="checkbox" disabled={!availableDestination(catalog(),current()) || !resolveDestination(current(),catalog())}
                checked={!!greeting()} onChange={event=>greet(event.currentTarget.checked ? {...current(),accountRevision:state()?.accountRevision} : undefined)}/>
                {t("最初のメッセージを依頼する")}</label>
              <small>{t("名前と SOUL.md だけを {0} に送ります。録音中は待機し、先に話しかけると取り消します。",destinationLabel(current(),catalog()))}</small>
            </div>}
          </Show>
        </Show>
      </Show>
    </Show>
  </div>;
}
