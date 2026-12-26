import type { Database } from "bun:sqlite";
import { defaultPreferences, validatePreferences, type Preferences } from "../contract/preferences";
import { sameCalendarScope } from "../contract/calendar-selection";
import { revokeCalendarAccess } from "./calendar-revocation";
import { updateImageConsent } from "./image-jobs";
import { memoryRevisions, memoryStatus, updateMemoryAccess } from "./memory";
import { defaultRecording, type RecordingPreferences, type TranscriptionPreferences } from "../contract/recording-preferences";
import { detectionCandidates, previousRecognition } from "../contract/recognition";
import { allowsMemoryReview, type SummaryAutomation } from "../contract/ai-preferences";
import { agentChoice, agentModelFields, agentModelKinds, type AgentModelFields } from "../contract/agent-model";
import { agentModel, saveAgentModel } from "./agent-model";
import { readRestrictions } from "./worker-tools";
import { toolPolicy } from "./agent-package/definition";
import type { AgentToolPolicy } from "../contract/agent-tools";

type AgentIdentity = {id:string; name:string; language:string};
type AgentRow = AgentIdentity & {smartRouting:number; workerDenied:string; packageTools:string|null};
export type AgentPreference = AgentModelFields & AgentIdentity & {
  smartRouting:boolean; workerDenied:string[]|null; packageTools?:AgentToolPolicy;
};
type PreferenceEdit<Result> = {next:Preferences; agents:AgentPreference[]; result:Result};

export class PreferenceStore {
  constructor(private db: Database, private workspace: string) {}

  read(): Preferences {
    try { return this.readValidated(); }
    catch { return {...structuredClone(defaultPreferences),continueAfterRestart:false,memoryReview:false}; }
  }

  private readValidated() {
    const row = this.db.query<{value:string},[string]>("SELECT value FROM preferences WHERE workspace=?").get(this.workspace);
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
    if (stored && Object.hasOwn(stored,"agentMemory")) {
      // A legacy sharing pause also paused Dreaming.
      if (stored.agentMemory!==true) stored.memoryReview=false;
      delete stored.agentMemory;
    }
    if (stored && Object.hasOwn(stored,"colorTheme")) {
      if (!Object.hasOwn(stored,"lightColorTheme")) stored.lightColorTheme = stored.colorTheme;
      if (!Object.hasOwn(stored,"darkColorTheme")) stored.darkColorTheme = stored.colorTheme;
    }
    return validatePreferences({...defaultPreferences,...stored});
  }

  memoryStatus() {
    return memoryStatus(this.db,this.workspace,this.read());
  }

  memoryRevision() {
    return memoryRevisions(this.db,this.workspace).sharing;
  }

  activeReviewRevision() {
    return allowsMemoryReview(this.read()) ? memoryRevisions(this.db,this.workspace).review : undefined;
  }

  agentPreference(target:string) {
    const rows = this.db.query<AgentRow,[string,string,string]>(`
      SELECT id,name,language,smartRouting,workerDenied,
        (SELECT coalesce(definition -> '$.tools','null') FROM agent_packages WHERE agent=agents.id) AS packageTools
      FROM agents WHERE workspace=? AND (id=? OR name=?) LIMIT 2`).all(this.workspace,target,target);
    if (rows.length!==1) return;
    const {smartRouting,workerDenied,packageTools,...agent} = rows[0]!;
    const {unattended,intake}=this.agentModels(agent.id);
    return {...agent,...agentModelFields(unattended,intake),smartRouting:smartRouting===1,workerDenied:readRestrictions(workerDenied),
      packageTools:packageTools===null ? undefined : toolPolicy(JSON.parse(packageTools))};
  }

  agentModels(id?:string) {
    const unattended = id===undefined ? null : agentModel(this.db,this.workspace,id,"unattended");
    const intake = id===undefined ? null : agentModel(this.db,this.workspace,id,"intake");
    const {provider,model} = this.read();
    return {unattended,intake,defaultModel:model ? {provider,model} : null};
  }

  private writeAgent(agent:AgentPreference) {
    const previous = this.agentPreference(agent.id);
    if (!previous || previous.id!==agent.id || !agent.language.trim()) throw new Error("Agent が見つかりません。");
    if (agent.language!==previous.language) this.db.run(`UPDATE agents SET language=?,revision=revision+1
      WHERE workspace=? AND id=?`,[agent.language,this.workspace,agent.id]);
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
    const {autoSummary, summaryImages, imageProvider, imageModel, imageFallbackProvider, imageFallbackModel} = settings;
    const keys = Object.keys(defaultRecording) as (keyof RecordingPreferences)[];
    const recording = Object.fromEntries(keys.map(key => [key, settings[key]])) as RecordingPreferences;
    const languageDetection = recording.recognition.automatic ? detectionCandidates(recording.recognition) : "off";
    return {...recording, languageDetection, autoSummary, summaryImages, imageProvider, imageModel, imageFallbackProvider, imageFallbackModel,
      analyzeCaptures:settings.analyzeCaptures};
  }

  googleCalendarChanged() {
    const current=this.read();
    this.db.transaction(()=>revokeCalendarAccess(this.db,this.workspace,current,current,"google"))();
  }

  checkImageConnection(connection?:string) {
    const settings=this.read();
    if (!settings.analyzeCaptures || this.db.query("SELECT 1 FROM image_consent WHERE workspace=? AND connection=?")
      .get(this.workspace,connection ?? null)) return false;
    this.save({...settings,analyzeCaptures:false});
    return true;
  }

  save(input: Preferences,connection?:string) {
    this.db.transaction(()=>{
      const previous=this.read();
      const next=validatePreferences(input);
      updateImageConsent(this.db,this.workspace,previous,next,connection);
      updateMemoryAccess(this.db,this.workspace,previous,next);
      this.db.run("INSERT OR REPLACE INTO preferences VALUES (?,?)",[this.workspace,JSON.stringify(next)]);
      if (!sameCalendarScope(previous,next)) {
        this.db.run("DELETE FROM auto_record");
        revokeCalendarAccess(this.db,this.workspace,previous,next);
      }
    })();
  }
}
