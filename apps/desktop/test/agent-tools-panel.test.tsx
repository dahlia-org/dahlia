import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { WorkerTools } from "../src/ui/agents/WorkerTools";
import { initial } from "./fixtures/agent-conversation";

test("a task-only package block leaves the chat toggle enabled and identifies the restricted row",()=>{
  const agent={...initial,bundle:{skills:[],tools:{denied:[],workers:{denied:["get_meeting_transcript"]}}}};
  const render=(open?:()=>void)=>renderToStaticMarkup(<WorkerTools agent={agent} open={open} change={()=>{}}/>);
  expect(render(()=>{})).toContain("チャット · 4/4");
  const panel=render();
  expect(panel).toContain("チャット · 4/4");
  const row=panel.split("</label>").find(line=>line.includes("get_meeting_transcript"))!;
  expect(row).toContain("checked");
  expect(row).not.toContain("disabled");
  expect(row).toContain("パッケージによりタスクでは利用不可");
});
