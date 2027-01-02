import type { DelegationStatus } from "../../contract/delegations";
import type { Task } from "../../contract/tasks";
import { translate } from "../language-core";

const states = {pending:"待機中", running:"実行中", failed:"失敗", cancelled:"中止"} as const;
const helperStates={...states,queued:"待機中",completed:"完了",interrupted:"実行を中断"} as const;

export function helperLabel(status:DelegationStatus) {
  return translate(helperStates[status]);
}
const notices = {report:"報告", suggestion:"提案", question:"質問", dismissed:"見送り済み"} as const;

export function noticeLabel(kind:Task["notice"]) {
  return translate(notices[kind]);
}

export function taskLabel(task:Pick<Task,"status"|"notice"|"waiting"|"hold"|"waitingForRecording"|"calendarRetryAt">) {
  if (task.status === "pending" && task.hold === "paused") return translate("オートメーションの再開待ち");
  if (task.waiting) return translate("文字起こし待ち");
  if (task.waitingForRecording) return translate("録音終了待ち");
  if (task.calendarRetryAt) return translate("カレンダーの再確認待ち");
  return task.status === "completed" ? noticeLabel(task.notice) : translate(states[task.status]);
}
