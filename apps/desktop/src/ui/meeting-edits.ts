import { translate } from "./language";
import {useRef, useState} from "react";
import type { Client } from "../contract/api";
import type { MeetingField, MeetingPage, PendingMeetingEdit } from "../contract/library";
import { meetingEditKey } from "./recovery/edit-journal";
import { applyEdit, queueEdit, remainingEdit } from "./recovery/meeting-changes";

type SaveResult = "idle" | "saved" | "failed";

export function useMeetingEdits(api: Pick<Client, "edit">, workspace: string, onSaved: (page: PendingMeetingEdit) => void) {
  const [fields, setFields] = useState<PendingMeetingEdit>();
  const [saveError, setSaveError] = useState("");
  const pending = useRef<PendingMeetingEdit | undefined>(undefined);
  const writing = useRef<Promise<SaveResult> | undefined>(undefined);
  const key = meetingEditKey(workspace);

  function stage(next: PendingMeetingEdit) {
    pending.current = next;
    setFields(next);
    try {
      localStorage.setItem(key, JSON.stringify(next));
    } catch {
      setSaveError(translate("一時保存できません。保存が完了するまで閉じないでください。"));
    }
  }

  async function savePending(): Promise<SaveResult> {
    while (pending.current) {
      const page = pending.current;
      try {
        await api.edit(page);
      } catch (error) {
        if (pending.current !== page) continue;
        setSaveError(translate("保存できませんでした。 ") + String(error));
        return "failed";
      }
      onSaved(page);
      const remaining = remainingEdit(pending.current, page);
      if (remaining) {
        stage(remaining);
        continue;
      }
      try {
        localStorage.removeItem(key);
      } catch {
        setSaveError(translate("会議は保存済みですが、一時保存を消去できません。閉じる前に再試行してください。"));
        return "failed";
      }
      pending.current = undefined;
      setFields(undefined);
    }
    setSaveError("");
    return "saved";
  }

  function flush(): Promise<SaveResult> {
    if (writing.current) return writing.current;
    if (!pending.current) return Promise.resolve("idle");
    writing.current = savePending().finally(() => { writing.current = undefined; });
    return writing.current;
  }

  function edit(next: MeetingPage, field: MeetingField) {
    stage(queueEdit(pending.current, next, field));
    void flush();
  }

  function display(page: MeetingPage | null | undefined) {
    return page && fields?.id === page.id ? applyEdit(page, fields) : page;
  }

  return {display, edit, flush, saveError, pending};
}
