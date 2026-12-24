import { allowsMemoryReview } from "../../contract/ai-preferences";
import { disconnectModels } from "../../contract/model-preferences";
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
import type { Preferences, ProviderPreference } from "../../contract/preferences";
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
import { ModelKeys } from "./ModelKeys";
import { ProviderSettings } from "./ProviderSettings";
import { PiLaunchControls } from "./PiLaunchControls";
import { HarnessLaunch } from "./HarnessLaunch";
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
  const [models, setModels] = useState<Model[]>();
  const [managedInstalled,setManagedInstalled]=useState(false);
  const [managed,setManaged]=useState(false);
  const [installed,setInstalled] = useState(false);
  const catalog = useMemo(()=>modelCatalog(models ?? [],settings?.modelVisibility ?? {}),[models,settings?.modelVisibility]);
  const [accounts,setAccounts]=useState<Gateway[]>([]);
  const [operation, setBusy] = useState("");
  const [launchBusy, setLaunchBusy] = useState("");
  const busy = launchBusy || operation;
  const [providerConnecting, setProviderConnecting] = useState(false);
  const [googleConnecting, setGoogleConnecting] = useState(false);
  const [drive, setDrive] = useState<string>();
  const [error, setError] = useState("");
  const connecting = providerConnecting || googleConnecting;

  const [modelRequest]=useState(latestRequest);
  const [loadingModels,setLoadingModels]=useState(false);
  function reload(refresh=false) {
    setLoadingModels(true);
    return modelRequest.run(()=>api.models({refresh}),result=>{
      setModels(result);
      setLoadingModels(false);
    },reason=>{
      setLoadingModels(false);
      setModels(current=>current ?? []);
      throw reason;
    });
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
      setManaged(result.managed);
      setManagedInstalled(result.managedInstalled);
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
    setModels(undefined);
    if ((!installed || !draft.base.enablePi) && !draft.base.enableClaude && !draft.base.enableCodex) return;
    void reload().catch(reason=>setError(requestError(reason)));
    return modelRequest.cancel;
  },[api,installed,draft?.base.enablePi,draft?.base.enableClaude,draft?.base.enableCodex]);

  function update(patch: Partial<Preferences>) {
    setDraft(current => current && {...current,value:updateDraft(current.value,patch)});
  }

  function saveProvider<K extends ProviderPreference>(key:K,value:Preferences[K]) {
    if (!draft || busy || connecting) return;
    void perform(translate("保存中…"),async()=>{
      const saved=await api.setProviderPreference({key,value,previous:draft.base[key]});
      setDraft(current=>current && mergePreferences(current,{...current.base,[key]:saved}));
    });
  }

  function disconnected(host: string) {
    setDraft(current=>{
      if (!current) return current;
      const value=disconnectModels(current.value,host);
      return {...current,value:volumeHost(value.backupLocation)===host ? {...value,backupLocation:"mac"} : value};
    });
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
  const gateway = useGatewaySettings({api,installed,dreamHost:draft && allowsMemoryReview(draft.base) ? draft.base.dreamProvider : undefined,accounts,setAccounts,disabled:!!pending,lock:setProviderConnecting,reload,disconnected});
  const focus=destination.focus;
  const harness=selected ?? (focus==="providers.claude" ? "Claude" : focus==="providers.codex" ? "Codex" :
    focus?.startsWith("providers.") ? "Pi" : draft?.base.enableCodex ? "Codex" : draft?.base.enableClaude ? "Claude" : installed ? "Pi" : "Codex");
  useEffect(()=>{
    if (draft && !selected && destination===initial) select(harness);
  },[draft,selected,destination,initial,harness]);
  const key = `enable${harness}` as const;
  const group=catalog.filter(item=>harnessName(item)===harness);
  function refreshModels() {
    setError("");
    void reload(true).catch(reason=>setError(requestError(reason)));
  }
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
        {(["Codex","Claude","Pi"] as const).map(name=>{
          const setting = `enable${name}` as const;
          return <div key={name} className="harness-row">
            <button type="button" className="quiet" aria-label={name} data-setting={"providers."+name.toLowerCase()}
              disabled={!!pending} aria-pressed={harness===name} onClick={()=>select(name)}>
              <HarnessIcon name={name}/>
              <span><b>{name}</b>
                {name==="Pi" && <small>{installed ? version : translate("未検出")}</small>}</span>
            </button>
            <label><input type="checkbox" role="switch" aria-label={translate("{0} を使用",name)} checked={edit.settings[setting]}
              disabled={!!pending} onChange={event=>{select(harness);saveProvider(setting,event.target.checked);}}/></label>
          </div>;
        })}
      </div>
      <div className="harness-body" key={harness}>
        <fieldset className="details harness-config" disabled={!!pending} aria-labelledby="harness-title">
          <div className="harness-heading">
            <h2 id="harness-title"><HarnessIcon name={harness}/>{harness}</h2>
          </div>
          <HarnessLaunch setBusy={setLaunchBusy} revision={providerRevision} api={api} harness={harness}
            runtime={harness==="Pi" ? {managed,managedInstalled,installed,removed:()=>setManagedInstalled(false)} : undefined}
            changed={()=>{if (harness==="Pi") syncRuntime(n=>n+1);refreshModels();}}/>
          {edit.settings[key] && (harness!=="Pi" || installed) && <ModelVisibilitySettings loading={!models || loadingModels} catalog={group} visibility={edit.settings.modelVisibility}
            disabled={!!pending} update={modelVisibility=>saveProvider("modelVisibility",modelVisibility)} refresh={refreshModels}/>}
          {models && !loadingModels && !group.length && harness!=="Pi" && edit.settings[key] && !busy &&
            <small>{translate("モデルを取得できません。CLI のインストールとログインを確認してください。")}</small>}
        </fieldset>
        {harness==="Pi" && installed && <>
          <ModelKeys api={api} catalog={catalog} disabled={!!pending} lock={setProviderConnecting} reload={reload}/>
          {gateway.providers}
          <fieldset disabled={!!busy} className="details" data-setting="providers.accounts">
            <legend>{translate("サブスクリプション")}</legend>
            <ProviderSettings key={runtimeRevision} api={api} settings={edit.settings} reload={reload} disabled={connecting} lock={setProviderConnecting}/>
          </fieldset>
        </>}
      </div>
    </div>,
    connectors: <>
      {gateway.connectors}
      <button type="button" onClick={()=>{select("Pi");setDestination({page:"providers",focus:"providers.gateway"});}}>{translate("プロバイダーを開く")}</button>
    </>,
    runtime: <>
      <fieldset className="details" disabled={!!busy}>
        <legend>Pi {installed && version}</legend>
        <small data-setting="agents.managedPi" tabIndex={-1}>{translate(managed ? "Dahlia 管理の Pi を使用" : "外部の Pi を使用")}</small>
        <PiLaunchControls key={runtimeRevision} api={api} disabled={!!pending} changed={()=>{syncProvider(n=>n+1);refreshModels();}}/>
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
      </fieldset> : pages[step])}
    </SetupGuide>;
  }
  return <SettingsDialog launchBusy={!!launchBusy} workspace={workspace} initial={destination} dirty={dirty} close={close} save={()=>save(close)} pending={pending} error={error} resolve={resolve}
    pages={pages} resume={!!setup.resume} guide={dirty || resolve ? undefined : ()=>setGuiding(true)}/>;
}
