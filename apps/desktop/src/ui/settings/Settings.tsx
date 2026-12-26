import { disconnectModels } from "../../contract/model-preferences";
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
import { AutoReviewDialog } from "../AutoReviewDialog";
import { RecordingInputs } from "../RecordingInputs";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { useAutosave } from "./useAutosave";
import { AppearanceSettings, DisplayLanguage } from "./AppearanceSettings";
import { BackupSettings } from "./BackupSettings";
import { StorageSettings } from "./StorageSettings";
import { DiagnosticSettings } from "./DiagnosticSettings";
import { ChatFileSettings } from "./ChatFileSettings";
import { ConnectionSettings } from "./ConnectionSettings";
import { AIAccounts } from "./AIAccounts";
import { useGatewaySettings } from "./GatewaySettings";
import { ChatSettings, ProfileSettings, SummarySettings, VisionSettings, WorkspaceSettings } from "./GenerationSettings";
import { GoogleSettings } from "./GoogleSettings";
import { LocalMcpSettings } from "./LocalMcpSettings";
import { MeetingLinkSettings } from "./MeetingLinkSettings";
import { ModelVisibilitySettings } from "./ModelVisibilitySettings";
import { Permissions } from "./Permissions";
import { MicrophoneTest } from "./MicrophoneTest";
import { ModelKeys } from "./ModelKeys";
import { PiLaunchControls } from "./PiLaunchControls";
import { HarnessLaunch } from "./HarnessLaunch";
import { PluginSettings } from "./PluginSettings";
import { GeneralSettings } from "./GeneralSettings";
import { SettingsSection } from "./SettingRow";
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

function AccountDetails({focus,children}:{focus?:string;children:ReactNode}) {
  const [open,setOpen]=useState(focus==="agents.modelVisibility" || !!focus?.startsWith("providers."));
  const [visited,visit]=useState(open);
  return <details className="account-advanced" open={open} onToggle={event=>{
    setOpen(event.currentTarget.open);
    if (event.currentTarget.open) visit(true);
  }}>
    <summary>{translate("詳細設定")}</summary>
    {visited && <div hidden={!open}>{children}</div>}
  </details>;
}

type Props = {workspace:string; api:Client; changes:EventTarget; initial:{page:Category;focus?:string;guide?:boolean}; setup:SetupProgress; audioBusy:boolean; close:()=>void};

export function Settings({workspace, api, changes, initial, setup, audioBusy, close}: Props) {
  const speech = useSpeechCatalog(api);
  const [guiding, setGuiding] = useState(!!initial.guide);
  const [providerRevision,syncProvider]=useState(0);
  const [accountRevision,syncAccounts]=useState(0);
  const [runtimeRevision,syncRuntime]=useState(0);
  const [destination,setDestination]=useState(initial);
  const [reviewOpen,setReviewOpen]=useState(false);
  const openReview=()=>setReviewOpen(true);
  useEffect(()=>{
    if (initial.page==="chat" && (initial.focus==="agents.autoReviewModel" || initial.focus==="agents.autoReviewTriage")) openReview();
  },[initial]);
  useEffect(()=>{setDestination(initial);},[initial]);
  const [operation, setBusy] = useState("");
  const [launchBusy, setLaunchBusy] = useState("");
  const busy = launchBusy || operation;
  const autosave = useAutosave(api,!!busy);
  const {draft, update} = autosave;
  const settings = draft?.value;
  const [version, setVersion] = useState("");
  const [models, setModels] = useState<Model[]>();
  const [managedInstalled,setManagedInstalled]=useState(false);
  const [managed,setManaged]=useState(false);
  const [installed,setInstalled] = useState(false);
  const catalog = useMemo(()=>modelCatalog(models ?? [],settings?.modelVisibility ?? {}),[models,settings?.modelVisibility]);
  const [accounts,setAccounts]=useState<Gateway[]>([]);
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
    const refresh = ():Promise<void> => {
      const saves = autosave.saves();
      return request.run(()=>api.settings({}),result=>{
        if (autosave.saves()!==saves) return void refresh();
        autosave.received(result.preferences);
        setVersion(result.version);
        setInstalled(result.installed);
        setManaged(result.managed);
        setManagedInstalled(result.managedInstalled);
      },reason=>setError(String(reason)));
    };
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
    if (!installed || !draft.base.enablePi) return;
    void reload().catch(reason=>setError(requestError(reason)));
    return modelRequest.cancel;
  },[api,installed,draft?.base.enablePi]);

  function saveProvider<K extends ProviderPreference>(key:K,value:Preferences[K]) {
    if (!draft || busy || connecting) return;
    void perform(translate("保存中…"),async()=>{
      const saved=await api.setProviderPreference({key,value,previous:draft.base[key]});
      autosave.applied(current=>({...current,[key]:saved}));
    });
  }

  function disconnected(host: string) {
    autosave.applied(current=>disconnectModels(current,host));
    if (settings && volumeHost(settings.backupLocation)===host) update({backupLocation:"mac"});
  }

  function switchProfile(source: "file" | "managed") {
    if (!settings) return;
    void perform(translate("プロフィールを切り替え中…"), async () => {
      const selected = await api.switchProfile({source, draft: settings.profile});
      if (selected) autosave.applied(current=>({...current,...selected}));
    });
  }

  const pending = busy || (!draft && !error ? translate("読み込み中…") : providerConnecting ? translate("プロバイダーの接続を処理中…") : googleConnecting ? translate("Google の接続を処理中…") : "");
  const status = pending || (autosave.slow ? translate("保存中…") : "");
  const edit = settings && {settings, update, disabled: !!busy};
  const microphoneTest = settings && <MicrophoneTest key={settings.locale} api={api} settings={settings} blocked={audioBusy}/>;
  const resolve = autosave.status.kind!=="saving" && draft?.conflicts.length ? autosave.resolve : undefined;
  const gateway = useGatewaySettings({api,installed,accounts,setAccounts,disabled:!!pending,lock:setProviderConnecting,reload,disconnected});
  const focus=destination.focus;
  function refreshModels() {
    setError("");
    void reload(true).catch(reason=>setError(requestError(reason)));
  }
  const pages = edit && {
    general: <GeneralSettings {...edit}/>,
    workspace: <WorkspaceSettings {...edit}/>,
    recording: <RecordingSettings api={api} speech={speech} microphoneTest={microphoneTest} {...edit}/>,
    subtitles: <SubtitleSettings api={api} locales={speech.catalog?.locales ?? []} {...edit}/>,
    screenshots: <ScreenshotSettings {...edit}/>,
    appearance: <AppearanceSettings {...edit}/>,
    search: <SearchSettings api={api} saved={draft!.base} {...edit}/>,
    permissions: <Permissions api={api} source={edit.settings.source} microphoneTest={microphoneTest}/>,
    meetingLinks: <MeetingLinkSettings api={api} {...edit}/>,
    calendar: <GoogleSettings api={api} {...edit} disabled={!!pending} lock={setGoogleConnecting} onDrive={setDrive}
      onDisconnect={() => {if (edit.settings.backupLocation==="drive") update({backupLocation:"mac"});}}/>,
    providers: <>
      <AIAccounts key={`${accountRevision}:${runtimeRevision}`} api={api}
        disabled={!!pending} lock={setProviderConnecting} prepared={()=>syncProvider(n=>n+1)} reload={refreshModels}/>
      <AccountDetails key={focus} focus={focus}>
      <div className="harness-body" data-setting="providers.pi">
        <fieldset className="details harness-config" disabled={!!pending} aria-labelledby="harness-title">
          <div className="harness-heading">
            <h2 id="harness-title">Pi SDK · {installed ? version : translate("未検出")}</h2>
            <input type="checkbox" role="switch" aria-label={translate("{0} を使用","Pi")} checked={edit.settings.enablePi}
              onChange={event=>saveProvider("enablePi",event.target.checked)}/>
          </div>
          <HarnessLaunch setBusy={setLaunchBusy} revision={providerRevision} api={api} harness="Pi"
            runtime={{managed,managedInstalled,installed,removed:()=>setManagedInstalled(false)}}
            changed={()=>{syncRuntime(n=>n+1);refreshModels();}}/>
          {edit.settings.enablePi && installed && <ModelVisibilitySettings loading={!models || loadingModels} catalog={catalog} visibility={edit.settings.modelVisibility}
            disabled={!!pending} update={modelVisibility=>saveProvider("modelVisibility",modelVisibility)} refresh={refreshModels}/>}
        </fieldset>
        {installed && <>
          <ModelKeys api={api} catalog={catalog} disabled={!!pending} lock={setProviderConnecting} reload={reload}/>
          {gateway.providers}
        </>}
      </div>
      </AccountDetails></>,
    connections: <ConnectionSettings api={api} reload={()=>{syncAccounts(n=>n+1);refreshModels();}}/>,
    connectors: <details className="account-advanced" open={focus?.startsWith("connectors.") || undefined}>
      <summary>{translate("詳細設定")}</summary>
      {gateway.connectors}
      <button type="button" onClick={()=>setDestination({page:"providers",focus:"providers.gateway"})}>{translate("プロバイダーを開く")}</button>
    </details>,
    runtime: <details className="account-advanced" open={focus?.startsWith("agents.") || undefined}>
      <summary>{translate("詳細設定")}</summary>
      <fieldset className="details" disabled={!!busy}>
      <legend>Pi {installed && version}</legend>
      <small data-setting="agents.managedPi" tabIndex={-1}>{translate(managed ? "Dahlia 管理の Pi を使用" : "外部の Pi を使用")}</small>
      <PiLaunchControls key={runtimeRevision} api={api} disabled={!!pending} changed={()=>{syncProvider(n=>n+1);refreshModels();}}/>
    </fieldset></details>,
    chat: <>
      <ChatSettings {...edit} catalog={catalog} openReview={openReview}/>
      <ChatFileSettings api={api} disabled={!!busy}/>
    </>,
    generation: <SummarySettings {...edit} catalog={catalog}/>,
    vision: <VisionSettings {...edit} catalog={catalog}/>,
    profile: <ProfileSettings {...edit} switchProfile={autosave.status.kind==="saving" || draft?.conflicts.includes("profile") ? undefined : switchProfile}/>,
    skills: <Skills api={api}/>,
    plugins: <PluginSettings api={api} disabled={!!pending} open={openReview}/>,
    mcp: <LocalMcpSettings savedAccess={draft!.base.mcp} api={api} access={edit.settings.mcp} update={mcp => update({mcp})} disabled={!!busy}/>,
    storage: <StorageSettings api={api} drive={drive} disabled={!!pending} lock={setProviderConnecting}
      changed={key=>{if (key===edit.settings.backupLocation) update({backupLocation:"mac"});}}
      open={page=>setDestination({page,focus:page==="providers" ? "providers.gateway" : undefined})}/>,
    backup: <BackupSettings api={api} location={edit.settings.backupLocation} drive={drive} connecting={connecting}
      disabled={!!busy} select={backupLocation => update({backupLocation})} manage={()=>setDestination({page:"storage"})}/>,
    diagnostics: <DiagnosticSettings api={api}/>,
  } satisfies Record<Category, ReactNode>;
  if (guiding) {
    const step = setup.resume ?? "recording";
    return <SetupGuide progress={setup} close={close} pending={pending} status={status} error={error} resolve={resolve}
      settings={settings} saving={autosave}>
      {edit && pages && step !== "review" && (step === "recording" ? <fieldset className="details" disabled={!!busy}>
        <SettingsSection>
          <DisplayLanguage {...edit}/>
          <RecordingInputs api={api} {...edit}/>
        </SettingsSection>
        <SettingsSection><RecognitionLanguage speech={speech} {...edit}/></SettingsSection>
      </fieldset> : pages[step])}
    </SetupGuide>;
  }
  return <>
    <SettingsDialog operationBusy={!!busy} workspace={workspace} initial={destination} close={close} pending={pending} status={status}
      error={error} resolve={resolve} saving={autosave} pages={pages} resume={!!setup.resume} guide={()=>autosave.leave(()=>setGuiding(true))}/>
    {reviewOpen && <AutoReviewDialog api={api} close={()=>setReviewOpen(false)}
      saved={config=>autosave.applied(current=>({...current,...config}))}/>}
  </>;
}
