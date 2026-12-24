import type { Handlers } from "../contract/request";
import { includesCalendar } from "../contract/calendar-selection";
import { validatePreferences, type PreferenceRequests, type Preferences } from "../contract/preferences";
import type { Model, ProviderRuntime } from "../contract/provider";
import { modelCatalog, visibleModels } from "../contract/model-visibility";
import { defaultChatModel, imagePlan, sameModel, samePlan, summaryPlan, validateModelChange } from "../contract/generation-models";
import { requireModel as requireChatModel } from "./chat-model";
import type { PreferenceStore } from "../storage/preferences";
import { validateMeetingAppChanges, type MeetingApplications } from "../contract/meeting-links";
import { fallbackLocales, recognitionLocales } from "../contract/recognition";
import { requireLanguageChanges, type SpeechDirectory } from "./speech-directory";

type Services = {
  speech?:SpeechDirectory;
  preferences: PreferenceStore;
  meetingApplications: MeetingApplications;
  runtime: ProviderRuntime & {readonly connectionId?:string};
  chooseProfile: () => Promise<string | undefined>;
  confirmShorterRetention: () => Promise<boolean>;
  googleStatus: () => Promise<{drive: boolean; calendar: boolean}>;
  checkVolume?: (location:string)=>Promise<()=>void>;
  providerChanged: (previous:Preferences,next:Preferences) => void;
  didSave: (previous: Preferences, settings: Preferences) => void | Promise<void>;
};

async function validateModels(runtime: Services["runtime"], previous: Preferences, settings: Preferences, hasKey: boolean) {
  if (settings.autoSummary && !settings.model && !settings.summaryModel) throw new Error("要約モデルを選択してください。");
  let catalog: Model[] | undefined;
  async function requireModel(provider: string, model: string) {
    catalog ??= await runtime.models();
    const selected = catalog.find(item => item.provider === provider && item.model === model);
    if (!selected) throw new Error("モデルを選択してください。");
  }
  for (const [kind,plan] of [["image",imagePlan],["summary",summaryPlan]] as const) {
    const before = plan(previous), after = plan(settings);
    if (!samePlan(before,after) && after.primary.model) {
      catalog ??= await runtime.models();
      validateModelChange(kind,before,after,catalog);
    }
  }
  if (settings.dreamModel && (settings.dreamModel!==previous.dreamModel || settings.dreamProvider!==previous.dreamProvider)) {
    await requireModel(settings.dreamProvider,settings.dreamModel);
  }
  if (settings.reviewModel && (settings.reviewModel!==previous.reviewModel || settings.reviewProvider!==previous.reviewProvider)) {
    await requireModel(settings.reviewProvider,settings.reviewModel);
  }
  const enablingSummary = settings.autoSummary && !previous.autoSummary && !settings.summaryModel;
  const changed = settings.model !== previous.model || settings.provider !== previous.provider;
  if (settings.chatThinking && (changed || previous.chatThinking!==settings.chatThinking)) {
    catalog ??= await runtime.models();
    requireChatModel(catalog,defaultChatModel(settings));
  } else if (hasKey || enablingSummary || (settings.model && changed)) await requireModel(settings.provider, settings.model);
}

export function preferenceRequests({
  preferences, runtime, chooseProfile, confirmShorterRetention, googleStatus, providerChanged, didSave, meetingApplications, speech, checkVolume,
}: Services): Handlers<PreferenceRequests> {
  function requireUnchanged(previous: Preferences) {
    const current = preferences.read();
    if (JSON.stringify(current) !== JSON.stringify(previous)) throw new Error("設定が変更されました。設定を開き直してください。");
  }

  return {
    meetingApplications,
    speechCatalog: async () => {
      const catalog = await speech?.load() ?? {locales:fallbackLocales,detectable:fallbackLocales,verified:false};
      const {recognition,locale} = preferences.read();
      return {...catalog,choices:recognitionLocales(catalog.locales,recognition,locale)};
    },
    settings: async () => {
      const [installed,managedInstalled,version]=await Promise.all([runtime.installed(),runtime.managedInstalled(),runtime.activeVersion()]);
      return {preferences:preferences.read(),installed,managedInstalled,managed:runtime.managed,version:version || runtime.version};
    },
    switchProfile: async ({source, draft}) => {
      if (typeof draft !== "string" || !["file", "managed"].includes(source)) throw new Error("プロフィールの設定を確認してください。");
      const previous = preferences.read();
      const profilePath = source === "file" ? await chooseProfile() : "";
      if (source === "file" && !profilePath) return null;
      const current = preferences.read();
      if (current.profile !== previous.profile || current.profilePath !== previous.profilePath) {
        throw new Error("プロフィールが変更されました。設定を開き直してください。");
      }
      const selected = {profile: current.profilePath ? current.profile : draft, profilePath: profilePath ?? ""};
      preferences.save({...current, ...selected});
      return selected;
    },
    setChatDefault: async ({choice,previous})=>{
      const current=preferences.read();
      const before=current.model ? defaultChatModel(current) : undefined;
      if (!sameModel(before,previous) || before?.thinking!==previous?.thinking) throw new Error("設定が変更されました。設定を開き直してください。");
      const selected=choice===null ? null : requireChatModel(visibleModels(await runtime.models(),current.modelVisibility),choice);
      const next:Preferences={...current,provider:selected?.provider ?? "",model:selected?.model ?? "",chatThinking:selected?.thinking ?? ""};
      if (!next.summaryModel && !sameModel(current,next)) {
        next.summaryThinking="";
        next.summaryFallbackProvider=next.summaryFallbackModel="";
      }
      validatePreferences(next);
      if (next.autoSummary && !next.model && !next.summaryModel) throw new Error("要約モデルを選択してください。");
      requireUnchanged(current);
      preferences.save(next,runtime.connectionId);
      providerChanged(current,next);
    },
    setProviderPreference: async ({key,value,previous}) => {
      if (!["enableCodex","enableClaude","enablePi","modelVisibility"].includes(key)) throw new Error("設定値を確認してください。");
      const {previous:before,next} = preferences.edit(current=>{
        if (JSON.stringify(current[key])!==JSON.stringify(previous)) throw new Error("設定が変更されました。設定を開き直してください。");
        return {next:validatePreferences({...current,[key]:value}),agents:[],result:undefined};
      });
      providerChanged(before,next);
      return next[key];
    },
    configure: async input => {
      if (input.baseline) requireUnchanged(validatePreferences(input.baseline));
      const settings = validatePreferences(input.preferences);
      const previous = preferences.read();
      const connection=runtime.connectionId;
      if (settings.analyzeCaptures || settings.summaryImages) throw new Error("画像解析は Mac 上の文字認識のみ利用できます。");
      requireLanguageChanges(previous,settings,speech);
      if (settings.triageHost!==previous.triageHost) throw new Error("事前審査の接続先を確認してください。");
      if (settings.profilePath !== previous.profilePath || (previous.profilePath && previous.profile !== settings.profile)) {
        throw new Error("プロフィールの参照先はファイル選択から変更してください。");
      }
      const days = settings.retentionDays;
      if (days && (!previous.retentionDays || days < previous.retentionDays) && !await confirmShorterRetention()) {
        throw new Error("設定の変更を取り消しました。");
      }
      const drive = settings.backupLocation === "drive";
      const calendar = settings.calendar && includesCalendar(settings.calendarSource,"google");
      if (drive || calendar) {
        const status = await googleStatus();
        if (drive && !status.drive) throw new Error("Google Drive に接続してください。");
        if (calendar && !status.calendar) throw new Error("Google カレンダーに接続してください。");
      }
      const volumeChanged=settings.backupLocation.startsWith("volume:") && previous.backupLocation!==settings.backupLocation;
      if (volumeChanged && !checkVolume) throw new Error("バックアップの保存先を選択してください。");
      const confirmVolume=volumeChanged ? await checkVolume!(settings.backupLocation) : undefined;
      confirmVolume?.();
      await validateModels(runtime, previous, settings, input.key !== undefined);
      await validateMeetingAppChanges(previous, settings, meetingApplications);
      requireUnchanged(previous);
      if (input.key !== undefined) {
        await runtime.credential(settings.provider, input.key==="" ? null : input.key);
        requireUnchanged({...previous,analyzeCaptures:false});
      }
      confirmVolume?.();
      preferences.save(settings,connection);
      await didSave(previous, settings);
    },
    models: async ({refresh,piOnly}) => modelCatalog(await runtime.models(refresh===true,undefined,piOnly===true),preferences.read().modelVisibility),
    uninstallPi: ({revision}) => runtime.uninstall(revision),
  };
}
