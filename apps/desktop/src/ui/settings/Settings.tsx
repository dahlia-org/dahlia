import type { Harness } from "../../contract/pi-launch";
import { harnessName } from "../../contract/provider";
import { HarnessIcon } from "../HarnessTabs";
import "./harness-settings.css";
import { requestError, translate } from "../language";
import { useEffect, useMemo, useState, type ReactNode } from "react";
import type { Client } from "../../contract/api";
import type { Model } from "../../contract/provider";
import { modelCatalog } from "../../contract/model-visibility";
import type { Gateway } from "../../contract/gateway";
import { volumeHost } from "../../contract/volume";
import type { Preferences } from "../../contract/preferences";
import { Skills } from "../Skills";
import { RecordingInputs } from "../RecordingInputs";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { mergePreferences, resolvePreferences, updateDraft, type PreferenceDraft } from "./preference-draft";
import { AppearanceSettings, DisplayLanguage } from "./AppearanceSettings";
import { BackupSettings } from "./BackupSettings";
import { StorageSettings } from "./StorageSettings";
import { DiagnosticSettings } from "./DiagnosticSettings";
import { ChatFileSettings } from "./ChatFileSettings";
import { useGatewaySettings } from "./GatewaySettings";
import { ChatSettings, ProfileSettings, SummarySettings, VisionSettings, WorkspaceSettings } from "./GenerationSettings";
import { MemorySettings } from "./MemorySettings";
import { GoogleSettings } from "./GoogleSettings";
import { LocalMcpSettings } from "./LocalMcpSettings";
import { MeetingLinkSettings } from "./MeetingLinkSettings";
import { ModelVisibilitySettings } from "./ModelVisibilitySettings";
import { Permissions } from "./Permissions";
import { MicrophoneTest } from "./MicrophoneTest";
import { ChatModelSettings, ProviderSettings } from "./ProviderSettings";
import { PiLaunchControls } from "./PiLaunchControls";
import { PluginSettings } from "./PluginSettings";
import { GeneralSettings } from "./GeneralSettings";
import { RecordingSettings, ScreenshotSettings } from "./RecordingSettings";
import { RecognitionLanguage } from "./RecognitionLanguage";
import { useSpeechCatalog } from "../SpeechOptions";
import { SubtitleSettings } from "./SubtitleSettings";
import { SettingsDialog } from "./SettingsDialog";
import { SetupGuide } from "./SetupGuide";
import type { SetupProgress } from "./setup-progress";
import { SearchSettings } from "./SearchSettings";
import type { Category } from "./categories";

export { useSetupProgress } from "./setup-progress";

type Props = {workspace:string; api:Client; changes:EventTarget; initial:{page:Category;focus?:string;guide?:boolean}; setup:SetupProgress; audioBusy:boolean; close:()=>void};

export function Settings({workspace, api, changes, initial, setup, audioBusy, close}: Props) {
  const speech = useSpeechCatalog(api);
  const [guiding, setGuiding] = useState(!!initial.guide);
  const [providerRevision,syncProvider]=useState(0);
  const [runtimeRevision,syncRuntime]=useState(0);
  const [selected,select]=useState<Harness>();
  const [destination,setDestination]=useState(initial);
  useEffect(()=>{setDestination(initial);select(undefined);},[initial]);
  const [draft, setDraft] = useState<PreferenceDraft>();
  const settings = draft?.value;
  const [version, setVersion] = useState("");
  const [models, setModels] = useState<Model[]>([]);
  const [installed,setInstalled] = useState(false);
  const catalog = useMemo(()=>modelCatalog(models,settings?.modelVisibility ?? {}),[models,settings?.modelVisibility]);
  const [accounts,setAccounts]=useState<Gateway[]>([]);
  const [busy, setBusy] = useState("");
  const [providerConnecting, setProviderConnecting] = useState(false);
  const [googleConnecting, setGoogleConnecting] = useState(false);
  const [drive, setDrive] = useState<string>();
  const [error, setError] = useState("");
  const connecting = providerConnecting || googleConnecting;

  const [modelRequest]=useState(latestRequest);
  function reload(refresh=false) {
    return modelRequest.run(()=>api.models({refresh}),setModels,reason=>{throw reason;});
  }

  async function perform(message: string, task: () => Promise<void>) {
    setError("");
    setBusy(message);
    try { await task(); } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(""); }
  }

  useEffect(() => {
    const request = latestRequest();
    const refresh = () => request.run(()=>api.settings({}),result=>{
      setDraft(current=>mergePreferences(current,result.preferences));
      setVersion(result.version);
      setInstalled(result.installed);
    },reason=>setError(String(reason)));
    const stop = observeWorkspace(changes,change=>{
      if (change.kind!=="preferences") return;
      if (change.providerAccounts) update({analyzeCaptures:false});
      void refresh();
    });
    void refresh();
    return ()=>{stop();request.cancel();};
  }, [api,changes]);

  useEffect(()=>{
    if (!draft) return;
    setModels([]);
    if (!installed && !draft.base.enableClaude && !draft.base.enableCodex) return;
    void reload().catch(reason=>setError(requestError(reason)));
    return modelRequest.cancel;
  },[api,installed,draft?.base.enableClaude,draft?.base.enableCodex]);

  function update(patch: Partial<Preferences>) {
    setDraft(current => current && {...current,value:updateDraft(current.value,patch)});
  }

  function disconnected(host: string) {
    if (volumeHost(settings?.backupLocation)===host) update({backupLocation:"mac"});
    if (settings?.provider === host) update({provider: "", model: ""});
    if (settings?.imageProvider === host) update({imageProvider: "", imageModel: ""});
    if (settings?.summaryProvider === host) update({summaryProvider: "", summaryModel: ""});
    if (settings?.summaryFallbackProvider === host) update({summaryFallbackProvider:"",summaryFallbackModel:""});
    if (settings?.imageFallbackProvider === host) update({imageFallbackProvider:"",imageFallbackModel:""});
    if (settings?.dreamProvider === host) update({dreamProvider: "", dreamModel: ""});
  }

  function switchProfile(source: "file" | "managed") {
    if (!settings) return;
    void perform(translate("プロフィールを切り替え中…"), async () => {
      const selected = await api.switchProfile({source, draft: settings.profile});
      if (selected) setDraft(current=>current && {...current,base:{...current.base,...selected},value:{...current.value,...selected}});
    });
  }

  function changeTriage(host:string) {
    if (!draft || connecting || busy) return;
    void perform(host ? translate("OpenJev を確認中…") : translate("保存中…"),async()=>{
      await api.setReviewTriage({host,previous:draft.base.triageHost});
      setDraft(current=>current && mergePreferences(current,{...current.base,triageHost:host}));
    });
  }

  function save(done: () => void) {
    if (!draft || draft.conflicts.length || connecting || busy) return;
    void perform(translate("保存中…"), async () => {
      await api.configure({preferences:draft.value,baseline:draft.base});
      setDraft(current => mergePreferences(undefined, current && current.base !== draft.base ? current.base : draft.value));
      done();
    });
  }

  function discard() {
    setError("");
    setDraft(current => current && mergePreferences(undefined, current.base));
  }

  const pending = busy || (!draft && !error ? translate("読み込み中…") : providerConnecting ? translate("プロバイダーの接続を処理中…") : googleConnecting ? translate("Google の接続を処理中…") : "");
  const edit = settings && {settings, update, disabled: !!busy};
  const microphoneTest = settings && <MicrophoneTest key={settings.locale} api={api} settings={settings} blocked={audioBusy}/>;
  const resolve = draft?.conflicts.length ? (keepEdits:boolean)=>setDraft(current=>current && resolvePreferences(current,keepEdits)) : undefined;
  const dirty = !!draft && JSON.stringify(draft.base) !== JSON.stringify(draft.value);
  const gateway = useGatewaySettings({api,installed,accounts,setAccounts,disabled:!!pending,lock:setProviderConnecting,reload,disconnected});
  const focus=destination.focus;
  const harness=selected ?? (focus==="providers.claude" ? "Claude" : focus==="providers.codex" ? "Codex" :
    focus?.startsWith("providers.") ? "Pi" : draft?.base.enableCodex ? "Codex" : draft?.base.enableClaude ? "Claude" : installed ? "Pi" : "Codex");
  const key=harness==="Claude" ? "enableClaude" : "enableCodex";
  const group=catalog.filter(item=>harnessName(item)===harness);
  const refreshModels=()=>perform(translate("読み込み中…"),()=>reload(true));
  const showModels=installed || !!models.length || !!settings?.model;
  const pages = edit && {
    general: <GeneralSettings {...edit}/>,
    workspace: <WorkspaceSettings {...edit}/>,
    tracing: <fieldset className="details"><legend>{translate("トレーシング")}</legend>
      <p>{translate("このバージョンではトレーシングの設定と送信に対応していません。")}</p>
    </fieldset>,
    recording: <RecordingSettings api={api} speech={speech} microphoneTest={microphoneTest} {...edit}/>,
    subtitles: <SubtitleSettings api={api} locales={speech.catalog?.locales ?? []} {...edit}/>,
    screenshots: <ScreenshotSettings {...edit}/>,
    appearance: <AppearanceSettings {...edit}/>,
    search: <SearchSettings api={api} {...edit}/>,
    permissions: <Permissions api={api} source={edit.settings.source} microphoneTest={microphoneTest}/>,
    meetingLinks: <MeetingLinkSettings api={api} {...edit}/>,
    calendar: <GoogleSettings api={api} {...edit} disabled={!!pending} lock={setGoogleConnecting} onDrive={setDrive}
      onDisconnect={() => {if (edit.settings.backupLocation==="drive") update({backupLocation:"mac"});}}/>,
    providers: <div className="harness-settings">
      <div className="harness-nav" role="group" aria-label={translate("プロバイダー")}>
        {(["Codex","Claude","Pi"] as const).map(name=><button key={name} type="button" className="quiet"
          aria-label={name} data-setting={"providers."+name.toLowerCase()} disabled={connecting} aria-pressed={harness===name} onClick={()=>select(name)}>
          <HarnessIcon name={name}/>
          <i data-on={name==="Pi" ? installed : edit.settings[name==="Claude" ? "enableClaude" : "enableCodex"]}/>
        </button>)}
      </div>
      <div className="harness-body" key={harness}>
        <fieldset className="details" disabled={!!pending}>
          <legend><HarnessIcon name={harness}/>{harness}</legend>
          {harness!=="Pi" && <>
            <label className="visibility-option"><span>{translate("{0} を使用",harness)}</span>
              <input type="checkbox" role="switch" checked={edit.settings[key]} onChange={event=>update({[key]:event.target.checked})}/>
            </label>
            <small>{translate("CLI のログインと接続先を使用します。保存後にモデルを選択してください。")}</small>
          </>}
          <PiLaunchControls key={providerRevision} api={api} disabled={!!pending} harness={harness} changed={()=>{if (harness==="Pi") syncRuntime(n=>n+1);void refreshModels();}}/>
          <small>{translate("起動設定は個別に保存され、次回の起動から反映されます。")}</small>
          {!!group.length && <ModelVisibilitySettings scoped catalog={group} visibility={edit.settings.modelVisibility}
            disabled={!!pending} update={modelVisibility=>update({modelVisibility})} refresh={refreshModels}/>}
          {!group.length && harness!=="Pi" && edit.settings[key] && !busy && <small>{translate(draft?.base[key] ?
            "モデルを取得できません。CLI のインストールとログインを確認してください。" : "設定を保存するとモデルを取得します。")}</small>}
          {!group.length && <button type="button" onClick={refreshModels}>{translate("モデルを再取得")}</button>}
        </fieldset>
        {harness==="Pi" && <>
          {installed && gateway.providers}
          <fieldset disabled={!!busy} className="details" data-setting="providers.accounts">
            <legend>Pi · {version}</legend>
            {!installed ? <div className="gateway-install" data-setting="providers.gateway">
              <small>{translate("Pi は任意です。外部 MCP の接続には Pi が必要です。")}</small>
              <button type="button" onClick={() => perform(translate("インストール中…"), async () => {
                setModels(await api.install({}));
                setInstalled(true);
              })}>{translate("内蔵 Bun で Pi をインストール")}</button>
            </div> : <ProviderSettings api={api} {...edit} catalog={catalog} reload={reload} disabled={connecting} lock={setProviderConnecting}/>}
          </fieldset>
        </>}
      </div>
    </div>,
    models: <fieldset className="details" disabled={!!busy}>
      <legend>{translate("モデル")}</legend>
      {showModels ? <>
        <ChatModelSettings installed={installed} api={api} {...edit} catalog={catalog} reload={reload} disabled={connecting} lock={setProviderConnecting}/>
        <ModelVisibilitySettings catalog={catalog} visibility={edit.settings.modelVisibility} disabled={!!pending}
          update={modelVisibility=>update({modelVisibility})} refresh={()=>perform(translate("読み込み中…"),()=>reload(true))}/>
      </> : <button type="button" onClick={()=>setDestination({page:"providers"})}>{translate("プロバイダーを開く")}</button>}
    </fieldset>,
    connectors: <>
      {gateway.connectors}
      <button type="button" onClick={()=>{select("Pi");setDestination({page:"providers",focus:"providers.gateway"});}}>{translate("プロバイダーを開く")}</button>
    </>,
    runtime: <>
      <fieldset className="details" disabled={!!busy}>
        <legend>Pi {version}</legend>
        <small data-setting="agents.managedPi" tabIndex={-1}>{translate(installed ? "Dahlia が管理する Pi はインストール済みです。" : "Dahlia が管理する Pi は未インストールです。")}</small>
        <PiLaunchControls key={runtimeRevision} api={api} disabled={!!pending} changed={()=>{syncProvider(n=>n+1);void refreshModels();}}/>
      </fieldset>
      <ChatSettings {...edit} catalog={catalog} triage={{accounts,change:changeTriage,connecting}}/>
    </>,
    generation: <SummarySettings {...edit} catalog={catalog}/>,
    vision: <VisionSettings {...edit} catalog={catalog}/>,
    profile: <ProfileSettings {...edit} switchProfile={switchProfile}/>,
    memory: <MemorySettings {...edit} api={api} changes={changes} catalog={catalog}/>,
    skills: <Skills api={api}/>,
    plugins: <PluginSettings api={api} disabled={!!pending} open={setDestination}/>,
    mcp: <LocalMcpSettings api={api} access={edit.settings.mcp} saved={draft?.base.mcp ?? edit.settings.mcp}
      update={mcp => update({mcp})} disabled={!!busy}/>,
    storage: <StorageSettings api={api} drive={drive} disabled={!!pending} lock={setProviderConnecting}
      changed={key=>{if (key===edit.settings.backupLocation) update({backupLocation:"mac"});}}
      open={page=>{if (page==="providers") select("Pi");setDestination({page,focus:page==="providers" ? "providers.gateway" : undefined});}}/>,
    backup: <BackupSettings api={api} location={edit.settings.backupLocation} drive={drive} connecting={connecting}
      disabled={!!busy} select={backupLocation => update({backupLocation})} manage={()=>setDestination({page:"storage"})}/>,
    diagnostics: <DiagnosticSettings api={api}/>,
    files: <ChatFileSettings api={api} disabled={!!busy}/>,
  } satisfies Record<Category, ReactNode>;
  if (guiding) {
    const step = setup.resume ?? "recording";
    return <SetupGuide progress={setup} close={close} pending={pending} error={error} resolve={resolve}
      settings={settings} dirty={dirty} save={save} discard={discard}>
      {edit && pages && step !== "review" && (step === "recording" ? <fieldset className="details" disabled={!!busy}>
        <DisplayLanguage {...edit}/>
        <RecordingInputs api={api} {...edit}/>
        <RecognitionLanguage speech={speech} {...edit}/>
      </fieldset> : step === "providers" ? <>{pages.providers}{showModels && pages.models}</> : pages[step])}
    </SetupGuide>;
  }
  return <SettingsDialog workspace={workspace} initial={destination} dirty={dirty} close={close} save={()=>save(close)} pending={pending} error={error} resolve={resolve}
    pages={pages} resume={!!setup.resume} guide={dirty || resolve ? undefined : ()=>setGuiding(true)}/>;
}
