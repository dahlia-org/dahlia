import type { Preferences } from "../../contract/preferences";
import type { AgentModelFields } from "../../contract/agent-model";
import type { MeetingSearchName } from "../../contract/agent-tools";
import type { SettingLabel, SettingsPage, SettingTiming, SettingValue } from "../../contract/setting-navigation";
import type { AgentPreference } from "../../storage/preferences";

type Patch = Partial<Preferences & AgentModelFields>;
export type Change = {setting:Setting; before:SettingValue; after:SettingValue; patch:Patch};

export type Setting = {
  id:string; page:SettingsPage | "agent" | "conversation"; label:SettingLabel; applies:SettingTiming;
  value?:SettingValue; defaultValue?:SettingValue; options?:readonly SettingValue[]; terms?:string;
  agent?:AgentPreference; scope?:"workspace" | "providerAccount"; reason?:string;
  meetingTools?:MeetingSearchName[];
  patch?:(value:SettingValue)=>Patch;
};
