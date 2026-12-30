import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import type { Client } from "../src/contract/api";
import { TaskRow } from "../src/ui/agents/TaskRow";
import type { InboxTask, Schedule } from "../src/contract/tasks";
import { AutomationEditor } from "../src/ui/agents/AutomationEditor";
import { IntakeIcon } from "../src/ui/agents/intake/IntakeIcon";
import { connectionLabel } from "../src/ui/agents/intake/labels";
import { intakeSelection } from "../src/ui/agents/intake/IntakeCatalog";
import { TaskEditor } from "../src/ui/agents/TaskEditor";
import { packageScheduleLabel } from "../src/ui/agents/TemplateSchedules";
import { scheduleLabel } from "../src/ui/agents/schedule-options";
import { initial } from "./fixtures/agent-conversation";

const api = {} as Client;
const props={api,changes:new EventTarget(),owner:"bot",roster:[{id:"other",name:"Other"},{id:"bot",name:"Briefing"}],close:()=>{},saved:()=>{}};
const schedule:Schedule={agent:"bot",id:"s1",trigger:"daily",minutes:540,prompt:"Brief me",due:null,enabled:true};

const editorOptions = (markup:string,label:string) =>
  [...markup.slice(markup.lastIndexOf(`aria-label="${label}"`)).split("</div>")[0]!.matchAll(/<button[^>]*value="([^"]+)"/g)].map(match=>match[1]);

test("automations preselect the originating Bot and run in its home chat without model, thread or consent prompts",()=>{
  const markup=renderToStaticMarkup(<AutomationEditor {...props}/>);
  expect(markup).toContain("オートメーションを作成");
  expect(markup).toMatch(/<option value="bot" selected="">Briefing/);
  expect(markup).toContain("Other");
  expect(editorOptions(markup,"トリガー")).toEqual(["schedule","calendar","slack","gmail","other"]);
  expect(markup).toContain(">Gmail</bdi>");
  expect(markup).not.toContain(">Mail</bdi>");
  expect(editorOptions(markup,"タイミング")).toEqual(["once","hourly","daily","weekday","weekly","cron","event"]);
  expect(markup).toContain("Bot のホームチャットで実行");
  expect(markup).not.toContain("chat-model");
  expect(markup).not.toContain('value="new"');
  expect(markup).not.toContain("checkbox");
  expect(markup).not.toContain("MEMORY.md");
});

test("trigger logos match the service and leave non-Gmail mail connectors unbranded",()=>{
  const menu=renderToStaticMarkup(<AutomationEditor {...props}/>);
  for (const service of ["slack","gmail"]) {
    const logo=renderToStaticMarkup(<IntakeIcon service={`system.ai.${service}`}/>);
    expect(logo).toContain(`data-source="${service}"`);
    expect(menu).toContain(logo);
  }
  expect(renderToStaticMarkup(<IntakeIcon service="outlook"/>)).not.toContain("intake-logo");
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

test("saved schedules remain editable without additional destination controls",()=>{
  const markup=renderToStaticMarkup(<AutomationEditor {...props} schedule={schedule}/>);
  expect(editorOptions(markup,"タイミング")).not.toContain("once");
  expect(markup).not.toContain("待機中のタスクは中止されます");
  const migrated=renderToStaticMarkup(<AutomationEditor {...props} schedule={{...schedule,homeContext:0}}/>);
  expect(migrated).toContain("履歴やメモリーを使いません");
  expect(migrated).not.toContain("ホームチャットで実行します");
  const signal=renderToStaticMarkup(<AutomationEditor {...props} schedule={{...schedule,trigger:"meetingStarted"}}/>);
  expect(signal).not.toContain("会話で実行");
  expect(renderToStaticMarkup(<TaskEditor api={api} agent={{...initial,id:"bot"}} close={()=>{}} saved={()=>{}}/>)).not.toContain("実行先");
});

test("a pending one-time personal run can be edited after its due date",()=>{
  const at=Date.now()-60000;
  const personal={...schedule,revision:1,status:"ready" as const,thread:null,at,due:at};
  const render=(due:number|null)=>renderToStaticMarkup(<AutomationEditor {...props} owner="" personal={{...personal,due}}/>);
  expect(render(at)).not.toContain("これからの日時を指定してください。");
  expect(render(null)).toContain("これからの日時を指定してください。");
});

test("a reminder is edited as a one-time automation for its Bot",()=>{
  const reminder={id:"r1",at:Date.now()+86400000,note:"Check the deck"};
  const markup=renderToStaticMarkup(<AutomationEditor {...props} reminder={reminder}/>);
  expect(markup).toContain("オートメーションを編集");
  expect(editorOptions(markup,"タイミング")).toEqual([]);
  expect(markup).toMatch(/<select aria-label="Bot" disabled=""/);
  expect(markup).toContain("Check the deck");
  const migrated=renderToStaticMarkup(<AutomationEditor {...props} reminder={{...reminder,homeContext:0}}/>);
  expect(migrated).toContain("履歴やメモリーを使いません");
  expect(migrated).not.toContain("ホームチャットで実行します");
  expect(markup).toContain('type="datetime-local"');
  expect(markup).toContain("14 / 500");
  expect(markup).not.toContain("automation-name");
  expect(markup).not.toContain("会話で実行");
  expect(markup.match(/<button[^>]*>保存/)![0]).toContain("disabled");
});

test("recording metadata is disclosed without a checkbox",()=>{
  for (const trigger of ["started","finished"] as const) {
    const markup=renderToStaticMarkup(<AutomationEditor {...props} schedule={{...schedule,trigger,minutes:0}}/>);
    expect(markup).not.toContain("送信先：");
    expect(markup).toContain(trigger==="started" ? "会議名、録音開始時刻" : "会議名、録音の開始・停止時刻");
    expect(markup).toContain("要約と文字起こしは、必要なときだけ");
    expect(markup).not.toContain('type="checkbox"');
  }
});

test("a calendar event automation keeps its Bot, event timing and disclosure without legacy controls",()=>{
  const event={...schedule,trigger:"calendar" as const,minutes:0,calendar:{eventAt:"invitation" as const,acceptedOnly:false}};
  const markup=renderToStaticMarkup(<AutomationEditor {...props} schedule={event}/>);
  expect(markup).toContain('data-source="calendar"');
  expect(editorOptions(markup,"タイミング")).toEqual(["start","before","end","invitation"]);
  expect(markup).toMatch(/<button[^>]*value="invitation"[^>]*aria-pressed="true"/);
  expect(markup).toContain("初回の同期が完了した後");
  expect(markup).toContain("今後7日間にかかる予定");
  expect(markup).toMatch(/<select aria-label="Bot" required=""/);
  expect(markup).not.toContain("Bot なし");
  expect(markup).not.toContain("個人チャット");
  expect(markup).not.toContain('type="checkbox"');
  expect(markup).not.toContain('type="time"');
  const start=renderToStaticMarkup(<AutomationEditor {...props} schedule={{...event,calendar:{eventAt:"start",acceptedOnly:false}}}/>);
  expect(start).toContain("終日・不在・辞退した予定は除き");
  expect(scheduleLabel(event)).toBe("未回答の招待を新たに検出した時");
  expect(scheduleLabel({...event,name:"Prep",calendar:{eventAt:"end",acceptedOnly:false}})).toBe("Prep · 予定の終了時");
});

test("calendar package previews and editing retain the acceptance filter",()=>{
  const item:Schedule={...schedule,trigger:"calendar",minutes:0,calendar:{eventAt:"start",acceptedOnly:true,
    conditions:[{field:"participant",operator:"contains",value:"@example.com"}]}};
  expect(packageScheduleLabel(item)).toBe('予定の開始時 · 承諾した予定だけ · 参加者 含む "@example.com"');
  expect(scheduleLabel(item)).not.toContain("@example.com");
  const markup=renderToStaticMarkup(<AutomationEditor {...props} schedule={item}/>);
  expect(markup).toContain('type="checkbox" checked=""/>承諾した予定だけ');
});

test("calendar filters show the persisted title and participant choices without a free-text intake mode",()=>{
  const markup=renderToStaticMarkup(<AutomationEditor {...props} schedule={{...schedule,trigger:"calendar",minutes:0,
    calendar:{eventAt:"end",acceptedOnly:false,conditions:[{field:"title",operator:"contains",value:"定例"},
      {field:"participant",operator:"excludes",value:"@example.com"}]}}}/>);
  expect(markup).toContain('value="title" selected=""');
  expect(markup).toContain('value="participant" selected=""');
  expect(markup).toContain('value="excludes" selected=""');
  expect(markup).toContain('value="@example.com"');
  expect(markup).toContain("すべての条件に合う予定");
  expect(markup).not.toContain("自由記述");
});

test("advance timing shows minutes or hours on edit and in the list",()=>{
  for (const [leadHours,amount,unit,label] of [[17/60,17,"minutes","予定の開始17分前"],[2,2,"hours","予定の開始2時間前"]] as const) {
    const event={...schedule,name:"準備",trigger:"calendar" as const,minutes:0,calendar:{eventAt:"before" as const,leadHours,acceptedOnly:false}};
    const markup=renderToStaticMarkup(<AutomationEditor {...props} schedule={event}/>);
    expect(markup).toContain(label);
    expect(markup).toContain(`value="${amount}"`);
    expect(markup).toContain(`value="${unit}" selected=""`);
    expect(scheduleLabel(event)).toBe(`準備 · ${label}`);
  }
});

test("a legacy calendar rule keeps its schedule trigger and rule editor",()=>{
  const legacy={...schedule,trigger:"calendar" as const,minutes:0,calendar:{dailyAt:"08:00",acceptedOnly:false}};
  const markup=renderToStaticMarkup(<AutomationEditor {...props} calendarEnabled={false} schedule={legacy}/>);
  expect(markup).toContain('data-source="schedule"');
  expect(markup).toContain("今日の残りの予定");
  expect(markup).toContain('type="checkbox"');
  expect(markup).toContain("設定でカレンダーを有効にすると");
  expect(scheduleLabel(legacy)).toBe("カレンダーの通知 · 毎日 08:00");
});

test("missing retry models point to the settings that control each task",()=>{
  const retry=(runMode:InboxTask["runMode"])=>{
    const task:InboxTask={agent:"bot",id:"t",created:0,thread:null,meeting:null,prompt:"Review",placement:"active",
      resolution:null,searchGrant:null,origin:runMode,runMode,revision:1,notice:"report",seen:true,status:"failed",error:"",
      retryDestination:{provider:"",model:"",connection:""}};
    return renderToStaticMarkup(<TaskRow compact api={api} task={task} visit={()=>{}}/>);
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
