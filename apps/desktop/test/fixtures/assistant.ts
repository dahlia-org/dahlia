import type { AssistantProvider, ProviderRuntime } from "../../src/contract/provider";
import { Assistant } from "../../src/main/assistant";
import type { WorkerChannel } from "../../src/main/worker-steering";
import { MeetingErrors } from "../../src/main/meeting-errors";
import { preferenceRequests } from "../../src/main/preferences";
import type { SettingServices } from "../../src/main/settings-actions/tools";
import type { CalendarSourceFactory } from "../../src/main/calendar-actions/tools";
import type { Store } from "../../src/storage/store";

export const automaticModel = {unattended:{expected:null,choice:{provider:"fixture",model:"mock"}}};

export function configureModel(store: Store) {
  store.preferences.save({...store.preferences.read(), provider: "fixture", model: "mock", taskProvider: "fixture", taskModel: "mock", summaryProvider: "fixture", summaryModel: "mock"});
}

export function assistantService(store: Store, complete: AssistantProvider["complete"], settings?:SettingServices, calendar?:CalendarSourceFactory,workerChannel?:WorkerChannel) {
  const provider: AssistantProvider & ProviderRuntime = {
    version: "1", installed: async () => true, managed:true, activeVersion:async()=>"", managedInstalled:async()=>true, uninstall:async()=>{},
    models: async () => [{provider:"fixture",model:"mock"},{provider:"fixture",model:"vision",vision:true},
      {provider:"test",model:"special"}], credential: async () => {}, complete,
  };
  configureModel(store);
  const errors = new MeetingErrors(() => {});
  const service = new Assistant(store, provider, () => {}, {
    errors, settings, calendar,workerChannel,media: {preview: async jpeg => Buffer.from(jpeg).toString("base64")},
  });
  return {service, provider, errors};
}

export function assistantRequests(
  store: Store,
  complete: AssistantProvider["complete"],
  chooseProfile = async (): Promise<string | undefined> => undefined,
) {
  const {service, provider} = assistantService(store, complete);
  return {
    ...service.requests(key => store.requireMeeting(key)),
    ...preferenceRequests({
      preferences: store.preferences, runtime: provider, chooseProfile, meetingApplications:async()=>[],
      googleStatus: async () => ({drive: false, calendar: false}), confirmShorterRetention: async () => false,
      providerChanged:(previous,next)=>service.preferencesChanged(previous,next),
      didSave: (previous, next) => service.preferencesChanged(previous, next),
    }),
  };
}
