import { createEffect, createMemo, createSignal, Show } from "solid-js";
import { Cable, NotebookText, Radio, X } from "@lucide/solid";
import { isDraftAddress } from "../../contract/chat-draft";
import type { ChatClient, ChatWindowEntry, DetachedRequests } from "../../contract/chat-window";
import type { RequestClient } from "../../contract/request";
import { allowsMeetingTool, allowsUnboundServices, availableMeetingTools, chatToolPolicy } from "../../contract/agent-tools";
import { meetingAccessDescription } from "../meeting-access";
import { createServiceAccess, ServicePicker } from "./ServicePicker";
import { createTranslator } from "../language";

export type AccessAPI=Pick<ChatClient,"gateways"> & Pick<RequestClient<DetachedRequests>,"openGatewaySettings">;
type Options={
  api:AccessAPI;changes:EventTarget;entry:()=>ChatWindowEntry;worker:()=>boolean;enabled:()=>boolean;
};

export function createChatAccess({api,changes,entry,worker,enabled}:Options) {
  const [follow,listen]=createSignal(false);
  const [search,grant]=createSignal<boolean|"withCanvas"|"recentProjects">(false);
  const policy=createMemo(()=>chatToolPolicy(entry().agent,worker()));
  const tools=createMemo(()=>availableMeetingTools(policy()));
  const allows=(name:string)=>allowsMeetingTool(policy(),name);
  const organizing=()=>enabled() && search()==="recentProjects" && entry().location.scope==="personal" && isDraftAddress(entry().location.thread);
  const services=()=>enabled() && !organizing() && allowsUnboundServices(policy());
  const access=createServiceAccess(api,changes,services);
  const {selection}=access;
  const canFollow=()=>enabled() && !entry().location.scope && !selection().blocked && !selection().value;
  const followTranscript=()=>canFollow() && follow() || undefined;
  function searchMeetings() {
    if (!enabled() || !entry().location.scope || !tools().length || !search()) return;
    if (search()==="recentProjects") return organizing() ? "recentProjects" as const : undefined;
    return search()==="withCanvas" && allows("get_meeting_canvas") ? "withCanvas" as const : true as const;
  }
  function reset() {
    access.reset();
    grant(false);
    listen(false);
  }
  createEffect(()=>[enabled(),JSON.stringify(policy())] as const,([allowed,rules],previous)=>{
    if (!allowed || previous && previous[1]!==rules) reset();
  });
  const permissions=()=>({external:selection().value,searchMeetings:searchMeetings(),followTranscript:followTranscript()});
  return {...access,api,entry,services,tools,allows,canFollow,listen,grant,organizing,reset,permissions};
}

type Access=ReturnType<typeof createChatAccess>;
export function AccessOptions(props:{access:Access;disabled:boolean}) {
  const t=createTranslator();
  const {tools,allows,grant,canFollow,listen,permissions,entry,services}=props.access;
  return <div class="composer-access">
    <Show when={canFollow()}><label class="transcript-permission">
      <input type="checkbox" checked={!!permissions().followTranscript} disabled={props.disabled} onChange={event=>listen(event.currentTarget.checked)}/>
      {t("この会議の新しい発話も読み取る")}<small>{t("今回の回答中に限り、送信後に確定した発話もモデルに送れます。回答を停止すると読み取りも止まります。")}</small>
    </label></Show>
    <Show when={entry().location.scope}>
      <Show when={tools().length} fallback={<small>{t("この Bot は会議検索を利用できません。")}</small>}>
        <label><input type="checkbox" checked={!!permissions().searchMeetings} disabled={props.disabled} onChange={event=>grant(event.currentTarget.checked)}/>
          {t("今回だけ全会議の読み取りを許可")}<small>{meetingAccessDescription(tools())}
            {!permissions().external && allows("get_meeting_transcript") && t("（回答中に確定する発話を含む）")}</small></label>
        <Show when={permissions().searchMeetings && allows("get_meeting_canvas")}><label>
          <input type="checkbox" checked={permissions().searchMeetings==="withCanvas"} disabled={props.disabled}
            onChange={event=>grant(event.currentTarget.checked ? "withCanvas" : true)}/>
          {allows("update_meeting_canvas") ? t("キャンバスの読み取りと更新も許可") : t("キャンバスの読み取りも許可")}
        </label></Show>
      </Show>
    </Show>
    <Show when={!permissions().followTranscript} fallback={<small>{t("外部 MCP を使うには、新しい発話の読み取りを取り消してください。")}</small>}>
      <Show when={services()} fallback={<small>{t("Bot のツール制限により、外部サービスは利用できません。")}</small>}>
        <ServicePicker access={props.access} disabled={props.disabled} subscriptions={entry().location.scope!=="agent"}
          manage={()=>props.access.api.openGatewaySettings({})}/>
      </Show>
    </Show>
  </div>;
}

export function Grants(props:{access:Access;disabled:boolean;focus:()=>void}) {
  const t=createTranslator();
  const {selection,permissions,choose,listen,grant}=props.access;
  return <>
    <Show when={permissions().followTranscript}><button type="button" class="composer-grant follow-transcript" disabled={props.disabled}
      aria-label={t("新しい発話の読み取りを取り消す")} onClick={()=>{listen(false);props.focus();}}>
      <Radio/>{t("今回のみ · 新しい確定発話を含む")}<X/>
    </button></Show>
    <Show when={permissions().searchMeetings}><button type="button" class="composer-grant meeting-grant" disabled={props.disabled}
      aria-label={t("全会議の読み取りを取り消す")} onClick={()=>{grant(false);props.focus();}}>
      <NotebookText/>{permissions().searchMeetings==="withCanvas" ? t("今回のみ · 全会議とキャンバス") : t("今回のみ · 全会議")}<X/>
    </button></Show>
    <Show when={selection().value || selection().blocked}><button type="button" class="composer-grant service-grant" disabled={props.disabled}
      data-blocked={selection().blocked || undefined} aria-label={t("選択を解除")} aria-description={selection().value?.host}
      onClick={()=>{choose();props.focus();}}>
      <Cable/><bdi>{selection().value?.service ?? t("接続の確認が必要です")}</bdi><X/>
    </button></Show>
  </>;
}
