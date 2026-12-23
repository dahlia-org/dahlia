import { canvasData, canvasSource, exampleCanvas } from "../contract/canvas";
import { canvasLink } from "../contract/canvas-link";
import type { ToolAccess } from "../contract/provider";
import type { Store } from "../storage/store";
import { requireCanvas, saveCanvas, validateBoard } from "./canvas-board";
import { string, text, tool, validCall } from "./tool-input";

type CanvasToolsStore = Pick<Store,"library"|"documents">;

export const readCanvasTool=tool("get_meeting_canvas","Read canvas/v1, revision, element IDs and a local canvas_url.",{meeting_id:text});
export const writeCanvasTool=tool("update_meeting_canvas",
  "Save a complete canvas/v1 diagram. Pass body as JSON text with the revision as base (null for a new diagram), or a canvas object.",
  {meeting_id:text,base:{type:["string","null"]},body:text,canvas:{type:"object",additionalProperties:true}},["meeting_id"]);

type Access={check:(id:string)=>void; changed:(id:string)=>void; origin:string};

export async function canvasTool(store:CanvasToolsStore,access:Access,name:string,args:unknown) {
  if (!validCall([readCanvasTool,writeCanvasTool],name,args)) throw new Error("Invalid canvas arguments");
  const id=string(args.meeting_id);
  access.check(id);
  const canvas_url=canvasLink(id);
  const key={id,kind:"canvas"} as const;
  const page=store.documents.read(key);
  if (name===readCanvasTool.name) {
    await validateBoard(page);
    access.check(id);
    requireCanvas(store,id,page.current);
    const {node_ids,group_ids}=page.current ? canvasData(page.body) : {node_ids:[],group_ids:[]};
    return {revision:page.current,body:page.body,node_ids,group_ids,canvas_url};
  }
  const object=args.canvas!==undefined;
  if (object===(args.body!==undefined) || object && (!args.canvas || typeof args.canvas!=="object" || Array.isArray(args.canvas))) {
    throw new Error("Specify a canvas object or JSON body, not both");
  }
  const base=object && args.base===undefined ? page.current : args.base===null ? null : string(args.base);
  const body=canvasSource(object ? JSON.stringify(args.canvas) : string(args.body));
  const saved=await saveCanvas(store,{...key,base,body},access.origin,()=>access.check(id));
  access.changed(id);
  return {revision:saved.current,canvas_url};
}

type CanvasScope={meeting?:string;createOnly?:boolean;readOnly?:boolean};

export function chatCanvas(store:CanvasToolsStore,access:Access,{meeting,createOnly,readOnly}:CanvasScope) {
  let written=false;
  const tools:ToolAccess={
    definitions:readOnly ? [readCanvasTool] : [readCanvasTool,writeCanvasTool],
    async execute(name,args) {
      if (name===writeCanvasTool.name) {
        if (readOnly || createOnly && written) throw new Error("Canvas write unavailable");
        if (createOnly && meeting) requireCanvas(store,meeting,null);
      }
      const result=await canvasTool(store,access,name,args);
      if (name===writeCanvasTool.name) written=true;
      return JSON.stringify(result);
    },
  };
  return {tools,used:()=>written,instructions:[
    meeting ? `The current meeting_id is ${meeting}. Only its Canvas is available.` : "Use a meeting_id returned by meeting search.",
    readOnly ? "Read a requested diagram with get_meeting_canvas. Canvas editing is unavailable." : [
      "Only edit a Canvas when requested. Read get_meeting_canvas first. Preserve existing IDs and unrelated content.",
      `Use update_meeting_canvas with the complete JSON body and returned revision as base. Example: ${JSON.stringify(exampleCanvas)}.`,
      "After success, link to the returned canvas_url in Markdown. Never claim a save that failed.",
    ].join(" "),
  ].join(" ")};
}
