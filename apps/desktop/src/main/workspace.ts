import type { SummaryDriveState } from "../contract/library";
import type { Calendar } from "./calendar";
import type { Handlers } from "../contract/request";
import { joinPlan } from "../contract/recording-preferences";
import { summaryPlan } from "../contract/generation-models";
import type { WorkspaceRequests } from "../contract/workspace";
import type { Store } from "../storage/store";
import type { Assistant } from "./assistant";
import type { LiveCanvas } from "./live-canvas";
import type { Meetings } from "./meetings";

export function workspaceRequests(store: Pick<Store,"workspace"|"preferences"|"library"|"meetingTitle">, meetings: Meetings, assistant: Pick<Assistant, "state" | "summaryActivity" | "canvasDestination">,
  canvas: Pick<LiveCanvas, "state">, calendar: Pick<Calendar,"resolve">,
  driveState?:(id:string)=>Record<string,SummaryDriveState>|undefined): Handlers<WorkspaceRequests> {
  function meeting({id}:{id:string}) {
    if (!id) throw new Error("会議が見つかりません。");
    const {generating,generationRunId,creatingCanvasThread}=assistant.state(id);
    return {...meetings.detail(id), summaryDrives:driveState?.(id), generating, generationRunId, creatingCanvasThread, ...canvas.state(id)};
  }
  return {
    workspaceId: () => store.workspace,
    overview: () => {
      const settings = store.preferences.chatSettings();
      const {calendar, detail, model} = settings;
      const summary = summaryPlan(settings).primary;
      return {
        projects: store.library.projects(), calendarEnabled: calendar, calendarSource:settings.calendarSource, joinPlan: joinPlan(settings),
        generation: {summaryStyle: detail, chatConfigured: !!model, canvasDestination:assistant.canvasDestination, summaryConfigured: !!summary.model, summaryImages: settings.summaryImages,
          summaryModel: summary.model ? summary : undefined},
      };
    },
    activity: () => {
      const activity = meetings.activity();
      const {batch, summaries} = assistant.summaryActivity();
      const ids = new Set(batch?.failures.map(failure => failure.id));
      for (const task of summaries) ids.add(task.id);
      if (activity.job) ids.add(activity.job.meeting);
      const titles = Object.fromEntries([...ids].flatMap(id => {
        const title = store.meetingTitle(id);
        return title ? [[id, title]] : [];
      }));
      return {...activity, batch, summaries, titles};
    },
    meeting,
    draft: async ({project,occurrence}) => {
      if (!occurrence) return meetings.newDraft(project);
      const item = await calendar.resolve(occurrence);
      const id = store.library.linkedMeeting(item);
      return id ? meeting({id}) : meetings.newDraft(undefined,item);
    },
  };
}
