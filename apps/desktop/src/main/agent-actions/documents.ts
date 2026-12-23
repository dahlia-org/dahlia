import type { Agent } from "../../contract/assistant";
import type { DocumentReview } from "../../contract/tool-review";
import type { AssistantStore } from "../../storage/assistant";
import { string, text, tool, type Args } from "../tool-input";

export const checklistTool = tool("review_list", `Read this agent's ongoing work/action-items.md list or correct a single checklist item at the user's request. To edit, copy the exact original line into before and provide its complete replacement in after, starting with - [ ] or - [x]. Use an empty before to add one item. Never remove entries. Read and edit require confirmation.`,
  {action:{...text,enum:["read","edit"]},before:text,after:text},["action"]);
export const soulTool = tool("soul_write", "Propose the complete updated SOUL.md for this agent only if the user explicitly asks to change its ongoing role. Retain unrelated instructions. Changes follow this chat's approval mode.",{body:text});

type Proposal = {review:DocumentReview; apply:()=>object};

function checkLine(line:string) {
  if (line.length > 4096 || !/^- \[[ xX]\] \S/.test(line) || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(line) || line.includes("<!-- dahlia-review:")) {
    throw new Error("Invalid checklist line");
  }
}

export function prepareChecklist(assistant:AssistantStore, agent:Agent, args:Args):Proposal {
  const home = assistant.home(agent.id);
  const {body,version} = home.review();
  if (args.action === "read" && Object.keys(args).length === 1 && body.length <= 64000) {
    return {review:{kind:"checklist",action:"read",body},apply:()=>{
      if (home.review().version !== version) throw new Error("List changed");
      return {body};
    }};
  }
  if (args.action !== "edit") throw new Error("Invalid action");
  const before = string(args.before), after = string(args.after);
  if (before) checkLine(before);
  checkLine(after);
  const lines = body ? body.split("\n") : [];
  if (lines.includes(after)) throw new Error("Duplicate");
  if (before) {
    const index = lines.indexOf(before);
    if (index === -1 || lines.lastIndexOf(before) !== index) throw new Error("Ambiguous line");
    lines[index] = after;
  } else lines.push(after);
  return {review:{kind:"checklist",action:"edit",before,after},apply:()=>{
    home.editReview(lines.join("\n"),version);
    return {saved:true};
  }};
}

export function prepareSoul(assistant:AssistantStore, agent:Agent, args:Args):Proposal {
  const before = agent.soul, after = string(args.body);
  if (before.length > 64000 || !after.trim() || after === before || after.length > 32000 || after.includes("\0")) throw new Error("Invalid role");
  return {review:{kind:"soul",action:"edit",before,after},apply:()=>{
    if (assistant.home(agent.id).sync().includes("SOUL.md")) throw new Error("Role changed");
    assistant.saveAgent({...agent,soul:after});
    return {saved:true};
  }};
}
