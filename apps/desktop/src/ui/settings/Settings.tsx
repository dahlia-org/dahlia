import { createEffect, createMemo, createSignal, onCleanup, Show } from "solid-js";
import { Compass, Network, Cable, BookOpen, Terminal, Box, Archive, Logs, Plug, Database, Bot, MessageSquare, UserRound, AudioLines, CalendarDays, Link2, LockKeyhole, Palette, Search, Settings2, X } from "@lucide/solid";
import { modelCatalog, type ModelOption } from "../../contract/model-visibility";
import type { ModelKeyProvider } from "../../contract/assistant";
import { Skills } from "../Skills";
import { PiLaunchControls } from "./PiLaunchControls";
import { PluginSettings } from "./PluginSettings";
import { AIAccounts } from "./AIAccounts";
import { AutoReviewDialog } from "../AutoReviewDialog";
import { DiagnosticSettings } from "./DiagnosticSettings";
import { LocalMcpSettings } from "./LocalMcpSettings";
import { SearchSettings } from "./SearchSettings";
import { BackupSettings } from "./BackupSettings";
import { StorageSettings } from "./StorageSettings";
import { ChatSettings } from "./ChatSettings";
import { ChatFileSettings } from "./ChatFileSettings";
import { ProfileSettings, SummarySettings, VisionSettings, WorkspaceSettings } from "./GenerationSettings";
import type { RequestClient } from "../../contract/request";
import type { Preferences, PreferenceRequests } from "../../contract/preferences";
import { GatewaySettings } from "./GatewaySettings";
import { ConnectionSettings } from "./ConnectionSettings";
import { disconnectModels } from "../../contract/model-preferences";
import { settingPages, type SettingsPage as Page } from "../../contract/setting-navigation";
import { previewAppearance } from "../appearance";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import type { Request } from "../setting-request";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { DisplayLanguage, AppearanceSettings } from "./AppearanceSettings";
import { CalendarSettings } from "./CalendarSettings";
import { Permissions } from "./Permissions";
import { SubtitleSettings } from "./SubtitleSettings";
import { RecordingInputs, RecordingSettings, ScreenshotSettings } from "./RecordingSettings";
import { MeetingLinkSettings } from "./MeetingLinkSettings";
import { GeneralSettings } from "./GeneralSettings";
import { autosave, unsaved, type Autosave } from "./autosave";
import { isProcessingPage } from "./meeting-processing";
import { MeetingProcessingFlow } from "./MeetingProcessingFlow";
import { moveCategory } from "./settings-keys";
import { SettingsSection } from "./SettingRow";
import { RecognitionLanguage } from "./RecognitionLanguage";
import { createSetup, SetupGuide } from "./SetupGuide";
import type { Marker } from "./setup-steps";
export { createSetup };
import { matchesSetupGuide, matchingCategories, parentPage, rememberCategory, savedCategory, settingsGroups } from "./categories";
import { updateDraft } from "./preference-draft";

const icons={
  connectors:Network,connections:Cable,runtime:Terminal,skills:BookOpen,plugins:Box,mcp:Plug,diagnostics:Logs,search:Search,backup:Archive,storage:Database,providers:Bot,
  general:Settings2,appearance:Palette,permissions:LockKeyhole,recording:AudioLines,
  profile:UserRound,chat:MessageSquare,calendar:CalendarDays,meetingLinks:Link2,
} satisfies Record<typeof settingsGroups[number]["pages"][number],typeof Terminal>;
function supported(id:string):id is Page {return Object.hasOwn(settingPages,id);}
type Destination={page:Page;focus?:string};
type API=RequestClient<Pick<PreferenceRequests,"settings"|"configure"|"meetingApplications"|"setSummaryDrive"|"switchProfile"|"setProviderPreference">>
  & Parameters<typeof LocalMcpSettings>[0]["api"] & Parameters<typeof DiagnosticSettings>[0]["api"]
  & Parameters<typeof GatewaySettings>[0]["api"] & Parameters<typeof ConnectionSettings>[0]["api"]
  & Parameters<typeof Skills>[0]["api"] & Parameters<typeof PiLaunchControls>[0]["api"] & Parameters<typeof PluginSettings>[0]["api"]
  & Parameters<typeof SearchSettings>[0]["api"]
  & Parameters<typeof BackupSettings>[0]["api"] & Parameters<typeof StorageSettings>[0]["api"]
  & Parameters<typeof ChatFileSettings>[0]["api"] & Parameters<typeof AutoReviewDialog>[0]["api"]
  & Parameters<typeof AIAccounts>[0]["api"] & Parameters<typeof SummarySettings>[0]["api"]
  & Parameters<typeof SubtitleSettings>[0]["api"] & Parameters<typeof RecordingSettings>[0]["api"]
  & Parameters<typeof Permissions>[0]["api"] & Parameters<typeof CalendarSettings>[0]["api"];
type Props={setup:ReturnType<typeof createSetup>;audioBusy:boolean;api:API;changes:EventTarget;workspace:string};

export function Settings(props:Props) {
  const t=createTranslator();
  const [destination,open]=createSignal<Destination>();
  const [connecting,lock]=createSignal(false);
  const home=()=>savedCategory(props.workspace);
  function reveal(event:Event) {
    event.preventDefault();
    const {destination:{page,focus},opener,resolve}=(event as CustomEvent<Request>).detail;
    const owner=opener?.closest("dialog.automation-list[open]") ??
      (page==="providers" ? opener?.closest("dialog.search-dialog[open]") : undefined);
    const blocked=Array.from(document.querySelectorAll("dialog[open]:not(.settings-dialog)"))
      .some(dialog=>!owner || !opener || !dialog.contains(opener));
    if (document.body.inert || blocked ||
        connecting() || !supported(page)) {
      resolve(false);return;
    }
    open({page:page==="general" && !focus ? home() : page,focus});resolve(true);
  }
  props.changes.addEventListener("revealSetting",reveal);
  onCleanup(()=>props.changes.removeEventListener("revealSetting",reveal));
  function show() {
    if (!document.querySelector("dialog[open]")) open({page:home()});
  }
  return <>
    <button aria-label={t("設定")} aria-keyshortcuts="Meta+," aria-description={t("設定 (⌘,)")} aria-haspopup="dialog" onClick={show}><Settings2/></button>
    <Show when={destination() ?? (props.setup.opened() ? {page:"recording" as const} : undefined)}>{route=><SettingsDialog {...props} connecting={connecting()} lock={lock} destination={route()} close={()=>{props.setup.close();open(undefined);}}/>}</Show>
  </>;
}

function SettingsDialog(props:Props & {connecting:boolean;lock:(value:boolean)=>void;destination:Destination;close:()=>void}) {
  const t=createTranslator(),language=createLanguage();
  const {api,changes,setup}=props;
  const guide=setup.opened;
  const guideTitle=()=>t(setup.resume() ? "初期設定を再開" : "初期設定ガイド");
  const step=()=>setup.resume() ?? "recording";
  const [query,search]=createSignal("");
  const [selected,select]=createSignal<Page>("general");
  const matches=createMemo(()=>matchingCategories(query()).map(item=>item.id));
  const page=()=>matches().find(id=>id===selected()) ?? matches()[0];
  const visitedSkills=createMemo<boolean>(previous=>page()==="skills" || !!previous);
  let focusFlow=false;
  function filter(text:string) {
    const visible=page();
    if (visible) select(visible);
    search(text);
  }
  const title=(id:Page)=>settingPages[id][language()];
  const [error,fail]=createSignal("");
  const errorMessage=(reason:string)=>{language();return requestError(reason);};
  let current:Autosave={status:{kind:"idle"}};
  const [state,display]=createSignal(current);
  const value=()=>state().draft?.value;
  const saving=()=>state().status.kind==="saving";
  const blocked=()=>state().exit==="blocked";
  const conflict=()=>!!state().draft?.conflicts.length;
  const read=latestRequest(),models=latestRequest();
  const [choices,setChoices]=createSignal<ModelOption[]>();
  const [keys,setKeys]=createSignal<ModelKeyProvider[]>([]);
  const [keyError,keyFailed]=createSignal(false);
  const [loadingModels,loading]=createSignal(false);
  const [modelError,modelFailed]=createSignal("");
  const [review,showReview]=createSignal(false);
  const [busy,setBusy]=createSignal("");
  const visibility=createMemo(()=>value()?.modelVisibility);
  const catalog=createMemo(()=>modelCatalog(choices() ?? [],visibility() ?? {}));
  const needsModels=()=>guide() ? step()==="providers" : page()==="generation" || page()==="vision" || page()==="chat" || page()==="providers";
  function loadModels(refresh=false) {
    modelFailed("");loading(true);
    void models.run(()=>api.settingsModels({refresh}),result=>{
      setChoices(result.models);
      if (result.keyProviders) setKeys(result.keyProviders);
      keyFailed(!result.keyProviders);loading(false);
    },reason=>{modelFailed(String(reason));loading(false);});
  }
  function reloadAccounts() {
    models.cancel();
    setChoices(undefined);
    return refresh();
  }
  function saveVisibility(value:Preferences["modelVisibility"]) {
    const previous=current.draft!.base.modelVisibility;
    void apply(t("保存中…"),async()=>({modelVisibility:await api.setProviderPreference({key:"modelVisibility",previous,value})}));
  }
  createEffect(()=>!!value() && needsModels() && !choices(),needed=>{if (needed) loadModels();});
  onCleanup(models.cancel);
  let active=true,timer:ReturnType<typeof setTimeout>|undefined;
  let dialog!:HTMLDialogElement,field!:HTMLInputElement;
  function dispatch(event:Parameters<typeof autosave>[1]) {
    current=autosave(current,event);
    display(current);
    return current;
  }
  const [version,setVersion]=createSignal("");
  function refresh() {
    return read.run(()=>api.settings({}),result=>{setVersion(result.version);dispatch({type:"received",preferences:result.preferences});},reason=>fail(String(reason)));
  }
  async function flush() {
    clearTimeout(timer);
    if (!active || current.status.kind==="saving") return;
    const {status}=dispatch({type:"send"});
    if (status.kind==="idle" && current.exit==="waiting") return proceed();
    if (status.kind==="pending" && status.invalid) fail(status.invalid);
    if (status.kind!=="saving") return;
    try {
      await api.configure({preferences:status.snapshot,baseline:status.baseline});
      if (!active) return;
      read.cancel();
      dispatch({type:"saved"});
      if (!current.exit) void refresh();
      void flush();
    } catch (reason) {
      if (!active) return;
      await refresh();
      if (!active) return;
      const error=String(reason);
      dispatch({type:"failed",error});fail(error);
      if (!current.exit && !current.draft?.conflicts.length && unsaved(current.draft)) void flush();
    }
  }
  function update(patch:Partial<Preferences>) {
    fail("");
    dispatch({type:"edit",change:settings=>updateDraft(settings,patch)});
    clearTimeout(timer);
    timer=setTimeout(flush,"textSize" in patch || "language" in patch || "summaryPrompt" in patch || "profile" in patch || "instructions" in patch ? 600 : 0);
  }
  async function apply(message:string,operation:()=>Promise<Partial<Preferences>|null>) {
    if (saving() || props.connecting || current.exit) return;
    clearTimeout(timer);read.cancel();
    props.lock(true);setBusy(message);fail("");
    try {
      const patch=await operation();
      if (patch && active) {
        read.cancel();
        dispatch({type:"applied",change:settings=>({...settings,...patch})});
      }
    } catch (reason) {if (active) fail(String(reason));}
    finally {
      if (active) {
        props.lock(false);setBusy("");
        void refresh();
        if (unsaved(current.draft)) void flush();
      }
    }
  }
  function saveDrive(email:string) {
    const previous=current.draft!.base.summaryDriveEmail;
    void apply(t("保存中…"),async()=>({summaryDriveEmail:await api.setSummaryDrive({email,previous})}));
  }
  function switchProfile(source:"file"|"managed") {
    const draft=current.draft!.value.profile;
    void apply(t("プロフィールを切り替え中…"),()=>api.switchProfile({source,draft}));
  }
  let afterSave=props.close;
  function proceed() {
    dispatch({type:"stay"});
    fail("");
    afterSave();
  }
  function move(target:Marker|"pause") {
    if (target===step()) return;
    leave(()=>{
      if (target!=="pause") setup.remember(target);
      if (target==="pause" || target==="done") props.close();
    });
  }
  function leave(action=props.close) {
    if (current.exit || props.connecting) return;
    if (!unsaved(current.draft) && current.status.kind!=="saving") return action();
    afterSave=action;
    dispatch({type:"leave"});void flush();
  }
  function resolve(keepEdits:boolean) {dispatch({type:"resolve",keepEdits});fail("");void flush();}
  createEffect(()=>true,()=>{dialog.showModal();void refresh();});
  createEffect(()=>props.destination,destination=>{search("");select(destination.page);});
  createEffect(()=>value(),preferences=>{if (preferences) previewAppearance(preferences);});
  createEffect(()=>[page(),query()],()=>{
    focusFlow=false;
    dialog.querySelector<HTMLElement>("nav [aria-current]")?.scrollIntoView({block:"nearest",inline:"nearest"});
  });
  let revealed:Destination|undefined;
  createEffect(()=>!guide() && value() && page()===props.destination.page && props.destination,route=>{
    if (!route || !route.focus || route===revealed) return;
    revealed=route;
    if (route.page==="chat" && (route.focus==="agents.autoReviewModel" || route.focus==="agents.autoReviewTriage")) {
      showReview(true);return;
    }
    const row=Array.from(dialog.querySelectorAll<HTMLElement>("[data-setting]")).find(el=>el.dataset.setting===route.focus);
    const control=row?.querySelector<HTMLElement>('input:checked:not(:disabled),button[aria-pressed=true]:not(:disabled)') ??
      row?.querySelector<HTMLElement>("input:not(:disabled),button:not(:disabled),select:not(:disabled),textarea:not(:disabled)");
    if (row && !control) row.tabIndex=-1;
    (control ?? row ?? dialog.querySelector<HTMLElement>("section[data-category]:not([hidden])"))?.focus();
  });
  onCleanup(observeWorkspace(changes,event=>{
    if (event.kind!=="preferences") return;
    if (event.providerAccounts) {
      models.cancel();
      if (needsModels()) loadModels(true);
      else setChoices(undefined);
    }
    if (!busy()) void refresh();
  }));
  onCleanup(()=>{
    active=false;clearTimeout(timer);read.cancel();dialog.close();
    // Restoring the saved language updates signals in the other mounted views.
    queueMicrotask(()=>previewAppearance());
  });
  function navigate(id:Page) {search("");choose(id);}
  function choose(id:Page) {
    select(id);rememberCategory(props.workspace,id);
  }
  function contents(id:Page,settings:()=>Preferences) {
    return <>
    <Show when={needsModels() && modelError()}><div role="alert">{errorMessage(modelError())} <button type="button" onClick={()=>loadModels(true)}>{t("再試行")}</button></div></Show>
    <Show when={id==="providers" && keyError() && !modelError()}><div role="alert">{t("キーチェーンを確認できません。")}
      <button type="button" disabled={loadingModels() || props.connecting} onClick={()=>loadModels(true)}>{t("再試行")}</button></div></Show>
    {id==="providers" ? <AIAccounts api={api} lock={props.lock} catalog={catalog()} keys={keys()}
      keysDisabled={keyError() || !!modelError() || loadingModels()} disabled={!!state().exit || props.connecting || saving() || unsaved(state().draft)}
      visibility={settings().modelVisibility} update={saveVisibility} loading={loadingModels()} refresh={()=>loadModels(true)}
      changed={()=>{void refresh();loadModels(true);}}/> :
      id==="connections" ? <ConnectionSettings api={api} disabled={!!state().exit || props.connecting}
        lock={props.lock} reload={reloadAccounts} openAccounts={()=>navigate("providers")}/> :
      id==="connectors" ? <>
        <GatewaySettings api={api} disabled={!!state().exit || props.connecting} lock={props.lock} reload={reloadAccounts}
          disconnected={host=>dispatch({type:"applied",change:current=>disconnectModels(current,host)})}/>
        <div class="actions">
          <button type="button" onClick={()=>navigate("providers")} disabled={props.connecting}>{t("AI アカウントを開く")}</button>
          <button type="button" onClick={()=>navigate("connections")} disabled={props.connecting}>{t("チャットとオートメーションの MCP を管理")}</button>
        </div>
      </> :
      id==="plugins" ? <PluginSettings api={api} disabled={!!state().exit || props.connecting} open={()=>showReview(true)}/> :
      id==="runtime" ? <details class="account-advanced" open={props.destination.focus?.startsWith("agents.")}>
        <summary>{t("詳細設定")}</summary><fieldset class="details" disabled={!!state().exit}>
          <small>Pi SDK · {version()}</small>
          <PiLaunchControls api={api} disabled={props.connecting} changed={()=>{models.cancel();setChoices(undefined);}}/>
        </fieldset>
      </details> :
      id==="diagnostics" ? <DiagnosticSettings api={api}/> :
      id==="mcp" ? <LocalMcpSettings api={api} access={settings().mcp} savedAccess={state().draft!.base.mcp}
        update={mcp=>update({mcp})} disabled={!!state().exit || props.connecting}/> :
      id==="search" ? <SearchSettings api={api} settings={settings()} saved={state().draft!.base} update={update} disabled={!!state().exit}/> :
      id==="backup" ? <BackupSettings api={api} location={settings().backupLocation} manage={()=>navigate("storage")}
      disabled={!!state().exit || settings().backupLocation!==state().draft?.base.backupLocation}
      select={backupLocation=>update({backupLocation})}/> :
      id==="storage" ? <StorageSettings api={api} open={navigate} changed={refresh} lock={props.lock}
        disabled={!!state().exit || props.connecting || saving() || unsaved(state().draft)}/> :
      id==="chat" ? <>
      <ChatSettings settings={settings()} update={update} catalog={catalog()} openReview={()=>showReview(true)}
        disabled={!!state().exit || props.connecting}/>
      <ChatFileSettings api={api} disabled={!!state().exit || props.connecting} lock={props.lock}/>
    </> : id==="generation" ? <SummarySettings api={api} settings={settings()} catalog={catalog()} update={update} saveDrive={saveDrive}
      saving={saving()} disabled={!!state().exit || props.connecting}/> :
      id==="vision" ? <VisionSettings settings={settings()} catalog={catalog()} update={update} disabled={!!state().exit}/> :
      id==="workspace" ? <WorkspaceSettings settings={settings()} update={update} disabled={!!state().exit}/> :
      id==="profile" ? <ProfileSettings settings={settings()} update={update} busy={saving() || !!state().draft?.conflicts.includes("profile")}
        switchProfile={switchProfile} disabled={!!state().exit || props.connecting}/> :
      id==="permissions" ? <Permissions api={api} settings={settings()} blocked={props.audioBusy}/> :
      id==="recording" ? <RecordingSettings blocked={props.audioBusy} api={api} settings={settings()} update={update} disabled={!!state().exit}/> :
      id==="subtitles" ? <SubtitleSettings api={api} settings={settings()} update={update} disabled={!!state().exit}/> :
      id==="screenshots" ? <ScreenshotSettings settings={settings()} update={update} disabled={!!state().exit}/> :
      id==="calendar" ? <CalendarSettings api={api} settings={settings()} update={update} lock={props.lock}
      disabled={!!state().exit || props.connecting} dirty={saving() || unsaved(state().draft)}/> :
      id==="meetingLinks" ? <MeetingLinkSettings api={api} settings={settings()} update={update} disabled={!!state().exit}/> :
      id==="appearance" ? <AppearanceSettings settings={settings()} update={update} disabled={!!state().exit}/> :
      <GeneralSettings settings={settings()} update={update} disabled={!!state().exit}/>}
    </>;
  }
  return <><dialog class={guide() ? "settings setup-guide" : "settings settings-dialog"}
    aria-label={guide() ? t("初期設定ガイド") : t("設定")} ref={dialog}
    onClick={event=>{if (!guide() && clickedBackdrop(event)) leave();}}
    onCancel={event=>{if (event.target===dialog) {event.preventDefault();leave();}}}
    onKeyDown={event=>{
      if (event.defaultPrevented || event.isComposing || event.keyCode===229) return;
      if (!guide() && event.metaKey && event.key.toLowerCase()==="f") {event.preventDefault();field.focus();field.select();}
      if (event.key==="Escape" && blocked()) {event.preventDefault();dispatch({type:"stay"});}
      else if (!guide() && event.key==="Escape" && !props.connecting && query()) {event.preventDefault();filter("");field.focus();}
    }}>
    <Show when={guide()} fallback={<>
    <div class="session">
      <div class="settings-search"><Search/>
        <input type="search" disabled={props.connecting} ref={field} placeholder={t("設定を検索")} aria-label={t("設定を検索")} aria-keyshortcuts="Meta+F"
          value={query()} onInput={event=>filter(event.currentTarget.value)}
          onKeyDown={event=>{
            if (event.isComposing) return;
            if (!page()) {
              if (event.key==="Enter" && matchesSetupGuide(query()) && value()) {event.preventDefault();leave(setup.open);}
              return;
            }
            if (event.key==="Enter") {event.preventDefault();dialog.querySelector<HTMLElement>("section[data-category]:not([hidden])")?.focus();}
            if (event.key==="ArrowDown") {event.preventDefault();dialog.querySelector<HTMLElement>("nav [aria-current]")?.focus();}
          }}/>
        <Show when={!query()}><kbd aria-hidden="true">⌘F</kbd></Show>
      </div>
      <h2><span>{t("設定")}　/　</span>{page() ? title(page()!) : t("検索")}</h2>
      <button aria-label={t("閉じる")} disabled={props.connecting} onClick={()=>leave()}><X/></button>
    </div>
    <div class="settings-pages">
      <nav aria-label={t("設定のカテゴリ")} onKeyDown={event=>moveCategory(event,event.currentTarget,field)}>
        {settingsGroups.map(group=>{
          const first=(id:Page)=>matches().find(match=>parentPage(match)===id);
          return <Show when={group.pages.some(first)}><div class="settings-group">
            <h3 class={"hidden" in group ? "sr-only" : undefined}>{t(group.title)}</h3>
            {group.pages.map(id=>{
              const Icon=icons[id];
              return <Show when={first(id)}>{target=>
                <button type="button" disabled={props.connecting} data-page={id}
                  aria-current={page() && parentPage(page()!)===id ? "page" : undefined} onClick={()=>choose(target())}>
                  <Icon aria-hidden="true"/>{title(id)}
                </button>}
              </Show>;
            })}
          </div></Show>;
        })}
        <Show when={matchesSetupGuide(query())}>
          <button type="button" class="guide-link" disabled={props.connecting || !value()} onClick={()=>leave(setup.open)}
            aria-current={!page() ? "page" : undefined}><Compass/>{guideTitle()}</button>
        </Show>
      </nav>
      <form id="preferences" onSubmit={event=>{event.preventDefault();void flush();}}>
        <Show when={value()} fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>{settings=><>
          <Show when={!page()}>
            <Show when={matchesSetupGuide(query())} fallback={<p role="status">{t("該当する設定がありません。")}</p>}>
              <div class="guide-result"><Compass/><h2>{guideTitle()}</h2>
                <p>{t("録音と言語、アクセス権、AI、カレンダーの設定を順に確認できます。")}</p>
                <button type="button" disabled={props.connecting} onClick={()=>leave(setup.open)}>{guideTitle()}</button>
              </div>
            </Show>
          </Show>
          <Show when={page()!=="skills" && page()} keyed>{id=>
            <section data-category={id} aria-label={title(id)} tabindex={-1}>
              {isProcessingPage(id) && <MeetingProcessingFlow active={id} focus={focusFlow} select={target=>{
                focusFlow=target!==id;
                navigate(target);
              }}/>}
              {contents(id,settings)}
            </section>}
          </Show>
          <Show when={visitedSkills()}><section data-category="skills" hidden={page()!=="skills"} aria-label={title("skills")} tabindex={-1}>
            <Skills api={api} changes={changes}/>
          </section></Show>
        </>}</Show>
      </form>
    </div>
    </>}>
      <SetupGuide step={step()} settings={value()} pending={props.connecting || !!state().exit}
        conflict={conflict()} failed={setup.failed()} move={move}>
        {id=>id==="recording" ?
          <fieldset class="details" disabled={!!state().exit}>
            <SettingsSection>
              <DisplayLanguage settings={value()!} update={update}/>
              <RecordingInputs settings={value()!} update={update} api={api} disabled={!!state().exit}/>
            </SettingsSection>
            <SettingsSection><RecognitionLanguage settings={value()!} update={update} api={api}/></SettingsSection>
          </fieldset> : contents(id,()=>value()!)}
      </SetupGuide>
    </Show>
    <Show when={busy() || saving() || error() || conflict() || blocked()}><div class="settings-actions">
      <Show when={busy() || saving()}><p role="status">{busy() || t("保存中…")}</p></Show>
      <Show when={error()}><p role="alert">{errorMessage(error())}
        <Show when={!value()}><button onClick={()=>{fail("");void refresh();}}>{t("再試行")}</button></Show>
      </p></Show>
      <Show when={blocked()} fallback={<Show when={conflict() && !saving()}><div class="setting-conflict" role="alert">
        <span>{t("編集中の項目が別の画面で変更されました。")}</span>
        <button onClick={()=>resolve(false)}>{t("保存済みの値を使う")}</button>
        <button onClick={()=>resolve(true)}>{t("編集中の値を残す")}</button>
      </div></Show>}>
        <div class="setting-conflict" role="alert"><span>{t("変更を破棄しますか？")}</span>
          <button onClick={()=>dispatch({type:"stay"})}>{t("編集を続ける")}</button>
          <button onClick={()=>{dispatch({type:"discard"});proceed();}}>{t("変更を破棄")}</button>
        </div>
      </Show>
    </div></Show>
  </dialog>
  <Show when={review()}><AutoReviewDialog api={api} close={()=>{showReview(false);void refresh();}}/></Show></>;
}
