import { Eye, LockKeyhole, Pencil } from "@lucide/solid";
import { createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { ChatMarkdown } from "../../../lib/screens/ChatMarkdown";
import { allMeetingTools, allowsAgentTool, allowsMeetingTool, availableMeetingTools, canRecordIntake, chatToolPolicy,
  meetingSearchNames, toggleWorkerTool, workerToolLock } from "../../contract/agent-tools";
import type { SkillEntry } from "../../contract/agents";
import type { Client } from "../../contract/api";
import { defaultDreamTime, type Agent } from "../../contract/assistant";
import { requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import { lockLabels, meetingAccessLabels, parseToolPatterns } from "../meeting-access";
import { skillChoices } from "../skill-choices";
import { memoryStatus } from "../useMemoryStatus";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import "./worker-tools.css";
import { PackagePolicy } from "./PackageReview";
import "./agents.css";

export function Instructions(props:{memory?:boolean;text:string;update:(text:string)=>void}) {
  const t=createTranslator();
  const [editing,edit]=createSignal(untrack(()=>!props.text));
  const label=()=>t(props.memory ? "メモリー（8,000 文字以内）" : "役割と指示（SOUL.md）");
  const length=createMemo(()=>Array.from(props.text).length);
  return <section class="agent-instructions" aria-label={label()} data-setting={props.memory ? "agent.memory":"agent.soul"}>
    <div class="agent-instruction-heading">
      <b>{props.memory ? "MEMORY.md":"SOUL.md"}</b>
      {props.memory && <small data-invalid={length()>8000 ? "true":"false"}>{length().toLocaleString()} / 8,000</small>}
      <button class="quiet" type="button" aria-pressed={editing() ? "true":"false"} onClick={()=>edit(!editing())}>
        {editing() ? <><Eye/>{t("プレビュー")}</> : <><Pencil/>{t("編集")}</>}
      </button>
    </div>
    <Show when={editing()} fallback={<ChatMarkdown content={props.text}/>}>
      <textarea rows={props.memory ? 8:4} value={props.text} aria-label={label()} placeholder={t("何を、どのように手伝う Bot ですか？")}
        onInput={event=>props.update(event.currentTarget.value)}/>
      {props.memory && <small>{t("4 つの見出しを残して編集してください。")}</small>}
    </Show>
  </section>;
}

type Props={agent:Agent;edit:(value:Partial<Agent>)=>void;api:Pick<Client,"mySkills">;changes:EventTarget;hasModel:boolean};

export function WorkerTools(props:Pick<Props,"agent"|"edit">) {
  const t=createTranslator();
  const [patterns,setPatterns]=createSignal<string>();
  const denied=createMemo(()=>props.agent.workerDenied ?? []);
  const blocked=()=>denied().includes(allMeetingTools);
  const policy=()=>props.agent.bundle?.tools;
  const available=createMemo(()=>availableMeetingTools(chatToolPolicy(props.agent)));
  function replace(workerDenied:string[]) {setPatterns(undefined);props.edit({workerDenied});}
  return <section class="worker-tools" data-setting="agent.workerDeniedTools">
    <header>{t("会議の読み取り")}<small role="status">{t("チャット · {0}/{1}",available().length,meetingSearchNames.length)}</small></header>
    <Show when={props.agent.workerDenied!==null} fallback={<p role="alert">{t("禁止設定を読み込めません。再設定するまでタスクは実行できません。")}
      <button type="button" onClick={()=>replace(["*"])}>{t("すべて禁止して再設定")}</button></p>}>
      <div class="worker-limits">
        <small>{t("チェックした項目はチャットで利用できます。タスクではパッケージの制限も適用されます。録音イベントでは対象の会議だけを参照できます。全会議の検索には別途許可が必要です。")}</small>
        <div class="worker-meetings">
          <label><input type="checkbox" checked={blocked()} onChange={()=>replace(blocked() ? denied().filter(item=>item!==allMeetingTools)
            : [...denied(),allMeetingTools])}/>{t("会議の読み取りを一括停止")}</label>
          {meetingSearchNames.map(name=>{
            const lock=()=>workerToolLock(policy(),denied(),name);
            return <label aria-description={name} data-lock={lock()}>
              <input type="checkbox" value={name} disabled={!!lock()} checked={available().includes(name)}
                onChange={()=>replace(toggleWorkerTool(policy(),denied(),name))}/>
              <span>{t(meetingAccessLabels[name])}</span>
              {!lock() && !allowsMeetingTool(policy(),name,true) && <small>{t("パッケージによりタスクでは利用不可")}</small>}
              {lock() && <small><LockKeyhole aria-hidden="true"/>{t(lockLabels[lock()!])}</small>}
            </label>;
          })}
        </div>
        <label>{t("禁止するツール")}<textarea rows={2} spellcheck={false} aria-label={t("禁止するツール")}
          value={patterns() ?? denied().join(", ")} placeholder="get_meeting_transcript, query_*" onInput={event=>{
            const value=event.currentTarget.value;
            setPatterns(value);
            props.edit({workerDenied:parseToolPatterns(value)});
          }} onBlur={()=>setPatterns(undefined)}/></label>
        <small>{t("カンマで区切ります。* は任意の文字列に一致します。禁止は許可より優先されます。")}</small>
        <small>{t("外部取り込みの読み取りも制限できます。例：mcp__gmail__list_*")}</small>
        {!!denied().length && <small role="status">{t("禁止設定がある間は、チャットで外部 MCP を選択できません。")}</small>}
        {!canRecordIntake(policy(),denied()) && <small role="status">{t("event_record が禁止されています。保存すると、この Bot の取り込み元はすべて停止します。")}</small>}
      </div>
    </Show>
  </section>;
}

function SharedSkills(props:Props) {
  const {api,changes,edit}=props;
  const t=createTranslator();
  const [skills,receive]=createSignal<SkillEntry[]>([]);
  const [error,fail]=createSignal("");
  const request=latestRequest();
  function load() {void request.run(()=>api.mySkills({}),items=>{receive(items);fail("");},reason=>fail(requestError(reason)));}
  onCleanup(request.cancel);
  onCleanup(observeWorkspace(changes,event=>{if (event.kind==="skills") load();}));
  load();
  const choices=createMemo(()=>skillChoices(skills()));
  return <>
    <Show when={props.agent.bundle}>{bundle=><PackagePolicy skills={bundle().skills} tools={bundle().tools}/>}</Show>
    <details class="agent-skill-list">
      <summary>{t("スキル")} · {props.agent.skills.length}</summary>
      <small>{t("対話とタスクの指示に追加します。会議検索の権限や自動実行の設定は変わりません。")}</small>
      {error() && <p role="alert">{error()} <button type="button" onClick={load}>{t("再試行")}</button></p>}
      <For each={choices()} keyed={item=>item.key}>{item=><label>
        <input type="checkbox" checked={props.agent.skills.includes(item().key)}
          onChange={event=>edit({skills:event.currentTarget.checked ? [...props.agent.skills,item().key] : props.agent.skills.filter(key=>key!==item().key)})}/>
        <span>{item().label}</span>
      </label>}</For>
    </details>
  </>;
}

export function Routing(props:Pick<Props,"agent"|"edit">) {
  const {edit}=props;
  const t=createTranslator();
  const canRoute=()=>allowsAgentTool(chatToolPolicy(props.agent),"thread_launch");
  return <div class="worker-routing" data-setting="agent.smartRouting">
    <label><input type="checkbox" disabled={!canRoute()} checked={props.agent.smartRouting!==false}
      onChange={event=>edit({smartRouting:event.currentTarget.checked})}/>{t("モデルのスマートルーティング")}</label>
    <small>{!canRoute() ? t("ツールの制限により、会話から新しいタスクを依頼できません。")
      : props.agent.smartRouting!==false ? t("新しいタスクに合うモデルと推論強度を提案します。Databricks では他のワークスペースも候補になり、ホスト名とサービス名を会話中のモデルに送ります。依頼先は送信前に確認できます。")
      : t("新しいタスクには手動タスクのモデルを使います。")}</small>
  </div>;
}

export function Automation(props:Pick<Props,"agent"|"edit">) {
  const {edit}=props;
  const t=createTranslator();
  return <>
    <label data-setting="agent.automation"><input type="checkbox" checked={!props.agent.paused}
      onChange={event=>edit({paused:!event.currentTarget.checked})}/>{t("自動実行を有効にする（待機中のタスクも再開）")}</label>
    {!props.agent.paused && allowsAgentTool(chatToolPolicy(props.agent),"inbox_read") && <small>{t("未対応のイベントは件数だけを Bot のモデルに通知します。内容の共有と操作は毎回確認します。")}</small>}
  </>;
}

export function Dreaming(props:Pick<Props,"agent"|"edit"|"hasModel">) {
  const {edit}=props;
  const t=createTranslator(),language=createLanguage();
  return <>
    <label class="agent-dreaming"><input type="checkbox" checked={props.agent.dreaming} onChange={event=>edit({dreaming:event.currentTarget.checked})}/>
      {t("メモリーの自動整理（Dreaming）")}</label>
    <Show when={props.agent.dreaming}>
      <label class="agent-dream-time">{t("毎日の整理時刻")}
        <input type="time" required value={props.agent.dreamTime ?? defaultDreamTime} onChange={event=>edit({dreamTime:event.currentTarget.value})}/>
      </label>
      <small>{(language(),memoryStatus(props.agent,props.hasModel))}</small>
    </Show>
    <small>{t("チャットのたびに、先頭200行を参照情報としてモデルに送ります。")}</small>
  </>;
}

export function AgentFields(props:Props) {
  return <>
    <Routing agent={props.agent} edit={props.edit}/>
    <Instructions text={props.agent.soul} update={soul=>props.edit({soul})}/>
    <SharedSkills {...props}/>
    <WorkerTools agent={props.agent} edit={props.edit}/>
    <Automation agent={props.agent} edit={props.edit}/>
    <Dreaming agent={props.agent} edit={props.edit} hasModel={props.hasModel}/>
    <Instructions memory text={props.agent.memory} update={memory=>props.edit({memory})}/>
  </>;
}
