import type { MeetingField, MeetingPage, PendingMeetingEdit } from "../../contract/library";

export function queueEdit(previous: PendingMeetingEdit | undefined, page: MeetingPage, field: MeetingField): PendingMeetingEdit {
  if (!previous || previous.id !== page.id || previous.only === field) return {...page, only:field};
  return field === "title" ? {...previous, title:page.title, only:undefined} : {...page, title:previous.title, only:undefined};
}

export function remainingEdit(queued: PendingMeetingEdit, saved: PendingMeetingEdit): PendingMeetingEdit | undefined {
  if (queued === saved) return;
  const title = queued.only !== "note" && (saved.only === "note" || queued.title !== saved.title);
  const note = queued.only !== "title" && (saved.only === "title" || queued.note !== saved.note || queued.checkpoint !== saved.checkpoint);
  if (title || note) return {...queued, only:title && note ? undefined : title ? "title" : "note"};
}

export function applyEdit(page: MeetingPage, edit: PendingMeetingEdit): MeetingPage {
  if (edit.only === "note") return {...page, note:edit.note, checkpoint:edit.checkpoint};
  if (edit.only === "title") return {...page, title:edit.title};
  return {...page, title:edit.title, note:edit.note, checkpoint:edit.checkpoint};
}
