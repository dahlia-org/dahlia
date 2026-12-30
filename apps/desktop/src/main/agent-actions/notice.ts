import type { InboxSignal } from "../../contract/inbox-items";
import type { Args } from "../tool-input";

export class NoticeAccess {
  private seen=new Set<string>();
  private incoming=false;
  constructor(readonly dueBy:number) {}

  allows(name:string) {
    return ["inbox_read","event_close","item_create","thread_launch","thread_send"].includes(name);
  }

  requireRead(name:string,args:Args) {
    if (name==="inbox_read") return;
    const ids=name==="item_create" ? args.meeting_event_id===undefined ? [] : [args.meeting_event_id] : args.event_ids;
    if (!this.seen.size || !Array.isArray(ids) || name!=="item_create" && !ids.length ||
        ids.some(id=>typeof id!=="string" || !this.seen.has(id))) throw new Error("Read the pending events first");
  }

  requireIncoming() {
    if (!this.incoming) throw new Error("Read the pending incoming events first");
  }

  approved(events:InboxSignal[]) {
    for (const event of events) {
      this.seen.add(event.id);
      if (event.kind==="incoming") this.incoming=true;
    }
  }
}
