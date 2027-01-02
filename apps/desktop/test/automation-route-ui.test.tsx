import { expect, test } from "bun:test";
import { automationDefaults } from "./fixtures/automations";
import type { InboxTask, Schedule } from "../src/contract/tasks";
import { connectionLabel } from "../src/ui/agents/intake/labels";
import { intakeSelection } from "../src/ui/agents/intake/intake-selection";
import { packageScheduleLabel } from "../src/ui/agents/trigger-labels";
import { scheduleLabel } from "../src/ui/agents/schedule-options";
import { initial } from "./fixtures/agent-conversation";

import { solidDOM } from "./fixtures/solid-dom";
import type { HTMLElement, HTMLInputElement, HTMLSelectElement } from "happy-dom";
import type * as Fixture from "./fixtures/windows";

const mount=solidDOM();
const unexpected=async()=>{throw Error("Unexpected action");};
const api={
  ...automationDefaults,agentModels:async()=>({unattended:null,intake:null}),agentProfile:async()=>({...initial,id:"bot"}),
  models:async()=>[],inbox:unexpected,assignTask:unexpected,changeTask:unexpected,replyTask:unexpected,resolveTask:unexpected,
  openIntakeItem:unexpected,openCalendarPage:unexpected,cancelQueuedRequest:unexpected,
};
const props={api,changes:new EventTarget(),owner:"bot",roster:[{id:"other",name:"Other"},{id:"bot",name:"Briefing"}],close:()=>{},saved:()=>{}};
const schedule:Schedule={agent:"bot",id:"s1",trigger:"daily",minutes:540,prompt:"Brief me",due:null,enabled:true};

function editor(input:Partial<Parameters<typeof Fixture.mountAutomationEditor>[0]>={}) {
  return mount(app=>app.mountAutomationEditor({...props,...input}));
}
const editorOptions=(panel:HTMLElement,label:string)=>
  Array.from(panel.querySelectorAll(`.automation-menu[aria-label="${label}"] button[value]`),button=>button.getAttribute("value"));

test("automations preselect the originating Bot and run in its home chat without model, thread or consent prompts",()=>{
  const panel=editor();
  expect(panel.querySelector("dialog")?.getAttribute("aria-label")).toBe("オートメーションを作成");
  expect(panel.querySelector<HTMLSelectElement>('select[aria-label="Bot"]')?.value).toBe("bot");
  expect(panel.textContent).toContain("Briefing");
  expect(panel.textContent).toContain("Other");
  expect(editorOptions(panel,"トリガー")).toEqual(["schedule","calendar","slack","gmail","other"]);
  expect(panel.textContent).toContain("Gmail");
  expect(Array.from(panel.querySelectorAll("bdi"),node=>node.textContent)).not.toContain("Mail");
  expect(editorOptions(panel,"タイミング")).toEqual(["once","hourly","daily","weekday","weekly","cron","event"]);
  expect(panel.textContent).toContain("Bot のホームチャットで実行");
  expect(panel.querySelector(".chat-model")).toBeNull();
  expect(panel.querySelector('[value="new"]')).toBeNull();
  expect(panel.querySelector("input[type=checkbox]")).toBeNull();
  expect(panel.textContent).not.toContain("MEMORY.md");
});

test("trigger logos match the service and leave non-Gmail mail connectors unbranded",()=>{
  const menu=editor();
  for (const service of ["slack","gmail"]) {
    const logo=mount(app=>app.mountIntakeIcon({service:`system.ai.${service}`})).querySelector(`[data-source="${service}"]`);
    expect(logo).not.toBeNull();
    expect(menu.querySelector(`[data-source="${service}"]`)?.outerHTML).toBe(logo!.outerHTML);
  }
  expect(mount(app=>app.mountIntakeIcon({service:"outlook"})).querySelector(".intake-logo")).toBeNull();
});

test("trigger selection only defaults to an unambiguous matching registration",()=>{
  const mail={host:"first",service:"system.ai.gmail",registration:"a",server:"gmail"};
  const slack={...mail,service:"slack",registration:"b"};
  const outlook={...mail,service:"outlook",registration:"c"};
  const jira={...mail,service:"jira",registration:"d"};
  const choices=[mail,slack,outlook,jira];
  expect(intakeSelection([slack],"gmail",mail,true)).toMatchObject({connection:mail,unverified:true});
  expect(intakeSelection([slack],"gmail",mail).unverified).toBe(false);
  expect(intakeSelection([slack],"gmail",undefined,true).unverified).toBe(true);
  expect(intakeSelection([mail],"gmail",mail,true).unverified).toBe(false);
  expect(intakeSelection([slack,outlook],"gmail")).toMatchObject({choices:[],picker:false,selected:undefined});
  expect(intakeSelection(choices,"slack")).toMatchObject({choices:[slack],picker:false,selected:slack});
  expect(intakeSelection(choices,"gmail",undefined,true)).toMatchObject({picker:true,selected:undefined});
  expect(intakeSelection(choices,"gmail")).toMatchObject({choices:[mail],picker:false,selected:mail});
  const work={...mail,service:"work-Gmail",registration:"e"};
  expect(intakeSelection([...choices,work],"gmail")).toMatchObject({choices:[mail,work],picker:true,selected:undefined});
  expect(intakeSelection([...choices,work],"gmail",work).selected).toEqual(work);
  expect(intakeSelection([{...mail,registration:"replacement"}],"gmail",mail)).toMatchObject({picker:true,selected:undefined});
  expect(intakeSelection(choices,"other")).toMatchObject({choices:[outlook,jira],picker:true});
});

test("saved schedules remain editable without additional destination controls",async()=>{
  const panel=editor({schedule});
  expect(editorOptions(panel,"タイミング")).not.toContain("once");
  expect(panel.textContent).not.toContain("待機中のタスクは中止されます");
  const migrated=editor({schedule:{...schedule,homeContext:0}});
  expect(migrated.textContent).toContain("履歴やメモリーを使いません");
  expect(migrated.textContent).not.toContain("ホームチャットで実行します");
  const signal=editor({schedule:{...schedule,trigger:"meetingStarted"}});
  expect(signal.textContent).not.toContain("会話で実行");
  let flush:()=>void;
  const task=mount(app=>{flush=app.flush;return app.mountTaskEditor({...props,agent:"bot"});});
  await Bun.sleep(0);flush!();
  expect(task.textContent).toContain("Tracker");
  expect(task.textContent).not.toContain("実行先");
});

test("a pending one-time personal run can be edited after its due date",()=>{
  const at=Date.now()-60000;
  const personal={...schedule,revision:1,status:"ready" as const,thread:null,at,due:at};
  const render=(due:number|null)=>editor({owner:"",personal:{...personal,due}});
  expect(render(at).textContent).not.toContain("これからの日時を指定してください。");
  expect(render(null).textContent).toContain("これからの日時を指定してください。");
});

test("a reminder is edited as a one-time automation for its Bot",()=>{
  const reminder={id:"r1",at:Date.now()+86400000,note:"Check the deck"};
  const panel=editor({reminder});
  expect(panel.textContent).toContain("オートメーションを編集");
  expect(editorOptions(panel,"タイミング")).toEqual([]);
  expect(panel.querySelector<HTMLSelectElement>('select[aria-label="Bot"]')?.disabled).toBe(true);
  expect(panel.querySelector("textarea")?.value).toBe("Check the deck");
  const migrated=editor({reminder:{...reminder,homeContext:0}});
  expect(migrated.textContent).toContain("履歴やメモリーを使いません");
  expect(migrated.textContent).not.toContain("ホームチャットで実行します");
  expect(panel.querySelector('[type="datetime-local"]')).not.toBeNull();
  expect(panel.textContent).toContain("14 / 500");
  expect(panel.querySelector(".automation-name")).toBeNull();
  expect(panel.textContent).not.toContain("会話で実行");
  expect(panel.querySelector('button[type=submit]')?.hasAttribute("disabled")).toBe(true);
});

test("recording metadata is disclosed without a checkbox",()=>{
  for (const trigger of ["started","finished"] as const) {
    const panel=editor({schedule:{...schedule,trigger,minutes:0}});
    expect(panel.textContent).not.toContain("送信先：");
    expect(panel.textContent).toContain(trigger==="started" ? "会議名、録音開始時刻" : "会議名、録音の開始・停止時刻");
    expect(panel.textContent).toContain("要約と文字起こしは、必要なときだけ");
    expect(panel.querySelector('[type="checkbox"]')).toBeNull();
  }
});

test("a calendar event automation keeps its Bot, event timing and disclosure without legacy controls",()=>{
  const event={...schedule,trigger:"calendar" as const,minutes:0,calendar:{eventAt:"invitation" as const,acceptedOnly:false}};
  const panel=editor({schedule:event});
  expect(panel.querySelector('[data-source="calendar"]')).not.toBeNull();
  expect(editorOptions(panel,"タイミング")).toEqual(["start","before","end","invitation"]);
  expect(panel.querySelector('button[value="invitation"]')?.getAttribute("aria-pressed")).toBe("true");
  expect(panel.textContent).toContain("初回の同期が完了した後");
  expect(panel.textContent).toContain("今後7日間にかかる予定");
  expect(panel.querySelector<HTMLSelectElement>('select[aria-label="Bot"]')?.required).toBe(true);
  expect(panel.textContent).not.toContain("Bot なし");
  expect(panel.textContent).not.toContain("個人チャット");
  expect(panel.querySelector('[type="checkbox"]')).toBeNull();
  expect(panel.querySelector('[type="time"]')).toBeNull();
  const start=editor({schedule:{...event,calendar:{eventAt:"start",acceptedOnly:false}}});
  expect(start.textContent).toContain("終日・不在・辞退した予定は除き");
  expect(scheduleLabel(event)).toBe("未回答の招待を新たに検出した時");
  expect(scheduleLabel({...event,name:"Prep",calendar:{eventAt:"end",acceptedOnly:false}})).toBe("Prep · 予定の終了時");
});

test("calendar package previews and editing retain the acceptance filter",()=>{
  const item:Schedule={...schedule,trigger:"calendar",minutes:0,calendar:{eventAt:"start",acceptedOnly:true,
    conditions:[{field:"participant",operator:"contains",value:"@example.com"}]}};
  expect(packageScheduleLabel(item)).toBe('予定の開始時 · 承諾した予定だけ · 参加者 含む "@example.com"');
  expect(scheduleLabel(item)).not.toContain("@example.com");
  const panel=editor({schedule:item});
  const accepted=panel.querySelector<HTMLInputElement>('input[type=checkbox]');
  expect(accepted?.checked).toBe(true);
  expect(accepted?.closest("label")?.textContent).toContain("承諾した予定だけ");
});

test("calendar filters show the persisted title and participant choices without a free-text intake mode",()=>{
  const panel=editor({schedule:{...schedule,trigger:"calendar",minutes:0,
    calendar:{eventAt:"end",acceptedOnly:false,conditions:[{field:"title",operator:"contains",value:"定例"},
      {field:"participant",operator:"excludes",value:"@example.com"}]}}});
  const selections=Array.from(panel.querySelectorAll("select"),field=>field.value);
  for (const value of ["title","participant","excludes"]) expect(selections).toContain(value);
  expect(Array.from(panel.querySelectorAll("input"),field=>field.value)).toContain("@example.com");
  expect(panel.textContent).toContain("すべての条件に合う予定");
  expect(panel.textContent).not.toContain("自由記述");
});

test("advance timing shows minutes or hours on edit and in the list",()=>{
  for (const [leadHours,amount,unit,label] of [[17/60,17,"minutes","予定の開始17分前"],[2,2,"hours","予定の開始2時間前"]] as const) {
    const event={...schedule,name:"準備",trigger:"calendar" as const,minutes:0,calendar:{eventAt:"before" as const,leadHours,acceptedOnly:false}};
    const panel=editor({schedule:event});
    expect(panel.textContent).toContain(label);
    expect(Array.from(panel.querySelectorAll("input"),field=>field.value)).toContain(String(amount));
    expect(Array.from(panel.querySelectorAll("select"),field=>field.value)).toContain(unit);
    expect(scheduleLabel(event)).toBe(`準備 · ${label}`);
  }
});

test("a legacy calendar rule keeps its schedule trigger and rule editor",()=>{
  const legacy={...schedule,trigger:"calendar" as const,minutes:0,calendar:{dailyAt:"08:00",acceptedOnly:false}};
  const panel=editor({calendarEnabled:false,schedule:legacy});
  expect(panel.querySelector('[data-source="schedule"]')).not.toBeNull();
  expect(panel.textContent).toContain("今日の残りの予定");
  expect(panel.querySelector('[type="checkbox"]')).not.toBeNull();
  expect(panel.textContent).toContain("設定でカレンダーを有効にすると");
  expect(scheduleLabel(legacy)).toBe("カレンダーの通知 · 毎日 08:00");
});

test("missing retry models point to the settings that control each task",()=>{
  const retry=(runMode:InboxTask["runMode"])=>{
    const task:InboxTask={agent:"bot",id:"t",created:0,thread:null,meeting:null,prompt:"Review",placement:"active",
      resolution:null,searchGrant:null,origin:runMode,runMode,revision:1,notice:"report",seen:true,status:"failed",error:"",
      retryDestination:{provider:"",model:"",connection:""}};
    return mount(app=>app.mountTaskRow({task,api,visit:()=>{},openAgent:()=>{}})).textContent;
  };
  expect(retry("automatic")).toContain("Bot の設定でモデル");
  expect(retry("manual")).toContain("手動タスクのモデル");
});

test("identical Gmail services on separate credential paths show the registration route and host",()=>{
  const host="accounts.cloud.databricks.com";
  const mail={host,service:"system.ai.gmail",registration:"managed"};
  expect(connectionLabel(mail)).toBe("system.ai.gmail · コネクタ · "+host);
  expect(connectionLabel({...mail,host:"dahlia",origin:host,registration:"direct"})).toBe("system.ai.gmail · データ・ツール連携 · "+host);
});
