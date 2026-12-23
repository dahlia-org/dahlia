import type { MeetingEdit, MeetingPage } from "../contract/library";
import type { Store } from "../storage/store";

export class MeetingDrafts {
  private current?:MeetingPage;

  constructor(private store:Pick<Store,"library"|"materialize"|"requireMeeting"|"edit">) {}

  create(project?:string) {
    if (project !== undefined && !this.store.library.projects().some(item => item.id === project)) {
      throw new Error("プロジェクトが見つかりません。");
    }
    this.current = {id:crypto.randomUUID(), title:"", note:"", created:Date.now()};
    if (project) this.current.initialProject = project;
    return this.current.id;
  }

  find(id?:string) { return this.current?.id === id ? this.current : undefined; }

  saved(draft:MeetingPage) {
    if (this.current === draft) this.current = undefined;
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
    if (draft && (edit.title.trim() || edit.note.trim())) this.saved(draft);
  }
}
