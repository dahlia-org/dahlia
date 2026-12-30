import type { Database } from "bun:sqlite";
import { defaultPreferences, validatePreferences, type Preferences } from "../contract/preferences";
import { sameCalendarScope } from "../contract/calendar-selection";
import { revokeCalendarAccess } from "./calendar-revocation";
import { updateImageConsent } from "./image-jobs";
import { defaultRecording, type RecordingPreferences, type TranscriptionPreferences } from "../contract/recording-preferences";
import { detectionCandidates, previousRecognition } from "../contract/recognition";
import { intakeChoice, type SummaryAutomation } from "../contract/ai-preferences";
import { agentChoice, agentModelFields, agentModelKinds, type AgentModelFields } from "../contract/agent-model";
import { agentModel, saveAgentModel } from "./agent-model";
import { readRestrictions } from "./worker-tools";
import { decodeDefinition } from "./agent-package/definition";
import type { AgentToolPolicy } from "../contract/agent-tools";
import type { UnityModel } from "../contract/connections";
import { volumeHost } from "../contract/volume";
import { disconnectModels } from "../contract/model-preferences";
import { harnessName, type ModelChoice, type Thinking } from "../contract/provider";

type AgentIdentity = {id:string; name:string};
type AgentRow = AgentIdentity & {smartRouting:number; workerDenied:string; manifest:string|null};
export type AgentPreference = AgentModelFields & AgentIdentity & {
  smartRouting:boolean; workerDenied:string[]|null; packageTools?:AgentToolPolicy;
};
type PreferenceEdit<Result> = {next:Preferences; agents:AgentPreference[]; result:Result};

export class PreferenceStore {
  // Only live recording, generation and upload jobs can hold a previous consent.
  private driveRevision=0;
  get summaryDriveRevision() { return this.driveRevision; }

  constructor(private db: Database, private workspace: string) {
    const row=db.query<{value:string}, [string]>("SELECT value FROM preferences WHERE workspace=?").get(workspace);
    let stored;
    try { stored=row ? JSON.parse(row.value) : {}; } catch { return; }
    if (!stored || typeof stored!=="object" || Array.isArray(stored) || Object.hasOwn(stored,"intakeModel")) return;

    // Keep conflicting legacy choices unset even if one source is later removed.
    const choices=db.query<{provider:string;model:string;thinking:Thinking|null}, [string]>(`
      SELECT json_extract(s.destination,'$.provider') AS provider,json_extract(s.destination,'$.model') AS model,
        json_extract(s.destination,'$.thinking') AS thinking FROM intake_sources s JOIN agents a ON a.id=s.agent
      WHERE a.workspace=?1 AND s.bindingState IS NOT 'retired' AND json_valid(s.destination) AND s.destination<>'{}'
      UNION SELECT m.provider,m.model,m.thinking FROM agent_models m JOIN agents a ON a.id=m.agent
      WHERE a.workspace=?1 AND m.kind='intake' LIMIT 2`).all(workspace);
    if (!choices.length) return;
    const choice=choices.length===1 ? choices[0] : undefined;
    const next={...stored,intakeProvider:choice?.provider ?? "",intakeModel:choice?.model ?? "",intakeThinking:choice?.thinking ?? ""};
    try { intakeChoice(next); } catch { return; }
    db.run<[string,string]>("INSERT OR REPLACE INTO preferences VALUES (?,?)",[workspace,JSON.stringify(next)]);
  }

  read(): Preferences {
    try { return this.readValidated(); }
    catch { return {...structuredClone(defaultPreferences),continueAfterRestart:false}; }
  }

  recentChatModel():ModelChoice|undefined {
    const row=this.db.query<{provider:string;model:string;thinking:Thinking|null}, [string]>("SELECT provider,model,thinking FROM recent_chat_models WHERE workspace=?").get(this.workspace);
    if (row && harnessName(row)==="Pi") return {...row,thinking:row.thinking ?? undefined};
  }

  chatSettings():Preferences {
    const settings=this.read();
    if (settings.model && harnessName(settings)==="Pi") return settings;
    const recent=this.recentChatModel();
    if (!recent || settings.modelVisibility[`${recent.provider}/${recent.model}`]===false) return settings;
    return {...settings,provider:recent.provider,model:recent.model,chatThinking:recent.thinking ?? ""};
  }

  private readValidated() {
    const row = this.db.query<{value:string}, [string]>("SELECT value FROM preferences WHERE workspace=?").get(this.workspace);
    const stored = row && JSON.parse(row.value);
    if (row && (!stored || typeof stored!=="object" || Array.isArray(stored))) throw new Error("設定値を確認してください。");
    if (stored && !Object.hasOwn(stored,"calendarSelection") && Object.hasOwn(stored,"googleCalendar")) {
      stored.calendarSelection={mac:null,google:[stored.googleCalendar]};
    }
    if (stored && !Object.hasOwn(stored,"translateCaptions") && typeof stored.translateTo === "string") {
      stored.translateCaptions = stored.translateTo !== "";
      if (!stored.translateCaptions) stored.translateTo = defaultRecording.translateTo;
    }
    if (stored && !Object.hasOwn(stored,"recognition")) {
      stored.recognition = previousRecognition(Object.hasOwn(stored,"languageDetection") ? stored.languageDetection : "off");
    }
    if (stored && Object.hasOwn(stored,"colorTheme")) {
      if (!Object.hasOwn(stored,"lightColorTheme")) stored.lightColorTheme = stored.colorTheme;
      if (!Object.hasOwn(stored,"darkColorTheme")) stored.darkColorTheme = stored.colorTheme;
    }
    return validatePreferences({...defaultPreferences,...stored});
  }

  memoryRevision() {
    return this.db.query<{sharing:number}, [string]>("SELECT sharing FROM memory_access WHERE workspace=?").get(this.workspace)?.sharing || undefined;
  }

  agentPreference(target:string) {
    const rows = this.db.query<AgentRow, [string,string,string]>(`
      SELECT id,name,smartRouting,workerDenied,
        (SELECT definition FROM agent_packages WHERE agent=agents.id) AS manifest
      FROM agents WHERE workspace=? AND (id=? OR name=?) LIMIT 2`).all(this.workspace,target,target);
    if (rows.length!==1) return;
    const {smartRouting,workerDenied,manifest,...agent} = rows[0]!;
    const unattended=agentModel(this.db,this.workspace,agent.id,"unattended");
    const definition=manifest===null ? undefined : decodeDefinition(new TextEncoder().encode(manifest));
    return {...agent,...agentModelFields(unattended),smartRouting:smartRouting===1,workerDenied:readRestrictions(workerDenied),
      packageTools:definition?.tools};
  }

  agentModels(id?:string) {
    const unattended = id===undefined ? null : agentModel(this.db,this.workspace,id,"unattended");
    const intake=intakeChoice(this.read());
    return {unattended,intake};
  }

  disconnectUnity(removed:UnityModel[],host?:string) {
    return this.edit(previous=>{
      let next=previous;
      if (host && previous.triageHost===host) next={...next,triageHost:""};
      if (host && volumeHost(previous.backupLocation)===host) next={...next,backupLocation:"mac"};
      for (const {harness,id} of removed) {
        next=disconnectModels(next,harness,id);
        this.db.run<[string,string,string]>("DELETE FROM recent_chat_models WHERE workspace=? AND provider=? AND model=?",[this.workspace,harness,id]);
        this.db.run<[string,string,string]>(`UPDATE schedules SET enabled=0 WHERE agent IN (SELECT id FROM agents WHERE workspace=?3)
          AND trigger NOT IN ('meetingStarted','meetingEnded','meetingAfterTranscript')
          AND agent IN (SELECT agent FROM agent_models WHERE kind='unattended' AND provider=?1 AND model=?2)`,[harness,id,this.workspace]);
        this.db.run<[string,string,string]>(`DELETE FROM agent_models WHERE provider=? AND model=?
          AND agent IN (SELECT id FROM agents WHERE workspace=?)`,[harness,id,this.workspace]);
      }
      return {next,agents:[],result:undefined};
    });
  }

  private writeAgent(agent:AgentPreference) {
    const previous = this.agentPreference(agent.id);
    if (!previous || previous.id!==agent.id) throw new Error("Bot が見つかりません。");
    for (const kind of agentModelKinds) {
      saveAgentModel(this.db,this.workspace,agent.id,kind,{expected:agentChoice(previous,kind),choice:agentChoice(agent,kind)});
    }
  }

  edit<Result>(plan:(previous:Preferences)=>PreferenceEdit<Result>) {
    return this.db.transaction(()=>{
      const previous = this.readValidated();
      const {next,agents,result} = plan(previous);
      if (next!==previous) this.save(next);
      for (const agent of agents) this.writeAgent(agent);
      return {previous,next,agents,result};
    })();
  }

  recording(): RecordingPreferences & TranscriptionPreferences & SummaryAutomation & {analyzeCaptures:boolean} {
    const settings = this.read();
    const {autoSummary, summaryDriveEmail, summaryImages, imageProvider, imageModel, imageFallbackProvider, imageFallbackModel} = settings;
    const keys = Object.keys(defaultRecording) as (keyof RecordingPreferences)[];
    const recording = Object.fromEntries(keys.map(key => [key, settings[key]])) as RecordingPreferences;
    const languageDetection = recording.recognition.automatic ? detectionCandidates(recording.recognition) : "off";
    return {...recording, languageDetection, autoSummary, summaryDriveEmail, driveRevision:this.driveRevision, summaryImages, imageProvider, imageModel, imageFallbackProvider, imageFallbackModel,
      analyzeCaptures:settings.analyzeCaptures};
  }

  googleCalendarChanged() {
    const current=this.read();
    this.db.transaction(()=>revokeCalendarAccess(this.db,this.workspace,current,current,"google"))();
  }

  checkImageConnection(connection?:string) {
    const settings=this.read();
    if (!settings.analyzeCaptures || this.db.query<{"1":number}, [string,string|null]>("SELECT 1 FROM image_consent WHERE workspace=? AND connection=?")
      .get(this.workspace,connection ?? null)) return false;
    this.save({...settings,analyzeCaptures:false});
    return true;
  }

  save(input: Preferences,connection?:string) {
    this.db.transaction(()=>{
      const previous=this.read();
      const next=validatePreferences(input);
      updateImageConsent(this.db,this.workspace,previous,next,connection);
      this.db.run<[string,string]>("INSERT OR REPLACE INTO preferences VALUES (?,?)",[this.workspace,JSON.stringify(next)]);
      if (previous.summaryDriveEmail!==next.summaryDriveEmail) this.driveRevision++;
      if (!sameCalendarScope(previous,next)) {
        this.db.run("DELETE FROM auto_record");
        revokeCalendarAccess(this.db,this.workspace,previous,next);
      }
    })();
  }
}
