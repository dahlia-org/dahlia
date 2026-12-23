import type { SearchHit } from "../../contract/library";
import { group } from "../time";

export type MeetingSection = {label:string; collapsed:boolean; items:SearchHit[]};

export function meetingSections(items:SearchHit[], collapsed?:ReadonlySet<string>, today=new Date()):MeetingSection[] {
  if (!collapsed) return [{label:"",collapsed:false,items}];
  const sections:MeetingSection[]=[];
  for (const item of items) {
    const label=group(item.created,today);
    const previous=sections.at(-1);
    if (previous?.label===label) previous.items.push(item);
    else sections.push({label,collapsed:collapsed.has(label),items:[item]});
  }
  return sections;
}
