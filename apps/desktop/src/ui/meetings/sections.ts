import type { SearchHit } from "../../contract/library";
import { groupKey, type GroupKey } from "../time";

export type MeetingSection = {key:GroupKey | null; collapsed:boolean; items:SearchHit[]};

export function meetingSections(items:SearchHit[], collapsed?:ReadonlySet<GroupKey>, today=new Date()):MeetingSection[] {
  if (!collapsed) return [{key:null,collapsed:false,items}];
  const sections:MeetingSection[]=[];
  for (const item of items) {
    const key=groupKey(item.created,today);
    const previous=sections.at(-1);
    if (previous?.key===key) previous.items.push(item);
    else sections.push({key,collapsed:collapsed.has(key),items:[item]});
  }
  return sections;
}
