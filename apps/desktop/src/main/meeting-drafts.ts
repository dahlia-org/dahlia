import type { CalendarEntry } from "../contract/calendar";
import type { MeetingEdit, MeetingPage } from "../contract/library";
import type { Store } from "../storage/store";

export class MeetingDrafts {
  private current?:MeetingPage;

  constructor(private store:Pick<Store,"library"|"materialize"|"requireMeeting"|"edit">) {}

  create(project?:string, item?:CalendarEntry) {
    if (project !== undefined && !this.store.library.projects().some(item => item.id === project)) {
      throw new Error("プロジェクトが見つかりません。");
    }
    const staged = item && this.store.library.stagedMeeting(item);
    this.current = staged ?? {id:crypto.randomUUID(), title:"", note:"", created:item?.start ?? Date.now()};
    if (item) {
      this.current.initialOccurrence = {event:item.event,start:item.start};
      if (!staged || staged.title) this.current.title = item.title || "予定";
    }
    this.store.library.stageEvent(this.current,item);
    if (project) this.current.initialProject = project;
    return this.current.id;
  }

  find(id?:string) { return this.current?.id === id ? this.current : undefined; }

  saved(draft:MeetingPage) {
    if (this.current === draft) {
      this.current = undefined;
      this.store.library.stageEvent(draft);
    }
  }

  materialize(id:string) {
    const draft = this.find(id);
    if (draft) {
      this.store.materialize(draft);
      this.saved(draft);
    }
    this.store.requireMeeting(id);
    return !!draft;
  }

  edit(edit:MeetingEdit) {
    const draft = this.find(edit.id);
    this.store.edit(edit,draft);
    if (draft) {
      if (!edit.title.trim() && !edit.note.trim()) return;
      this.saved(draft);
    }
    return !draft && edit.only==="note" ? "content" : "meeting";
  }
}
