import { createEffect, createSignal, For, onCleanup, Show } from "solid-js";
import { FileText, Folder, FolderOpen, FolderPlus, LockKeyhole, Plus, X } from "@lucide/solid";
import { fileLocationLimit, locationAlias, type ChatFileRequests, type FileLocation, type FilePermission } from "../../contract/chat-files";
import type { RequestClient } from "../../contract/request";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import "./chat-files.css";

export function ChatFileSettings(props:{api:RequestClient<ChatFileRequests>;disabled:boolean;lock:(busy:boolean)=>void}) {
  const t=createTranslator();
  const {api}=props;
  const [locations,setLocations]=createSignal<FileLocation[]>();
  const [feedback,notice]=createSignal<{target:string;error?:string}>();
  const full=()=>locations()?.length===fileLocationLimit;
  const work=()=>locations()?.find(item=>item.working);
  const others=()=>locations()?.filter(item=>!item.working) ?? [];
  let active=true;
  onCleanup(()=>{active=false;});
  async function update(target:string,operation:()=>Promise<FileLocation[]>) {
    notice({target});
    if (target!=="load") props.lock(true);
    try {
      const saved=await operation();
      if (active) {setLocations(saved);notice(undefined);}
    } catch (reason) {
      if (active) notice({target,error:requestError(reason)});
    } finally {
      if (target!=="load" && active) props.lock(false);
    }
  }
  const load=()=>update("load",()=>api.chatFileLocations({}));
  createEffect(()=>true,()=>{void load();});
  const choose=(working:boolean)=>update(working ? "work" : "add",()=>api.chooseChatLocation({working}));
  const change=(id:string,permission:FilePermission|"remove")=>update(id,()=>api.changeChatLocation({id,permission}));
  function Feedback(p:{target:string}) {
    return <Show when={feedback()?.target===p.target}>
      <small class="location-feedback" id={"location-"+p.target} role={feedback()?.error ? "alert" : "status"}>
        {feedback()?.error ?? t("アクセス権を確認中…")}
      </small>
    </Show>;
  }
  function row(item:FileLocation) {
    const Icon=item.directory ? Folder : FileText;
    const name=item.path.split("/").at(-1)!;
    return <li class="chat-location">
      <div class="location-name">
        <Icon aria-hidden="true"/>
        <div><strong>{name}</strong><code>{locationAlias(item)}</code><small dir="ltr">{item.path}</small></div>
      </div>
      <div class="location-controls">
        <select aria-label={t("{0} のアクセス権",name)} value={item.permission}
          aria-describedby={feedback()?.target===item.id ? "location-"+item.id : undefined}
          onChange={event=>{
            const next=event.currentTarget.value==="write" ? "write" : "read";
            event.currentTarget.value=item.permission;
            void change(item.id,next);
          }}>
          <option value="read">{t("読み取りのみ")}</option>
          <option value="write">{t("読み書き")}</option>
        </select>
        <button type="button" class="quiet" aria-label={t("{0} の許可を解除",name)} onClick={()=>change(item.id,"remove")}><X/></button>
      </div>
      <Feedback target={item.id}/>
    </li>;
  }
  return <fieldset class="chat-files" disabled={props.disabled} aria-busy={feedback() && !feedback()?.error ? "true" : "false"}>
    <legend>{t("チャットのファイル")}</legend>
    <p>{t("個人・会議チャットで使う場所を選びます。AI への送信とファイルの保存は、フルアクセスでも毎回確認します。")}</p>
    <Show when={locations()}>
      <div class="location-section" data-setting="agents.workingDirectory" tabindex={-1}>
        <h3>{t("作業フォルダ")}</h3>
        <Show when={work()} keyed fallback={<button type="button" class="location-choose" disabled={full()} onClick={()=>choose(true)}>
          <FolderPlus/>{t("作業フォルダを選択")}
        </button>}>{item=><><ul>{row(item)}</ul>
          <button type="button" class="quiet" onClick={()=>choose(true)}><FolderOpen/>{t("作業フォルダを変更")}</button></>}
        </Show>
        <Feedback target="work"/>
      </div>
      <div class="location-section" data-setting="agents.fileAccess" tabindex={-1}>
        <h3>{t("追加の許可")}</h3>
        <Show when={others().length}><ul><For each={others()}>{row}</For></ul></Show>
        <button type="button" class="quiet" disabled={full()} onClick={()=>choose(false)}><Plus/>{t("ファイルまたはフォルダを追加")}</button>
        <Feedback target="add"/>
        <Show when={full()}><small>{t("許可する場所は16件までです。")}</small></Show>
      </div>
      <div class="location-help"><LockKeyhole aria-hidden="true"/><div>
          <strong>{t(locations()?.length ? "この Mac にすぐ保存されます" : "ファイルへのアクセスはオフです")}</strong>
          <small>{locations()?.length ? t("チャットでは名前の横の短い ID で場所を指定できます。許可を変更すると、確認待ちのファイル操作は取り消されます。") :
            t("場所を追加すると、読み取りのみで開始します。保存も許可するには「読み書き」に変更します。")}</small>
          <small>{t("ホーム内の UTF-8 文書（TXT、Markdown、CSV、TSV）で、1件 64 KB まで。非表示項目、リンク、保護された場所は対象外です。")}</small>
        </div></div>
    </Show>
    <Feedback target="load"/>
    <Show when={!locations() && feedback()?.error}><button type="button" onClick={load}>{t("再試行")}</button></Show>
  </fieldset>;
}
