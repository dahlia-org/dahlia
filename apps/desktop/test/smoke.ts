import { $ } from "bun";
import { delegationExcerpt } from "../src/contract/delegations";
import { exerciseSolidMain } from "./smoke-solid-main";
import { exerciseSolidChat } from "./smoke-solid-chat";
import { chmod, cp, mkdtemp, realpath, rm } from "node:fs/promises";
import { basename, join, resolve } from "node:path";
import { fixtureHelper, nativeHelper, searchHelper } from "../native";
import { SearchDictionaries } from "../src/platform/search-dictionaries";
import { tmpdir } from "node:os";
import { Store } from "../src/storage/store";
import { DocumentCore } from "../lib/documents/core";
import { ProviderConnection } from "../src/storage/provider-connection";
import { recoveryBinding } from "../src/main/chat-recovery";
import { generationContext } from "../src/main/generation-context";
import { exampleCanvas } from "../src/contract/canvas";
import { agentLink } from "../src/contract/agent-link";
import { chatPrefix } from "../src/ui/chat/draft-text";
import { exerciseSettings } from "./smoke-settings";
import { exercisePiLaunch } from "./smoke-pi-launch";
import { exercisePlugins, exerciseTranscriptPermission } from "./smoke-plugins";
import { exerciseStorage, storageFixture } from "./smoke-storage";
import { checkCanvasWindow, exerciseCanvasVersions, openCanvasWindow } from "./smoke-canvas";
import { exerciseRecognition } from "./smoke-recognition";
import { exerciseSetup } from "./smoke-setup";
import { exerciseNavigation } from "./smoke-navigation";
import { exerciseProjects } from "./smoke-projects";
import { exerciseMeetingSelection } from "./smoke-meeting-selection";
import { exerciseMeetingLabels } from "./smoke-meeting-labels";
import { exerciseFilters, exerciseProjectSearch, exerciseImageSearch, exerciseTagSearch } from "./smoke-search";
import { exerciseRecovery } from "./smoke-recovery";
import { exerciseCalendar } from "./smoke-calendar";
import { calendarReply, exerciseCalendarChat } from "./smoke-calendar-chat";
import { exerciseAgents } from "./smoke-agents";
import { exerciseAgentDock } from "./smoke-agent-dock";
import { exerciseAgentSidebar } from "./smoke-agent-sidebar";
import { exerciseHelperHistory } from "./smoke-helper-history";
import { exerciseAgentViews } from "./smoke-agent-views";
import { exerciseMemory } from "./smoke-memory";
import { exerciseIntake, exercisePackageIntake } from "./smoke-intake";
import { exerciseChat } from "./smoke-chat";
import { exerciseChatDock } from "./smoke-chat-dock";
import { exerciseChatFiles, fileExample, fileReply } from "./smoke-chat-files";
import { checkGatewaySettings, checkRemovedService, exerciseMcpPage, openServices } from "./smoke-services";
import { exerciseNewChat, organizeReply, reviewAnswer, reviewCode } from "./smoke-new-chat";
import { exerciseSummaryExport, exerciseSummaryImages } from "./smoke-summary";
import { exerciseCaptureAnalysis, exerciseImageEditor } from "./smoke-images";
import { checkRecoveredAudio, exerciseCapture, exerciseInputRecovery, exerciseLiveCaptions, exerciseVolume } from "./smoke-recording";
import { instrumentSmoke, instrumentView, launchSmoke } from "./smoke-runtime";
import { exerciseSpeech, speechFixture } from "./smoke-speech";
import { checkTranscriptReading } from "./smoke-transcript";
import { installSmokeClock, smokeClockOffset } from "./smoke-clock";

const steps={
  exerciseSolidChat,exerciseSolidMain,
  checkTranscriptReading,
  exerciseMeetingSelection, exerciseMeetingLabels, exerciseAgentViews,
  checkCanvasWindow, exerciseCanvasVersions, openCanvasWindow,
  exerciseProjects, exerciseFilters, exerciseProjectSearch, exerciseImageSearch, exerciseTagSearch, exerciseCaptureAnalysis,
  checkGatewaySettings, checkRemovedService, exerciseMcpPage, openServices, exerciseSummaryExport,
  setup:exerciseSetup, speech:exerciseSpeech, recognition:exerciseRecognition, storage:exerciseStorage,
  newChat:exerciseNewChat, exerciseChatFiles, exercisePiLaunch, exercisePlugins, exerciseTranscriptPermission,
  settings:exerciseSettings, navigation:exerciseNavigation, calendar:exerciseCalendar, agents:exerciseAgents, memory:exerciseMemory,
  chat:exerciseChat, exerciseChatDock, exerciseAgentDock, exerciseAgentSidebar, exerciseHelperHistory, reviewImages:exerciseSummaryImages, calendarChat:exerciseCalendarChat, recovery:exerciseRecovery,
  intake:exerciseIntake, packageIntake:exercisePackageIntake, capture:exerciseCapture, editImages:exerciseImageEditor,
  volume:exerciseVolume, inputRecovery:exerciseInputRecovery, liveCaptions:exerciseLiveCaptions,
};

async function exercise(audio:boolean, timeoutMs:number, bilingual:boolean, translation:boolean, actions:typeof steps, solidChat:boolean, solidMain:boolean, missingSpeechModel:boolean) {
  const {settings,navigation,calendar,agents,chat,reviewImages,calendarChat,recovery,intake,packageIntake,
    capture,editImages,inputRecovery,liveCaptions}=actions;
  window.addEventListener('keydown',event=>{
    if (event.isTrusted && !event.metaKey && !event.ctrlKey && event.key.length===1) event.preventDefault();
  },true);
  window.addEventListener('beforeinput',event=>{
    if (event.isTrusted && (event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement)) event.preventDefault();
  },true);
  const wait = (ms:number) => new Promise(resolve => setTimeout(resolve,ms));
  const renderer = window as Window & {smokeTrace?:(input:{step:string;seedSummary?:string;recoverInputs?:boolean;readCaptions?:boolean;reviewFixture?:boolean})=>Promise<string>};
  let rendererError="";
  window.addEventListener("error",event=>{rendererError ||= event.message;});
  window.addEventListener("unhandledrejection",event=>{rendererError ||= String(event.reason);});
  async function find(selector:string, text = "") {
    renderer.smokeTrace?.({step: `${selector} ${text}`});
    const deadline = Date.now() + (audio ? 20_000 : 10_000);
    while (true) {
      const element = Array.from(document.querySelectorAll<HTMLElement>(selector)).find(item=>item.innerText.includes(text));
      if (element) return element;
      if (Date.now() >= deadline) break;
      await wait(50);
    }
    const match = document.querySelector<HTMLElement>(selector);
    const alert = document.querySelector('[role=alert]')?.textContent ?? '';
    const active = [...document.querySelectorAll<HTMLElement>('main [aria-pressed=true], main [aria-selected=true], dialog[open]')]
      .map(item=>item.getAttribute('aria-label') ?? item.innerText.slice(0,40));
    const visibility=`${document.visibilityState}, hidden=${document.hidden}, focused=${document.hasFocus()}`;
    throw new Error(`Missing ${selector} ${text}: ${alert} ${rendererError} (found: ${match?.innerText.slice(0,100) ?? 'none'}; ${location.pathname}; ${visibility}; active: ${active.join(', ')}; view: ${document.body.innerText.slice(-300)})`);
  }
  async function type(selector:string, value:string) {
    const element = await find(selector);
    Object.getOwnPropertyDescriptor(Object.getPrototypeOf(element),"value")!.set!.call(element,value);
    element.dispatchEvent(new Event("input",{bubbles:true}));
    await wait(200);
  }
  async function slide(index:number,label:string) {
    const slider='.chat-model-popup:popover-open .chat-reasoning input[type=range]';
    const input=await find(slider) as HTMLInputElement;
    input.focus();
    await type(slider,String(index));
    if (input.ariaValueText!==label) throw Error("Unexpected effort preview: "+input.ariaValueText);
    input.dispatchEvent(new Event("change",{bubbles:true}));
    input.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",bubbles:true,cancelable:true}));
    await waitFor(()=>!document.querySelector(slider));
  }
  async function tab(name:string) {
    const trigger = await find('.tabs [role="tab"]',name);
    trigger.dispatchEvent(new MouseEvent("mousedown",{bubbles:true}));
    await wait(100);
  }
  async function waitFor(check:()=>boolean, timeoutMs = 5000) {
    const deadline = Date.now() + timeoutMs;
    while (!check()) {
      const error=localStorage.getItem("smoke-window-error");
      if (error) throw new Error(error);
      if (Date.now() >= deadline) throw new Error(`Window not ready: ${location.pathname} ${check.toString().slice(0,72)} ${document.querySelector('[role=alert]')?.textContent ?? ''}`);
      await wait(50);
    }
  }
  async function checkWindow(content:Element) {
    const drag=await find(".electrobun-webkit-app-region-drag");
    const area=drag.getBoundingClientRect();
    const target=content.getBoundingClientRect();
    if (area.top!==0 || area.height<28 || area.width<innerWidth/2 || (target.top<28 && target.left<80) ||
        drag.querySelector("button:not(.electrobun-webkit-app-region-no-drag)")) {
      throw new Error(`Window controls overlap on ${location.pathname}`);
    }
  }
  async function readReply(choice:HTMLElement,number:number,body=`未読の回答 ${number}`) {
    let focused=false;
    let visible=true;
    let intersection='pending';
    const observer=new IntersectionObserver(entries=>{
      const entry=entries.at(-1);
      intersection=`${entry?.isIntersecting}:${entry?.intersectionRect.height}`;
    });
    Object.defineProperty(document,'hasFocus',{configurable:true,value:()=>focused});
    Object.defineProperty(document,'visibilityState',{configurable:true,get:()=>visible ? 'visible' : 'hidden'});
    try {
      choice.click();
      const answer=await find('.chat article[data-unread]',body);
      observer.observe(answer);
      await waitFor(()=>intersection.startsWith('true:') && answer.getBoundingClientRect().height>0);
      const unread=()=>answer.hasAttribute('data-unread') && (location.pathname==='/index.html'
        ? !!document.querySelector('.workspace-bar .agent-crumb .reply-dot')
        : document.querySelector('.thread-bar .history-trigger')?.getAttribute('aria-description')==='未読');
      if (!unread()) throw new Error('Unfocused window acknowledged an answer');
      visible=false;
      document.dispatchEvent(new Event('visibilitychange'));
      focused=true;
      window.dispatchEvent(new Event('focus'));
      await wait(450);
      if (!unread()) throw new Error('Hidden window acknowledged an answer');
      const log=answer.closest<HTMLElement>('[role=log]')!;
      const original=log.style.height;
      log.style.height='2px';
      answer.scrollIntoView({block:'end'});
      await wait(150);
      visible=true;
      document.dispatchEvent(new Event('visibilitychange'));
      await wait(500);
      if (!unread()) throw new Error('Two visible pixels acknowledged an answer');
      log.style.height=original;
      answer.scrollIntoView({block:'end'});
      await waitFor(()=>answer.isConnected && !answer.hasAttribute('data-unread') && !document.querySelector('.chat [role=log][aria-busy=true]'));
      if (location.pathname==='/index.html') {
        await find('aside .thread-option:not([data-unread]) [aria-current=true]',`整理の練習 ${String(number).padStart(2,'0')}`);
      }
    } catch (error) {
      const answer=document.querySelector('.chat article[data-role=assistant]');
      const row=document.querySelector<HTMLElement>('aside .thread-option[data-current=true]');
      throw new Error(`${error} ${JSON.stringify({visibility:document.visibilityState,focused:document.hasFocus(),
        modal:!!document.querySelector('dialog:modal'),intersection,bounds:answer?.getBoundingClientRect(),
        matched:answer?.hasAttribute('data-match'),selected:row?.innerText,busy:answer?.parentElement?.getAttribute('aria-busy')})}`);
    } finally {
      observer.disconnect();
      Reflect.deleteProperty(document,'hasFocus');
      Reflect.deleteProperty(document,'visibilityState');
    }
  }
  const agentPage=()=>document.querySelector<HTMLIFrameElement>(".agent-document iframe")?.contentDocument?.body;
  async function savedAppearance() {
    const key=`smoke-appearance:${location.pathname}`;
    const root=document.documentElement;
    const report=()=>localStorage.setItem(key,[document.visibilityState,root.lang,root.dataset.theme,root.dataset.sidebar,
      getComputedStyle(root).fontSize].join('/'));
    const changes=new MutationObserver(report);
    changes.observe(root,{attributes:true,attributeFilter:['lang','data-theme','data-sidebar','style']});
    report();
    await waitFor(() => root.lang === 'en' && root.dataset.theme === 'dark' &&
      root.dataset.sidebar === 'compact' && getComputedStyle(root).fontSize === '16px', timeoutMs);
    changes.disconnect();
    if (location.pathname === '/agent.html') await find('.agent-document button', 'Back');
    localStorage.setItem(key, 'saved');
    if (location.pathname !== '/index.html') await waitFor(() => document.documentElement.lang === 'ja', timeoutMs);
  }
  if (solidMain && location.pathname!=="/index.html") {
    const chat=location.pathname==="/chat.html",agent=location.pathname==="/agent.html";
    const key="solid-window:"+location.pathname;
    const ready=(english:boolean)=>agent ? document.querySelector(".agent-document button")?.textContent===(english ? "Back" : "戻る") :
      chat ? document.querySelector(".move-chat")?.ariaLabel===(english ? "Return to main window" : "メインに戻す") :
      document.querySelector(".canvas-link button")?.ariaLabel===(english ? "Copy canvas link" : "キャンバスのリンクをコピー");
    const root=document.documentElement;
    await waitFor(()=>root.lang==="ja" && ready(false));
    if (chat) {
      const field='.composer textarea[aria-label="質問"]:enabled';
      const input=await find(field) as HTMLTextAreaElement;
      await waitFor(()=>input.value==="主窓の下書き");
      await type(field,"別窓で追記した下書き");
    }
    localStorage.setItem(key,"ready");
    await waitFor(()=>root.lang==="en" && ready(true),timeoutMs);
    localStorage.setItem(key,"en");
    await waitFor(()=>root.lang==="ja" && ready(false) && root.dataset.theme==="dark" && root.dataset.colorTheme==="grove",timeoutMs);
    localStorage.setItem(key,"saved");
    if (chat) {
      await waitFor(()=>localStorage.getItem("solid-chat-transfer")==="return",timeoutMs);
      (await find('.move-chat[aria-label="メインに戻す"]:enabled')).click();
    }
    return;
  }
  if (solidChat && location.pathname==="/chat.html") return actions.exerciseSolidChat(find,type,waitFor,checkWindow);
  if (location.pathname==="/chat.html") {
    const question='.composer textarea[aria-label="質問"]:enabled';
    await checkWindow(await find('.thread-bar :is(.history-trigger,.thread-title)'));
    if (localStorage.getItem('smoke-related-window')==='open') {
      const route=await find('.thread-review-route','発表の準備');
      await find('.thread-review','整理の練習 26');
      await find('.related-chats[data-direction=incoming]','受け取った依頼');
      await find('.related-row[data-state=running]','見出しを付けて');
      if (route.scrollWidth>route.clientWidth+1) throw new Error('Clipped sharing scope in the requested chat');
      localStorage.setItem('smoke-related-window','ready');
      await find('.chat article[data-origin=answer]','試験導入の予定');
      await waitFor(()=>!document.querySelector('.tool-review'));
      (await find('.work-toggle[aria-expanded=false][aria-description="操作 1 件"]')).click();
      await find('.chat-operation[data-state=completed] summary','会話を検索');
      localStorage.setItem('smoke-related-window','answered');
      return;
    }
    const helperSource=localStorage.getItem('smoke-helper-history');
    if (helperSource) {
      await actions.exerciseHelperHistory(find,waitFor,helperSource);
      localStorage.removeItem('smoke-helper-history');
      (await find('.move-chat[aria-label="メインに戻す"]:enabled')).click();
      return;
    }
    if (localStorage.getItem('smoke-agent-window')==='open') {
      try {
        await find('.chat article','まずは宿題を整理しましょう');
        await find('.thread-bar .thread-title','記録係');
        if (document.querySelector('.thread-bar :is(.history-trigger,[aria-label="新しい会話"]),.thread-picker')) throw new Error('Unexpected Bot chat history');
        localStorage.setItem('smoke-agent-window','ready');
        await find('.tool-review .review-notice','test / test');
        await waitFor(()=>localStorage.getItem('smoke-review-open')==='yes',20_000);
        await find('.tool-review .review-signal','録音終了時（合図のみ）');
        if (document.querySelectorAll('.tool-review .review-signal').length!==2) throw new Error('Wrong signal count');
        const hint=await find('.tool-review .review-signal .signal-tasks','前回の議題');
        if (hint.querySelector('button') || hint.scrollWidth>hint.clientWidth+1) throw new Error('Invalid related task review');
        (await find('.tool-review button.primary','今回だけ共有')).click();
        await find('.tool-review .review-heading','イベントを閉じる');
        await find('.tool-review .review-signal','0〜12秒');
        (await find('.tool-review button.danger','イベントを閉じる')).click();
        await find('.chat article','録音終了の合図を確認しました');
        await find('.chat .steer-label','イベント通知');
        const notice=await find('.work-toggle[aria-expanded=false]','イベント通知');
        if (notice.querySelector('.work-duration')) throw new Error('Invented notification duration');
        notice.click();
        await find('.chat-operation[data-state=completed] summary','受信箱を確認');
        await find('.chat-operation[data-state=completed] summary','イベントを対応済みにする');
        localStorage.setItem('smoke-agent-window','approved');
        (await find('.move-chat[aria-label="メインに戻す"]:enabled')).click();
      } catch (error) { localStorage.setItem('smoke-agent-window',String(error)); }
      return;
    }
    await find('.chat-attachments img');
    const input=await find(question) as HTMLTextAreaElement;
    if (input.value!=='メインからの下書き') throw new Error('Detached chat lost its draft');
    await actions.exercisePlugins(find,type,waitFor,"detached");
    if (audio) await find('.approval-trigger[data-approval=ask]:enabled','常に確認');
    await type(question,'別窓からの下書き');
    await find('.thread-bar [aria-label="新しい会話"]:enabled');
    window.dispatchEvent(new KeyboardEvent('keydown',{key:'N',metaKey:true,shiftKey:true,cancelable:true}));
    await waitFor(()=>!input.isConnected && document.activeElement instanceof HTMLTextAreaElement &&
      document.activeElement.matches(question) && document.activeElement.value==='');
    (await find('.thread-bar .history-trigger:enabled')).click();
    (await find('.thread-picker .thread-section[data-group=settled] h3 button')).click();
    await readReply(await find('.thread-picker [data-unread] [data-choice]','整理の練習 24'),24);
    const sent=await find('.chat article[data-role=user][aria-label="自分の発言"]','整理の練習 24');
    if (sent.querySelector('header') || !sent.querySelector('.sent-meta time[datetime]') || sent.innerText.includes('あなた')) throw new Error('Unexpected sender heading or missing time');
    const copy=sent.querySelector<HTMLButtonElement>('.sent-meta button[aria-label="発言をコピー"]');
    if (!copy) throw new Error('Missing copy action on the selected message');
    if (!sent.querySelector('.sent-bubble + .sent-meta') || (!sent.matches(':hover') && matchMedia('(hover:hover)').matches && getComputedStyle(copy).opacity!=='0')) throw new Error('Unexpected sent actions');
    copy.focus();
    await waitFor(()=>document.activeElement===copy);
    const visible=document.hasFocus() || sent.matches(':hover') || !matchMedia('(hover:hover)').matches;
    await waitFor(()=>getComputedStyle(copy).opacity===(visible ? '1' : '0'));
    copy.click();
    await waitFor(()=>copy.dataset.status==='copied' && getComputedStyle(copy).opacity==='1');
    if ((await find(question) as HTMLTextAreaElement).value || document.querySelector('.chat-attachments img')) throw new Error('Draft leaked across conversations');
    (await find('.thread-bar .history-trigger:enabled')).click();
    await find('.thread-picker [data-draft]','送らずに残しておく質問');
    (await find('.thread-picker [data-draft]','別窓からの下書き')).click();
    await find('.chat-attachments img');
    if ((await find(question) as HTMLTextAreaElement).value!=='別窓からの下書き') throw new Error('Unsent draft not restored');
    if (audio) await find('.approval-trigger[data-approval=ask]:enabled','常に確認');
    const dock=await find('.move-chat[aria-label="メインに戻す"]:enabled');
    const bounds=dock.getBoundingClientRect();
    if (bounds.right>innerWidth || !dock.contains(document.elementFromPoint(bounds.x+8,bounds.y+8))) throw new Error('Cannot reach the dock control');
    await actions.openServices(find,waitFor,audio,false);
    localStorage.setItem('smoke-chat-window','ready');
    await waitFor(()=>localStorage.getItem('smoke-chat-window')==='return',20_000);
    dock.click();
    return;
  }
  if (location.pathname==="/agent.html") {
    localStorage.setItem('smoke-agent-count',String(Number(localStorage.getItem('smoke-agent-count'))+1));
    await waitFor(()=>!!agentPage()?.textContent?.includes("Static list"));
    await checkWindow(await find(".agent-document button","戻る"));
    (await find('.agent-document .agent-link')).click();
    await find('.agent-document .agent-link[data-status=copied]');
    localStorage.setItem("smoke-agent","ready");
    await savedAppearance();
    return;
  }
  if (location.pathname==="/canvas.html") {
    await actions.checkCanvasWindow(find,waitFor,checkWindow);
    await savedAppearance();
    return;
  }
  for (const key of ["smoke-window-error","smoke-helper-history","smoke-agent-window","smoke-related-window"]) localStorage.removeItem(key);
  const windows = ['agent', 'canvas'].map(name => `smoke-appearance:/${name}.html`);
  for (const key of windows) localStorage.removeItem(key);
  if (solidMain && document.documentElement.hasAttribute("data-reopen")) return actions.exerciseSolidMain(find,type,waitFor);
  const stage=document.documentElement.dataset.roundtrip;
  if (stage) {
    const host=window as Window & {smokeTrace?:(data:{step:string;saveFailure?:number;solidMainDone?:true})=>Promise<void>};
    const expected=stage==="rollback" ? "移行後の会議" : "保存の再試行";
    (await find(".meeting-row button.row",expected)).click();
    await find("input.meeting-title");
    if (!host.smokeTrace) throw Error("Missing roundtrip bridge");
    if (!!document.querySelector('.shell[data-renderer="solid"]')!==(stage==="upgrade")) throw Error("Wrong renderer: "+stage);
    if (stage!=="upgrade") await tab("メモ");
    const note=await find('.dahlia-document[contenteditable="true"]');
    const journal=document.documentElement.dataset.smokeJournal!;
    if (stage==="before") {
      await host.smokeTrace({step:"interrupt legacy save",saveFailure:1});
      note.focus();
      if (!document.execCommand("insertText",false,"切替前のメモ")) throw Error("Could not type legacy note");
      await find('[role="alert"]',"smoke-save-1");
      const unformatted=localStorage.getItem(journal);
      const editor=(note as HTMLElement & {editor:{commands:{selectAll():boolean}}}).editor;
      if (!editor.commands.selectAll()) throw Error("Legacy selection failed");
      (await find('.notes button[aria-label="太字"]')).click();
      await find(".dahlia-document strong","切替前のメモ");
      await waitFor(()=>{
        const staged=localStorage.getItem(journal);
        return staged!==unformatted && !!JSON.parse(staged ?? "null")?.checkpoint;
      });
    } else {
      await find(".dahlia-document strong","切替前のメモ");
      if (localStorage.getItem(journal)!==null) throw Error("Journal not cleared after recovery");
      if (stage==="upgrade") {
        await type("input.meeting-title","移行後の会議");
        await find(".meeting-row button.row","移行後の会議");
        await waitFor(()=>!localStorage.getItem(journal));
      }
    }
    await host.smokeTrace({step:stage,solidMainDone:true});
    return;
  }
  if (document.documentElement.dataset.watch) {
    await find('.shell[data-renderer="solid"]');
    const host=window as Window & {smokeTrace?:(data:{step:string;solidMainDone?:true;saveFailure?:number})=>Promise<boolean>};
    if (!host.smokeTrace) throw Error("Missing watch smoke bridge");
    const expected=sessionStorage.getItem("watch-meeting");
    if (expected) {
      await find(".meeting-info");
      const field=await find(".meeting-title") as HTMLInputElement;
      if (field.value!==expected) throw Error("Reload opened a different meeting");
      await host.smokeTrace({step:"restored",solidMainDone:true});
      return;
    }
    (await find(".meeting-row button.row","訪問記録")).click();
    const title=await find(".meeting-title") as HTMLInputElement;
    const info=await find('.meeting-preview [aria-keyshortcuts="Meta+6"]');
    const capture=await find(".meeting-header #capture");
    if (parseFloat(getComputedStyle(title).fontSize)<=parseFloat(getComputedStyle(info).fontSize) ||
        getComputedStyle(title).borderTopWidth!=="0px" || getComputedStyle(info).borderTopWidth!=="0px" ||
        capture.getBoundingClientRect().right>innerWidth) throw Error("Meeting header or tab styles overridden");
    (await find('.meeting-preview [role=tab][aria-selected=true]')).focus();
    info.click();
    await find(".meeting-info");
    if (document.activeElement!==info) throw Error("Tab focus stayed on the previous page");
    const search=await find("#search") as HTMLInputElement;
    search.focus();
    await type("#search","訪問");
    if (document.activeElement!==search) throw Error("Search input lost focus");
    if (await host.smokeTrace({step:"watch-check"})) throw Error("Reload accepted during search, window focused="+document.hasFocus());
    await type("#search","");
    title.focus();
    if (await host.smokeTrace({step:"watch-check"})) throw Error("Reload accepted during input");
    await host.smokeTrace({step:"fail watch edit",saveFailure:1});
    await type(".meeting-title","保存の再試行");
    title.blur();
    await find('.meeting-preview [role="alert"]',"smoke-save-1");
    const journal=document.documentElement.dataset.smokeJournal!;
    if (!localStorage.getItem(journal)?.includes("保存の再試行") || await host.smokeTrace({step:"watch-check"}))
      throw Error("Reload allowed with an unsaved meeting");
    await host.smokeTrace({step:"retry watch edit",saveFailure:0});
    (await find('.meeting-preview [role="alert"] button',"再試行")).click();
    await waitFor(()=>!localStorage.getItem(journal));
    await find(".meeting-row button.row","保存の再試行");
    if (!await host.smokeTrace({step:"watch-check"})) throw Error("Idle workspace blocked reload");
    sessionStorage.setItem("watch-meeting",title.value);
    location.reload();
    return;
  }
  await recovery(find,waitFor,"startup");
  if (solidMain) {
    await recovery(find,waitFor,"home",".meeting-preview .meeting-note");
    return actions.exerciseSolidMain(find,type,waitFor,audio ? async()=>{
      await actions.speech(find,waitFor);
      await actions.volume(find,waitFor,".dock-controls",true);
      await actions.capture(find,waitFor);
    } : undefined,missingSpeechModel,actions.recognition,actions.storage,actions.exercisePiLaunch);
  }
  if (solidChat) {
    await find(".home");
    return actions.exerciseSolidChat(find,type,waitFor,checkWindow);
  }
  await actions.setup(find,waitFor,type);
  await calendar(find, waitFor);
  await navigation(find, type, waitFor, tab);
  for (const name of ["要約","Canvas"]) {
    await tab(name);
    if (name==="Canvas") {
      await actions.openCanvasWindow(find,type,waitFor);
      (await find("button","図のひな形")).click();
      const frame = await find("iframe.canvas-viewer") as HTMLIFrameElement;
      for (let attempt=0;attempt<100;attempt++) {
        if (frame.contentDocument?.querySelector("svg") && frame.contentDocument.body.textContent?.includes("Topic")) break;
        if (attempt===99) throw new Error("Canvas failed: "+frame.contentDocument?.body.innerText);
        await wait(50);
      }
      (await find(".editor button","保存")).click();
      await wait(200);
    } else {
      const style = await find('.editor select[aria-label="要約スタイル"]') as HTMLSelectElement;
      if (style.value || !style.selectedOptions[0]?.text.includes("標準") || !style.querySelector('option[value="eventSummary"]') || !style.querySelector('option[value="eventTimeline"]')) {
        throw new Error("Missing meeting summary style choices");
      }
      if (audio) await find('.generate button', 'AI で生成');
      else {
        const instructions = '.generate input';
        await type(instructions, '送信しない下書き');
        style.value = 'eventSummary';
        style.dispatchEvent(new Event('change', {bubbles:true}));
        (await find('.generate button', 'AI を設定')).click();
        await find('.settings-pages [data-category="generation"]:not([hidden]) [data-setting="summary.model"]');
        (await find('.settings-dialog button', '閉じる')).click();
        await waitFor(() => !document.querySelector('dialog[open]'));
        const draft = await find(instructions) as HTMLInputElement;
        if (draft.value !== '送信しない下書き' || style.value !== 'eventSummary') throw new Error('Lost generation draft');
        await type(instructions, '');
      }
      if ([...document.querySelectorAll('.editor button')].some(button=>button.textContent==='自分で書く')) throw new Error('Summary offered manual writing');
      const summaryId=await renderer.smokeTrace!({step:'seed-summary',seedSummary:'# 要約'});
      await find(".summary h1","要約");
      if (document.querySelector('.editor textarea')) throw new Error('Summary is editable');
      const legacyKey=`document:${summaryId}:summary`;
      const legacyBody="以前の要約で未保存だった本文";
      const reopenSummary=async()=>{ await tab("メモ"); await find('.dahlia-document'); await tab("要約"); };
      localStorage.setItem(legacyKey,JSON.stringify({base:null,body:legacyBody}));
      await reopenSummary();
      (await find('.summary-draft summary')).click();
      const recovered=await find('.summary-draft textarea[readonly]') as HTMLTextAreaElement;
      if (recovered.value!==legacyBody) throw new Error('Lost legacy summary draft');
      (await find('.summary-draft button','Markdown をコピー')).click();
      await find('.summary-draft [role=status]','コピーしました');
      (await find('.summary-draft button','下書きを破棄')).click();
      (await find('dialog[open][aria-label="下書きを破棄"] button','キャンセル')).click();
      if (!localStorage.getItem(legacyKey)) throw new Error('Cancelling discarded the legacy draft');
      (await find('.summary-draft button','下書きを破棄')).click();
      const replacement=JSON.stringify({base:null,body:'別のウィンドウで更新した下書き'});
      localStorage.setItem(legacyKey,replacement);
      (await find('dialog[open][aria-label="下書きを破棄"] button','下書きを破棄')).click();
      await find('.editor [role=alert]','別の操作で更新されました');
      if (localStorage.getItem(legacyKey)!==replacement) throw new Error('Discard removed a newer legacy draft');
      await reopenSummary();
      (await find('.summary-draft summary')).click();
      (await find('.summary-draft button','下書きを破棄')).click();
      (await find('dialog[open][aria-label="下書きを破棄"] button','下書きを破棄')).click();
      await waitFor(()=>!document.querySelector('.summary-draft'));
      if (localStorage.getItem(legacyKey)!==null) throw new Error('Explicit legacy draft discard failed');
      await find('.summary h1','要約');
      await actions.exerciseSummaryExport(find,waitFor);
      if (audio) {
        await reviewImages(find,type,waitFor);
        await tab("画像");
        await editImages(find,type,waitFor);
        await actions.exerciseImageSearch(find, type, waitFor);
        await actions.exerciseCaptureAnalysis(find,waitFor);
      }
    }
  }
  await actions.exerciseCanvasVersions(find,type,waitFor,tab,audio);
  (await find('.window-navigation button[aria-label="検索"]')).click();
  await type("input#search","要約 動作");
  await find("#search-results mark", "動作");
  const queryField = await find("input#search");
  queryField.dispatchEvent(new KeyboardEvent("keydown", {key:"ArrowDown", bubbles:true}));
  await waitFor(() => !!document.activeElement?.matches("#search-results button.row"));
  document.activeElement?.dispatchEvent(new KeyboardEvent("keydown", {key:"Escape", bubbles:true,cancelable:true}));
  await waitFor(() => document.activeElement === queryField);
  await type("input#search","要約");
  (await find("#search-results button.row","要約")).click();
  await find('.tabs [role="tab"][aria-selected="true"]',"要約");
  await waitFor(()=>!document.querySelector('.search-dialog'));
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find('.library button.row','動作確認');
  await actions.exerciseProjects(find,type,waitFor,tab);
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find('.home');
  await actions.exerciseProjectSearch(find, type, waitFor);
  await actions.exerciseFilters(find, type, waitFor);
  (await find('.library button.row','動作確認')).click();
  await find('input.meeting-title');
  if (document.querySelectorAll('.tabs [role=tab]').length !== 6 || document.querySelector('.tabs [role=tablist]')?.textContent?.includes('チャット')) throw Error('Unexpected meeting tabs');
  await tab('会議情報');
  (await find('.meeting-info button','会議チャット')).click();
  await find('.meeting-chat .chat');
  await actions.exerciseTranscriptPermission(find,type,waitFor,audio);
  if (audio) await actions.exerciseMcpPage(find,waitFor,type);
  await tab('要約');
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'3',ctrlKey:true,cancelable:true}));
  await find(".agent-location","チャット");
  const chatPanel=await find('.agents > .details.chat');
  await find('.workspace-bar .agent-crumb','新しいチャット');
  if (chatPanel.querySelector('.thread-bar') || document.querySelector('.agents > .agent-heading')) throw Error('Duplicate new chat heading');
  const personalPrompt='textarea[aria-label="質問"]:enabled';
  if (!audio) {
    await find('.new-chat b','質問を下書きする');
    const modelButton = await find('.composer-actions .chat-model','モデルを選択');
    const setupButton = await find('.composer-actions .primary','AI を設定');
    const gap = setupButton.getBoundingClientRect().left - modelButton.getBoundingClientRect().right;
    if (gap < 0 || gap > 12 || getComputedStyle(await find(personalPrompt)).resize !== 'none' || document.querySelector('.chat-disclosure')) {
      throw new Error('Expected compact setup actions beside the model picker without a resize grip or draft notice');
    }
    (await find('.new-chat .starter-list button','会議の要点をまとめる')).click();
    await waitFor(()=>document.activeElement instanceof HTMLTextAreaElement && document.activeElement.matches(personalPrompt) && document.activeElement.value.includes('合意したこと'));
    if (document.querySelector('.chat article,dialog[open],.new-chat .starter-list')) throw new Error('Setup example must only prepare an editable draft');
  }
  await type(personalPrompt,"個人の下書き");
  (await find('.window-navigation button[aria-label="戻る"]:enabled')).click();
  await actions.exerciseChatDock(find,waitFor,tab,type);
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'3',ctrlKey:true,cancelable:true}));
  await find(".agent-location","チャット");
  const prompt = await find(personalPrompt) as HTMLTextAreaElement;
  if (!audio) {
    prompt.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', metaKey:true, bubbles:true}));
    await find('.settings-pages [data-category="providers"]:not([hidden]) .ai-identity',"accounts.cloud.databricks.com");
    (await find('.settings-dialog button', '閉じる')).click();
    await waitFor(() => !document.querySelector('dialog[open]'));
    if (document.querySelector('.chat article')) throw new Error('Unexpected chat message');
  }
  if (prompt.value !== "個人の下書き") throw new Error("Draft not recovered");
  await actions.openServices(find,waitFor,audio,true);
  await actions.checkGatewaySettings(find,waitFor,audio,audio);
  if (audio) await actions.checkRemovedService(find,waitFor);
  if (document.querySelector('.chat-options:popover-open')) (await find('.composer-add:enabled')).click();
  if (prompt.value !== "個人の下書き") throw new Error("Service management changed the draft");
  if (!audio) {
    await renderer.smokeTrace!({step:"review fixture",reviewFixture:true});
    const modelButton=await find(".composer .chat-model:enabled","GPT 6 Luna");
    if (modelButton.innerText.includes("cloud.databricks.com")) throw new Error("Model button contains workspace");
    modelButton.click();
    const popup=".chat-model-popup:popover-open";
    const tabs=await find(`${popup} .model-accounts`);
    const list=await find(`${popup} .chat-model-list`);
    const effort=await find(`${popup} .chat-reasoning`);
    if (tabs.innerText.includes("すべて") || tabs.getBoundingClientRect().right>list.getBoundingClientRect().left+1 ||
        list.getBoundingClientRect().bottom>effort.getBoundingClientRect().top+1 ||
        tabs.getBoundingClientRect().bottom>effort.getBoundingClientRect().top+1) throw new Error("Expected effort slider below accounts and models");
    await find(`${popup} .favorite-filter[aria-pressed=true]`);
    await find(`${popup} .model-option[aria-pressed=true]`,"GPT 6 Luna");
    await find(`${popup} .model-star[aria-pressed=false]`);
    if (tabs.textContent?.trim()) throw new Error("Expected icon-only accounts");
    await find(`${popup} .model-option .ai-logo[data-provider="Databricks"]`);
    const subtitle=await find(`${popup} .model-identity small bdi`,"fixture");
    if (subtitle.textContent!=="fixture") throw Error("Expected short workspace name, got "+subtitle.textContent);
    await find(`${popup} .chat-model-list .chat-model-heading`,"お気に入り");
    await find(`${popup} .chat-reasoning input[aria-label="推論強度"][max="4"]`);
    const accountTab=await find(`${popup} .account-option[aria-label="Databricks · fixture.cloud.databricks.com"]`);
    accountTab.focus();
    accountTab.dispatchEvent(new MouseEvent("mouseover",{bubbles:true}));
    await wait(30);
    if (accountTab.dataset.hint!=="fixture" || list.querySelector(".model-source")) throw Error("Account preview replaced favorites heading");
    accountTab.click();
    await find(`${popup} .account-option[aria-pressed=true]`);
    await find(`${popup} .chat-model-list .chat-model-heading`,"Databricks");
    await find(`${popup} .model-source`,"fixture");
    await find(`${popup} .model-option`,"GPT 6 Luna");
    if (list.querySelector(".model-option .ai-logo,.model-identity small")) throw new Error("Account tab repeated its origin");
    await slide(4,"最大");
    await waitFor(()=>modelButton.dataset.max==="true" && !document.querySelector(popup));
    modelButton.click();
    await find(`${popup} .favorite-filter[aria-pressed=true]`);
    await find(`${popup} .chat-reasoning[data-max=true] input[aria-valuetext="最大"]`);
    const maxLabel=await find(`${popup} .chat-reasoning > span`,"最大");
    const maxBadge=await find(".composer .chat-model[data-max=true] span","最大");
    const accent=getComputedStyle(document.documentElement).accentColor;
    if ([maxLabel,maxBadge].some(item=>getComputedStyle(item).color!==accent)) throw Error("Max labels lost theme accent");
    if (matchMedia("(prefers-reduced-motion:no-preference)").matches) {
      const streaks=document.querySelectorAll(`${popup} .reasoning-streaks b`);
      if (new Set(Array.from(streaks,item=>getComputedStyle(item).animationDuration)).size<3) throw new Error("Missing varied Max animation");
    }
    if (document.querySelector(`${popup} .model-default,${popup} .chat-default-action`)) throw new Error("Unexpected chat defaults");
    await slide(2,"中");
    await waitFor(()=>modelButton.dataset.max==="false" && !document.querySelector(popup));
    const trigger='.approval-trigger[data-approval="autoReview"]:enabled';
    const modal='dialog[open][aria-label="AI 審査の設定"]';
    (await find(trigger)).click();
    const gear=await find('.approval-picker:popover-open [data-approval="autoReview"] + button[aria-label="AI 審査の設定"]');
    const bounds=gear.getBoundingClientRect();
    if (!gear.querySelector("svg") || !gear.contains(document.elementFromPoint(bounds.x+bounds.width/2,bounds.y+bounds.height/2))) {
      throw new Error("AI review settings gear is not clickable");
    }
    gear.click();
    (await find(`${modal} .model-field > button:enabled`)).click();
    (await find(`${modal} .model-search[open] .model-results button`,"Review fixture")).click();
    (await find(`${modal} .editor-dialog-actions .primary:enabled`)).click();
    await waitFor(()=>!document.querySelector(modal));
    await find(trigger);
    if (prompt.value!=="個人の下書き") throw new Error("Review settings changed the draft");
  }
  await actions.exercisePlugins(find,type,waitFor,"add");
  if (!audio) await renderer.smokeTrace!({step:"restore after review",reviewFixture:false});
  await type('textarea[aria-label="質問"]',"");
  (await find('.composer-add:enabled')).click();
  (await find('.chat-options:popover-open .reference-trigger:enabled','ミーティングやチャットを参照')).click();
  (await find(".reference-meeting button","要約")).click();
  await find(".reference-review pre","# 要約");
  (await find(".reference-review button","参照に追加")).click();
  (await find(".reference-chips summary","動作確認")).click();
  await find(".chat pre.reference-preview","# 要約");
  (await find('.reference-chips button[aria-description="参照を外す"]')).click();
  await chat(find,type,waitFor,audio,readReply,()=>actions.checkGatewaySettings(find,waitFor,audio),slide);
  await actions.exercisePlugins(find,type,waitFor,"remove");
  if (audio) {
    await calendarChat(find,waitFor);
    await actions.newChat(find,type,waitFor);
    await actions.exerciseChatFiles(find,type,waitFor);
  }
  await agents(find,type,waitFor,audio,packageIntake,actions.memory,actions.exerciseAgentDock,actions.exerciseAgentSidebar,slide);
  await intake(find,type,waitFor,audio,slide);
  await actions.exerciseAgentViews(find,type,waitFor,agentPage);
  (await find('#sidebar-meetings')).click();
  await find('#sidebar-meetings[aria-selected=true]');
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  (await find('.library button.row','動作確認')).click();
  await find('input.meeting-title');
  await settings(find, type, waitFor, audio, translation, actions.recognition,actions.storage,actions.exercisePiLaunch,actions.volume);
  await savedAppearance();
  const outstanding=()=>windows.filter(key=>localStorage.getItem(key)!=='saved');
  await waitFor(()=>!outstanding().length,20_000).catch(reason=>{
    throw new Error(`${reason} (appearance pending: ${outstanding().map(key=>`${key}=${localStorage.getItem(key)}`).join(', ')})`);
  });
  await find('button[aria-label="Search"]');
  await find('button[aria-label="Forward"]');
  await actions.exerciseProjectSearch(find, type, waitFor, true);
  await actions.exerciseFilters(find, type, waitFor, true);
  await tab('Notes');
  const kept = await find('.dahlia-document[aria-label="Notes"]');
  (await find('button[aria-label="Settings"]')).click();
  await type('.settings-dialog input[type="search"]', 'display language');
  const language = await find('.settings-pages section:not([hidden]) select[name=appLanguage]') as HTMLSelectElement;
  if (language.value !== 'en') throw new Error('Display language was not saved');
  language.value = 'ja';
  language.dispatchEvent(new Event('change', {bubbles:true}));
  (await find('.settings-dialog .session button:enabled', '閉じる')).click();
  await waitFor(() => !document.querySelector('dialog[open]'));
  if (!kept.isConnected || kept.getAttribute('aria-label') !== 'メモ') throw new Error('Switching language replaced the editor or left stale labels');
  if (!audio) await actions.exerciseMeetingSelection(find,type,waitFor);
  await tab("メモ");
  const note = await find('.dahlia-document[contenteditable="true"]');
  note.focus();
  await wait(100);
  if (!document.execCommand("insertText",false,"確認完了")) throw new Error("Cannot type in notes: "+document.activeElement?.outerHTML.slice(0,130));
  await find(".dahlia-document p","確認完了");
  await wait(100);
  const editor = (note as HTMLElement & {editor:{commands:{selectAll():boolean}}}).editor;
  if (!editor.commands.selectAll()) throw new Error('Note selection failed');
  (await find('.notes button[aria-label="太字"]')).click();
  await wait(100);
  if (note.querySelector('strong')?.textContent!=="確認完了") throw new Error('Bold failed: '+note.innerHTML);
  await tab("要約");
  (await find('.summary-tools .regenerate:enabled')).click();
  const regenerate = 'dialog[open][aria-label="要約を再生成"]';
  await waitFor(() => !!document.querySelector(`${regenerate} option:checked`)?.textContent?.includes('イベント時系列'));
  const regenerateDialog=await find(regenerate);
  const instructions=await find(`${regenerate} textarea`);
  instructions.addEventListener('keydown',event=>event.preventDefault(),{once:true});
  instructions.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',metaKey:true,bubbles:true,cancelable:true}));
  await wait(100);
  if (!regenerateDialog.isConnected) throw new Error('Consumed Command-Enter submitted the dialog');
  (await find(`${regenerate} button`, 'キャンセル')).click();
  await waitFor(() => !document.querySelector(regenerate));
  if (!document.activeElement?.matches('.summary-tools .regenerate') || document.querySelector('.tabs [role=tabpanel][tabindex]')) {
    throw new Error(`Focus left the controls: ${document.activeElement?.tagName}.${document.activeElement?.className}`);
  }
  await tab("メモ");
  await find('.dahlia-document strong', '確認完了');
  if (audio) {
    await tab('文字起こし');
    (await find('.meeting-header #action','録音を開始')).click();
    await find('#action.stop','停止');
    const deadline=Date.now()+(translation ? 30_000 : 15_000);
    const expected=translation ? /\b(hello|hi|monday|today|recording)\b/i : /こんにちは/;
    while (!expected.test(await renderer.smokeTrace!({step:'live captions',readCaptions:true}))) {
      if (Date.now()>deadline) throw Error('Missing synthetic captions');
      await wait(100);
    }
    if (document.querySelector('.live-captions')) throw Error('Duplicate captions in meeting');
    await actions.speech(find,waitFor);
    await find('.window-errors [role=alert]', 'キャンバスの更新');
    window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
    await find('aside .recording-dock #action.stop', '停止');
    await find('.dock-controls select[name=liveMicrophone]:enabled');
    await find('.dock-controls input[name=liveSystem]');
    await find('.dock-controls select[name=liveCaptions]:enabled');
    await find('.dock-controls input[name=liveCaptionEnabled]:checked');
    await find('.dock-controls input[name=liveCanvas]');
    if (document.querySelector('main .input-levels,main .caption-controls')) throw Error('Duplicate recording controls');
    (await find('.dock-expand[aria-expanded=true]')).click();
    await waitFor(()=>!document.querySelector('.dock-controls'));
    await find('.recording-dock .input-levels [role=meter]');
    await find('.recording-dock #action.stop:enabled');
    (await find('.dock-expand[aria-expanded=false]')).click();
    await find('.dock-controls .capture-target');
    if (document.querySelector('.window-errors')) throw new Error('Background recording error visible on Home');
    (await find('button.new')).click();
    await tab('画像');
    await find('.tabs .empty b','スクリーンショット');
    if (document.querySelector('.tabs .empty kbd')) throw new Error('Wrong capture target suggested');
    await tab('文字起こし');
    await find('.tabs .empty b','文字起こし');
    if (document.querySelector('.tabs .empty kbd')) throw new Error('Stop shortcut presented as record');
    (await find('.meeting-header .record-elsewhere','別のミーティングで録音中')).click();
    await find('.meeting-header .record.stop:enabled','録音を停止');
    await find('.recording-dock #action.stop', '停止');
    await find('.window-errors [role=alert]', 'キャンバスの更新');
    (await find('.window-errors [role=alert]', 'キャンバスの更新')).querySelector('button')!.click();
    await waitFor(() => !document.querySelector('.window-errors'));
    await find('.recording-dock #action.stop', '停止');
    await capture(find,waitFor);
    await wait(7000);
    (await find('.meeting-header .record.stop','録音を停止')).click();
    await find('.active-job button','1分間進まなかった');
    (await find('.active-job button','通知を閉じる')).click();
    await waitFor(()=>!document.querySelector('.active-job [class=return]'));
    await find('.notice','保存済みの版');
    window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
    const pending = 'section[aria-label="未処理の録音"]';
    (await find(pending+' button.row','動作確認')).click();
    await find('.session button','再試行');
    window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
    (await find(pending+' button','再試行')).click();
    await waitFor(()=>!document.querySelector(pending));
    (await find('.library button.row','動作確認')).click();
    await find('select[aria-label="文字起こしの版"] option','ライブ初版');
    await find('.session button:enabled','再文字起こし');
    await find('.line p','こんにちは');
    if (document.querySelector('.line > button')) throw new Error('Transcript timestamps must not play audio');
    const retryAction=await find('.transcript-actions button','再文字起こし');
    actions.checkTranscriptReading(retryAction.closest<HTMLElement>('[role=tabpanel]')!);
    retryAction.focus();
    retryAction.click();
    const retryDialog = await find('dialog.transcribe-dialog[open]');
    const retryLanguage = await find('dialog.transcribe-dialog select[name=locale]') as HTMLSelectElement;
    if (retryLanguage.value !== '') throw new Error('Unexpected retry language default');
    await find('dialog.transcribe-dialog select option[value=auto]');
    retryLanguage.value = 'auto';
    const cancelRetry=await find('dialog.transcribe-dialog button','キャンセル');
    cancelRetry.focus();
    cancelRetry.click();
    await waitFor(()=>!retryDialog.isConnected);
    if (document.activeElement!==retryAction) throw new Error('Cancel did not restore retry action focus');
    (await find('.transcript-actions button','再文字起こし')).click();
    const reopenedLanguage = await find('dialog.transcribe-dialog select[name=locale]') as HTMLSelectElement;
    if (reopenedLanguage.value !== '') throw new Error('Cancelled retry options leaked into the next dialog');
    (await find('dialog.transcribe-dialog button','キャンセル')).click();
    await waitFor(()=>!reopenedLanguage.isConnected);
    await tab('要約');
    (await find('.summary-output > button:enabled','書き出し')).click();
    (await find('.summary-menu:popover-open button','Google ドキュメントに書き出す')).click();
    (await find('.editor button','外部 MCP を選択')).click();
    const drive=await find('.editor fieldset option','system.ai.google_drive') as HTMLOptionElement;
    const service=drive.closest('select');
    if (!service || service.options.length!==2 || service.value!=='-1') throw new Error("Unexpected Docs destination");
    service.value=drive.value;
    service.dispatchEvent(new Event('change',{bubbles:true}));
    (await find('.editor details summary','文字起こしを確認')).click();
    const preview=await find('.editor details[open] .reference-preview','こんにちは');
    (await find('.editor .service-manage:enabled')).click();
    await actions.checkGatewaySettings(find,waitFor,true);
    if (!service.isConnected || service.value!==drive.value) throw new Error('Lost Docs export selection');
    if (preview!==await find('.editor details[open] .reference-preview','こんにちは')) throw new Error('Lost Docs preview');
    (await find('.editor button:enabled','新しいチャットで依頼')).click();
    const original=await find('.tool-review pre','こんにちは');
    await find('.external-review dd','write_note');
    await find('.external-review dd','system.ai.google_drive');
    await find('.external-review dd','fixture.cloud.databricks.com');
    (await find('.tool-review .review-size')).click();
    const expanded=await find('.review-expanded[open] .review-content','こんにちは');
    const accept=await find('.review-expanded button','今回のみ許可');
    if (document.querySelectorAll('.tool-review').length!==1 || expanded.scrollWidth>expanded.clientWidth+1 ||
      expanded.clientHeight<50 || accept.getBoundingClientRect().bottom>innerHeight || !expanded.innerText.includes(original.textContent!)) {
      throw new Error('Expanded review is not fully readable');
    }
    (await find('.review-expanded .review-size')).click();
    await waitFor(()=>!document.querySelector('.review-expanded') && !!document.activeElement?.matches('.review-size'));
    (await find('.tool-review button','今回のみ許可')).click();
    await find('.chat article','模擬共有完了');
    await tab('メモ');
    await calendar(find,waitFor,tab);
    await renderer.smokeTrace!({step:'recover inputs',recoverInputs:true});
    await inputRecovery(find,waitFor,type,tab,liveCaptions,bilingual);
  }
  await actions.exerciseMeetingLabels(find,type,waitFor,tab);
  await actions.exerciseTagSearch(find,type,waitFor,tab);
  await recovery(find,waitFor,"home");
  (await find('.window-navigation button[aria-label="検索"]')).click();
  await type("input#search","確認完了");
  (await find("#search-results .meeting-row button.row:has(.match-preview mark)","動作確認")).click();
  await find("input.meeting-title");
  await waitFor(()=>!document.querySelector('.search-dialog'));
  await tab('メモ');
  const reopened = await find('.dahlia-document[contenteditable="true"]');
  await find('.dahlia-document strong', '確認完了');
  reopened.focus();
  window.getSelection()!.collapse(reopened.querySelector('strong')!.firstChild,4);
  await wait(100);
  if (!document.execCommand("insertText",false," smoke-done ")) throw new Error('Could not edit reopened notes');
  await find('.dahlia-document', 'smoke-done');
}

const [source] = new Bun.Glob("build/dev-macos-*/*.app").scanSync({onlyFiles:false});
if (!source) throw new Error("Run bun run build first");
const solidChat=process.argv.includes("--solid-chat");
const bilingual=process.argv.includes("--caption-languages");
const translation=process.argv.includes("--caption-translation");
const legacy=process.argv.includes("--legacy") || bilingual || translation;
const watch=process.argv.includes("--watch");
const roundtrip=process.argv.includes("--roundtrip");
if (roundtrip && (watch || legacy || solidChat || process.argv.includes("--audio"))) throw Error("Run --roundtrip separately");
if (watch && (legacy || solidChat || process.argv.includes("--audio"))) throw Error("Run --watch separately");
if (Number(solidChat)+Number(legacy)+Number(process.argv.includes("--solid-main"))>1) throw Error("Run one smoke scenario at a time");
const solidMain=!legacy && !solidChat;
const synthetic=translation || bilingual || process.argv.includes("--audio");
if (solidChat && synthetic) throw Error("Run the chat and audio scenarios separately");
const solidAudio=solidMain && synthetic;
const missingSpeechModel=process.argv.includes("--missing-speech-model");
if (missingSpeechModel && !solidAudio) throw Error("Use --missing-speech-model with --audio");
const audio=legacy && synthetic;
const previousApp=process.env.DAHLIA_PREVIOUS_APP;
if ((legacy || roundtrip) && !previousApp) throw Error("Set DAHLIA_PREVIOUS_APP to a pre-migration development .app");
const home = await realpath(await mkdtemp(join(tmpdir(),"dahlia-smoke-")));
await Bun.write(join(home,"Documents/notes.md"), fileExample.original);
await Bun.write(join(home,"Documents/readonly.md"), "read only");
await chmod(join(home,"Documents/readonly.md"), 0o400);
const dictionaryCsv = "ダリア会議,カスタム名詞,ダリアカイギ\n録音検証,カスタム名詞,ロクオンケンショウ\n";
await Bun.write(join(home,"dictionary.csv"),dictionaryCsv);
const app = join(home,"Dahlia Smoke.app");
await cp(resolve(source),app,{recursive:true});
// WKWebView storage can outlive HOME and collide with another running development build.
await $`plutil -replace CFBundleIdentifier -string ${"local.dahlia.smoke."+crypto.randomUUID()} ${join(app,"Contents/Info.plist")}`;
// The synthetic native recorder timestamps the last accepted audio in wall time.
const clockOffset = solidAudio ? 0 : smokeClockOffset(Date.now());
const timeoutMs = !legacy ? 90000 : audio ? 600_000 : 420_000;
const fixture = join(home,'mic.caf');
if (synthetic) {
  const build = Bun.spawn([process.execPath, 'run', 'build:fixture'], {stdout:'inherit', stderr:'inherit'});
  if (await build.exited !== 0) throw new Error('Could not build synthetic-only helper');
  const helper = join(app,'Contents/MacOS',basename(nativeHelper));
  await cp(fixtureHelper,helper);
  const check = Bun.spawnSync([helper,'fixture-check']);
  if (check.exitCode!==0 || check.stdout.toString().trim()!=='synthetic-only') throw new Error('Refusing to capture real audio');
  const speech = Bun.spawnSync(['/usr/bin/say','-v','Kyoko','-o',fixture,'こんにちは。今日は月曜日です。録音と文字起こしのテストをしています。']);
  if (speech.exitCode!==0 || !(await Bun.file(fixture).size)) throw new Error('Missing Kyoko fixture');
}
const resources = join(app,"Contents/Resources/app");
const views=join(resources,"views/main");
const main = Bun.file(join(resources,"bun/index.js"));
let previousIndex="",previousBundle="";
if (legacy || roundtrip) {
  // Keep the previous view and its RPC handlers together. Only instrument the temporary copy.
  const previous=join(previousApp!,"Contents/Resources/app");
  const previousViews=join(previous,"views/main");
  previousBundle=await Bun.file(join(previous,"bun/index.js")).text();
  previousIndex=await Bun.file(join(previousViews,"index.html")).text();
  if (legacy) await cp(previousViews,views,{recursive:true});
  else {
    await cp(join(previousViews,"assets"),join(views,"assets"),{recursive:true});
    await instrumentView(resources,previousIndex,false);
  }
} else if (watch) {
  await (await import("vite")).build({mode:"watch",logLevel:"error",build:{outDir:views}});
}
await instrumentView(resources,await Bun.file(join(views,"index.html")).text(),!legacy);
const actions=Object.entries(steps).map(([name,step])=>`${name}:${step.toString()}`).join(',');
function exercisePage(html:string) {
  return html.replace("<head>",`<head><script>(${installSmokeClock.toString()})(${clockOffset});</script>`).replace("</body>",()=>`<script>(${exercise.toString()})(${synthetic},${timeoutMs},${bilingual},${translation},{${actions}},${solidChat},${solidMain},${missingSpeechModel}).catch(async reason=>{
    localStorage.setItem('smoke-window-error',String(reason));
    await window.smokeTrace?.({failure: String(reason)});
  })</script></body>`);
}
for (const page of ["index.html","canvas.html","agent.html","chat.html"]) {
  const html = Bun.file(join(views,page));
  await Bun.write(html,exercisePage(await html.text()));
}
function instrumentBundle(bundle:string) {
  const smokeMain = `(${installSmokeClock.toString()})(${clockOffset});\n`+instrumentSmoke(bundle,home,!legacy)+`
import { writeFileSync as writeSmokeFile, copyFileSync as copySmokeFile } from 'node:fs';
const smokeWrite = (name,data)=>writeSmokeFile(${JSON.stringify(home)}+'/'+name,data);
${speechFixture(home)}
const smokeCopies=[];
const smokeAgentLinks=[];
function smokeCopyAgentLink(href) {
  smokeAgentLinks.push(href);
  smokeWrite('agent-links',JSON.stringify(smokeAgentLinks));
}
let rejectCode=true;
function smokeCopyChat(text) {
  if (text===${JSON.stringify(reviewCode)} && rejectCode) {
    rejectCode=false;
    throw new Error('Fixture clipboard unavailable');
  }
  smokeCopies.push(text);
  smokeWrite('chat-copies',JSON.stringify(smokeCopies));
}
let signalAgent;
function seedRecordingSignals() {
  const agent=store.assistant.agents().find(row=>row.name==='記録係').id;
  const destination=store.assistant.turns.open(agent);
  const attempt=crypto.randomUUID();
  store.assistant.turns.beginWork(destination,attempt,Date.now());
  store.assistant.work.startOperation({thread:destination.thread,attempt},'inbox_read')('declined');
  store.assistant.turns.endWork(destination,attempt,'failed');
  const subscribe=trigger=>store.tasks.schedule({agent,trigger,minutes:0,prompt:'録音の範囲を確認'});
  const schedules=[subscribe('meetingStarted')];
  const id=crypto.randomUUID(),now=Date.now();
  store.materialize({id,title:'合図のテスト会議',created:now-30000,note:''});
  function capture(end) {
    const {recording,directory}=store.beginRecording(id,undefined,'mic');
    copySmokeFile(${JSON.stringify(fixture)},directory+'/mic.caf');
    writeSmokeFile(directory+'/mic.start','0');
    store.recordings.started(recording,end-12000);
    store.recordings.stopped(recording,end);
    if (store.recordings.finish(recording,'finished',{autoTranscribe:true}).status!=='finished') throw new Error('Signal fixture failed');
    return recording;
  }
  store.recordings.saveTranscript(capture(now-18000),[]);
  const previous=store.tasks.assign({agent,prompt:'前回の議題'},now-30000);
  store.tasks.signals.attach(agent,previous,store.tasks.signals.list(agent,0,1));
  store.tasks.finish(store.tasks.claim(),{body:'議題を整理しました'});
  store.tasks.changeTask({agent,id:previous,action:'seen'});
  schedules.push(subscribe('meetingAfterTranscript'));
  const recording=capture(now);
  if (store.tasks.signals.list(agent,0,20).some(event=>event.kind==='meeting.ended')) throw new Error('Premature notification');
  store.recordings.saveTranscript(recording,[{source:'mic',startMs:0,endMs:12000,text:'非共有の合成発話'}]);
  for (const schedule of schedules) store.tasks.changeSchedule({agent,id:schedule,action:'delete'});
  signalAgent=agent;
}
const markRead=store.assistant.markChatRead.bind(store.assistant);
const receiptAttempts=new Set();
store.assistant.markChatRead=input=>{
  if (!receiptAttempts.has(input.attempt)) {
    receiptAttempts.add(input.attempt);
    throw new Error('smoke-receipt-interruption');
  }
  return markRead(input);
};
smokeWrite('marker','entry');
smokeWrite('pid',String(process.pid));
const smokeStart = Date.now() + 600000;
function smokeCalendars() {
  return [{id:'work',title:'仕事',account:'Fixture',primary:true,writable:true},
    {id:'personal',title:'仕事',account:'Personal',writable:false},
    ...store.preferences.read().calendar ? [] : [{id:'team',title:'チーム',account:'Fixture'}]];
}
const smokeEvent = {event:'test', series:'', provider:'mac', calendarID:'work', start:smokeStart, end:smokeStart+3600000, title:'製品定例',
  ...(${solidMain} ? {participation:'invitee',response:'accepted',canRespond:true} : {}),
  calendarPage:'ical://ekevent/work:fixture?method=show&options=more',
  attendees:Array.from({length:22},(_,index)=>({email:'guest'+index+'@example.org',displayName:index===5?'佐藤':'Guest '+index})),
  participants:'佐藤、田中', location:'会議室 1', rooms:['会議室 1','別館 2','別館 2'], description:'確認する項目 <img src="fake">', url:'https://meet.google.com/test'};
function smokeWriter() {
  return {
    calendars:async()=>smokeCalendars(),
    prepare:async request=>{
      if (request.calendarID!=='work' || request.event!=='test' || request.eventStart!==smokeStart) throw new Error('Wrong calendar target');
      return {calendar:smokeCalendars()[0],current:{...smokeEvent,series:'weekly'},revision:'smoke',invitation:request.action==='respond' && smokeEvent.canRespond ? 'allowed' : undefined};
    },
    commit:async(request,revision,signal,validate)=>{
      signal.throwIfAborted();
      validate();
      if (${solidMain} && revision==='smoke' && request.action==='respond' && request.response==='tentative' && smokeEvent.response==='accepted') {
        smokeEvent.response=request.response;
        smokeWrite('calendar-reply',request.response);
        return;
      }
      if (revision!=='smoke' || request.action!=='update' || request.fields.location!=='会議室 2' || request.fields.description!=='' ||
          smokeEvent.location!=='会議室 1') throw new Error('Unexpected calendar change');
      Object.assign(smokeEvent,JSON.parse(JSON.stringify(request.fields)));
      smokeWrite('calendar-change',smokeEvent.location);
    },
  };
}
let smokeCalendarQuery=0;
calendar.read = async range => {
  const ids=store.preferences.read().calendarSelection.mac;
  const entries=[smokeEvent, {...smokeEvent, canRespond:false, event:'day', title:'チーム休暇', allDay:true, participants:smokeEvent.attendees.map(person=>person.email).join('、'), url:''},
    {...smokeEvent,canRespond:false,event:'tomorrow',title:'翌日の予定',start:smokeStart+86400000,end:smokeStart+90000000},
    {...smokeEvent, event:'no', title:'辞退した予定', response:'declined'}];
  if (ids) entries.push({...smokeEvent,event:'personal',calendarID:'personal',title:'非表示の予定'});
  return {entries:entries.filter(item=>!ids || ids.includes(item.calendarID)),macCalendars:smokeCalendars().filter(item=>!ids || ids.includes(item.id)),
    missing:ids?.includes('team') || (range && !smokeCalendarQuery++) ? ['mac'] : []};
};
calendar.open = (url, applications) => {
  if (url === smokeEvent.calendarPage && !applications.length) { smokeWrite('event-page','mock'); return true; }
  if (url !== smokeEvent.url || applications.join() !== 'test.meet,test.browser') return false;
  smokeWrite('joined', 'mock');
  return true;
};
const saveSmokePreferences = store.preferences.save.bind(store.preferences);
store.preferences.save = (input,...options) => {
  saveSmokePreferences(input,...options);
  smokeWrite('marker', 'settings: ' + input.appLanguage + ', calendar: ' + input.calendar);
};
let solidScreenshot;
media.screenshot = async () => {
  if (!${solidAudio} || !solidScreenshot) throw new Error('smoke-capture');
  return {image:solidScreenshot,created:Date.now()};
};
let smokeVolume = 0.64;
let volumeWrites = 0;
media.microphones = async () => [
  {id:'fixture',name:'Mock microphone',isDefault:true,builtInVolume:{value:smokeVolume,adjustable:true}},
  {id:'external',name:'External microphone'},
  {id:'fixed',name:'Fixed level',builtInVolume:{adjustable:false}},
];
media.setInputVolume = async ({id,useDefault,expected,value}) => {
  if (id!=='fixture' || !useDefault || expected!==smokeVolume || value!==0.73) throw new Error('Unexpected volume request');
  if (++volumeWrites===1) {
    smokeVolume = 0.56;
    throw new Error('Simulated volume change');
  }
  smokeVolume = value;
  smokeWrite('input-volume',JSON.stringify({volumeWrites,smokeVolume}));
};
let captureAttempts = 0;
media.captureWindows = async () => [{id: 42, pid: 120, name: 'Mock meeting'}];
media.watch = async (_settings,target,signal) => {
  if (target?.id !== 42 || target?.pid !== 120) throw new Error('Not the mock window');
  if (++captureAttempts === 1) throw new Error('Simulated target unavailable');
  await new Promise(resolve => signal.addEventListener('abort',resolve,{once:true}));
  smokeWrite('capture-stopped',String(captureAttempts));
};
const saveSmokeEdit = store.edit.bind(store);
let smokeSaveFailure = 0;
let summaryMeeting;
const summaryGates={writing:Promise.withResolvers()};
let restoreBatchFixture;
let restoreReviewFixture;
function toggleReviewFixture(enabled) {
  if (!enabled) return restoreReviewFixture();
  const settings=store.preferences.read(),models=smokeProvider.models,listModels=smokeProvider.listModels;
  const choice={provider:'fixture',model:'review-test',name:'Review fixture'};
  const chat={provider:'Pi',model:'unity-fixture',service:'system.ai.gpt-6-luna',workspace:'fixture.cloud.databricks.com',
    name:'gpt-6-luna',levels:['low','medium','high','max']};
  smokeProvider.models=async()=>[choice,chat];
  smokeProvider.listModels=async()=>({models:[choice,chat],keyProviders:[]});
  store.preferences.save({...settings,provider:chat.provider,model:chat.model,chatThinking:'medium'});
  smokeChanged({kind:'preferences'});
  restoreReviewFixture=()=>{
    if (store.preferences.read().reviewModel!==choice.model) throw new Error('Review setting not persisted');
    for (const thread of store.assistant.modelDrafts({id:'',scope:'personal'})) {
      const address={id:'',scope:'personal',thread};
      if (store.assistant.draftModel(address)?.model===chat.model)
        drafts.requests.changeChatDraft({...address,change:{action:'model',choice:null}});
    }
    Object.assign(smokeProvider,{models,listModels});
    store.preferences.save(settings);
    smokeChanged({kind:'preferences'});
  };
}
function toggleBatchFixture(enabled) {
  if (${audio}) throw new Error('Unexpected batch fixture');
  if (!enabled) return restoreBatchFixture();
  const settings=store.preferences.read();
  const {models,complete,listModels}=smokeProvider;
  let calls=0;
  smokeProvider.models=async()=>[{provider:'fixture',model:'batch'}];
  smokeProvider.listModels=async()=>({models:await smokeProvider.models(),keyProviders:[]});
  smokeProvider.complete=async(input,signal)=>{
    if (input.model!=='batch' || !input.background || input.images || input.tools) throw new Error('Unexpected batch request');
    if (++calls===1) throw new Error('Batch fixture unavailable');
    if (!signal.aborted) await new Promise(resolve=>signal.addEventListener('abort',resolve,{once:true}));
    return '# Late batch result';
  };
  store.preferences.save({...settings,summaryProvider:'fixture',summaryModel:'batch'});
  smokeChanged({kind:'preferences'});
  restoreBatchFixture=()=>{
    if (calls!==2) throw new Error('Batch request count: '+calls);
    Object.assign(smokeProvider,{models,complete,listModels});
    store.preferences.save(settings);
    smokeChanged({kind:'preferences'});
  };
}
function seedSummaryDocument(body) {
  if (!summaryMeeting) throw new Error('Missing synthetic meeting');
  store.documents.save({id:summaryMeeting,kind:'summary',base:null,body});
  smokeChanged({kind:'content',id:summaryMeeting});
  return summaryMeeting;
}
function seedReferenceMeeting(image) {
  const id=crypto.randomUUID();
  store.materialize({id,title:'画像資料照合',created:1000,note:''});
  const {recording}=store.beginRecording(id);
  store.recordings.saveTranscript(recording,[{source:'mic',startMs:1000,endMs:2000,text:'テスト用の発話'}]);
  store.recordings.finish(recording,'finished');
  const blocks=[1,2].map(created=>({id:crypto.randomUUID(),type:'image',content:{text:'資料'},
    screenshot_id:store.addShot(id,Buffer.from(image,'base64'),created)}));
  blocks.push({id:crypto.randomUUID(),type:'code',language:'mermaid',content:{text:'flowchart LR\\nA[企画] --> B[承認]'}});
  blocks.push({id:crypto.randomUUID(),type:'code',language:'mermaid',content:{text:'flowchart TD\\nA[未完了'}});
  blocks.push({id:crypto.randomUUID(),type:'paragraph',content:{text:'[資料リンク](https://example.invalid/guide)'}});
  store.documents.save({id,kind:'summary',base:null,body:'![][pic]\\n\\n[pic]: dahlia://images/'+blocks[1].screenshot_id});
  const read=store.summaryDocuments.read(id);
  store.summaryDocuments.correct(id,read.summary_version,{...read.structured_summary,
    sections:[{id:crypto.randomUUID(),heading:'議論',blocks}]});
  store.documents.annotate({id,shot:blocks[0].screenshot_id,caption:'非表示',hidden:true});
  smokeChanged({kind:'meeting',id});
}
function reviseReferenceSummary(body) {
  const {id}=store.library.search({query:'画像資料照合'}).items[0];
  store.documents.save({id,kind:'summary',base:store.documents.current({id,kind:'summary'}),body});
  smokeChanged({kind:'content',id});
}
function updateReferenceLabels() {
  const {id}=store.library.search({query:'画像資料照合'}).items[0];
  store.edit({id,title:'資料の確認',note:'',only:'title'});
  store.library.organize({id,labels:{description:'更新済み',tags:[],expected:null}});
  smokeChanged({kind:'meeting',id});
}
function seedSummaryImages(images) {
  if (!summaryMeeting || !${audio}) throw new Error('Missing synthetic meeting');
  images.forEach((image,index)=>store.addShot(summaryMeeting,Buffer.from(image,'base64'),1000*(index+1)));
  store.preferences.save({...store.preferences.read(),imageProvider:'test',imageModel:'test'});
}
function seedCaptureAnalysis() {
  const settings=store.preferences.read();
  if (!${audio} || !summaryMeeting || settings.analyzeCaptures || settings.imageProvider!=='test' || settings.imageModel!=='test' ||
      !smokeProvider.connectionId || store.shots(summaryMeeting).length!==2) throw new Error('Missing synthetic capture fixture');
  const jpeg=store.imageBytes(summaryMeeting,store.shots(summaryMeeting)[0].id);
  store.saveCapture(summaryMeeting,{image:jpeg,created:Date.now()},smokeProvider.connectionId);
  smokeChanged({kind:'content',id:summaryMeeting});
}
store.edit = (edit, draft) => {
  smokeWrite('marker', 'editing: ' + edit.note.length);
  if (smokeSaveFailure && edit.title==='保存の再試行') throw new Error('smoke-save-' + Math.min(smokeSaveFailure,2));
  if (smokeSaveFailure && edit.title==='一時保存を再試行') throw new Error('smoke-save-3');
  const result=saveSmokeEdit(edit, draft);
  if (edit.title==='動作確認') summaryMeeting=edit.id;
  return result;
};
if (${missingSpeechModel}) {
  const transcribe=media.transcribe.bind(media);
  let first;
  media.transcribe=async (directory,signal,...settings)=>{
    const audio=await Promise.all(["mic","mic-1","system","system-1"].map(async name=>{
      const bytes=await Bun.file(directory+"/"+name+".caf").arrayBuffer();
      if (bytes.byteLength<1000) throw Error("Missing "+name);
      return Bun.hash(bytes).toString();
    }));
    const input=JSON.stringify([directory,audio,...settings.slice(0,3)]);
    if (!first) {
      first=input;
      throw Error("認識モデルをダウンロードできませんでした。");
    }
    if (first!==input) throw Error("Recording or recognition settings changed before retry");
    smokeWrite("retried-speech","matched");
    media.transcribe=transcribe;
    return transcribe(directory,signal,...settings);
  };
}
if (${solidMain}) {
  Object.assign(smokeProvider.volumes,(${storageFixture.toString()})('fixture.cloud.databricks.com',smokeWrite));
  // Only the first launch exercises the synthetic image provider.
  if (!require("node:fs").existsSync(${JSON.stringify(join(home,"solid-main-done"))}))
    store.preferences.save({...store.preferences.read(),summaryImages:true});
  smokeProvider.models=async()=>[{provider:'fixture',model:'offline-summary',levels:['low','high'],vision:true},
    {provider:'fixture',model:'offline-intake',levels:['low','high']}];
  smokeProvider.gateways=async()=>[];
  smokeProvider.signedIn=async()=>[];
  smokeProvider.listModels=async()=>({models:await smokeProvider.models(),keyProviders:[{provider:'fixture',saved:true}]});
  smokeProvider.complete=async(input,signal)=>{
    if (input.provider!=='fixture' || input.model!=='offline-summary' || input.images || input.tools || input.external)
      throw new Error('Unexpected summary model or image upload');
    const {request,context}=JSON.parse(input.prompt);
    if (context.screenshotDescriptions?.length || !input.prompt.includes("機材の手配") || input.prompt.includes("訪問先の画像"))
      throw new Error('Unexpected summary context');
    if (request==='取り消す') {
      if (!signal.aborted) await new Promise(resolve=>signal.addEventListener('abort',resolve,{once:true}));
      return '# 中止した版';
    }
    if (request==='決定を抽出') return '# 訪問時の決定\\n機材を手配します。';
    if (request==='追加の検討') return '# 修正した決定\\n日程を調整します。';
    throw new Error('Unexpected summary instruction');
  };
}
if (${solidChat}) {
  smokeProvider.gateways=async()=>[{host:'fixture.cloud.databricks.com',services:['system.ai.google_drive']}];
  smokeProvider.models=async()=>[{provider:'fixture',model:'offline-review',defaultVisible:true},{provider:'fixture',model:'offline-chat',defaultVisible:true}];
}
if (${audio}) {
  const beginCanvas = liveCanvas.begin.bind(liveCanvas);
  liveCanvas.enable = () => { throw new Error('simulated Canvas startup failure'); };
  liveCanvas.begin = job => beginCanvas(job, true);
  store.preferences.save({...store.preferences.read(),source:'mic',live:true,subtitleLocale:'auto',autoTranscribe:true,screenshotInterval:0,taskProvider:'test',taskModel:'test',provider:'test',model:'test'});
  const retryTranscription = media.transcribe.bind(media);
  media.transcribe = async () => {
    media.transcribe = retryTranscription;
    throw new SpeechStalled('simulated stall');
  };
  const fixtureHost='fixture.cloud.databricks.com';
  Object.assign(smokeProvider.volumes,(${storageFixture.toString()})(fixtureHost,smokeWrite));
  const offered=['system.ai.google_calendar','system.ai.google_drive'];
  let enabledServices=[...offered];
  smokeProvider.gateways=async()=>[{host:fixtureHost,services:enabledServices},...smokeProvider.unity.accounts().map(host=>({host,managed:true,services:[]}))];
  smokeProvider.gatewayLogin=async(host,service)=>{
    if (host!==fixtureHost || service) throw new Error('Unexpected gateway sign-in');
  };
  smokeProvider.gatewayLogout=async()=>{ throw new Error('Unexpected gateway removal'); };
  smokeProvider.gatewayServices=async({host,services})=>{
    if (host!==fixtureHost || services.some(name=>!offered.includes(name))) throw new Error('Unexpected service change');
    enabledServices=[...services];
    smokeProvider.accountChanged();
  };
  smokeProvider.gatewayRefresh=async host=>{
    if (host!==fixtureHost) throw new Error('Unexpected service refresh');
    smokeProvider.accountChanged();
    return offered.map(name=>({name,signInState:'signedIn'}));
  };
  let triageChecks=0;
  smokeProvider.supportsTriage=async host=>host==='fixture.cloud.databricks.com' && ++triageChecks===2;
  smokeProvider.intakeConnections=async()=>['slack','gmail'].map(service=>({host:'fixture.cloud.databricks.com',service:'system.ai.'+service,registration:'fixture-'+service,server:service}));
  let chatAttempts=0;
  smokeProvider.signedIn=async()=>[];
  let keySaved=false;
  let savedReads=0;
  smokeProvider.listModels=async()=>{
    if (keySaved && ++savedReads===2) throw new Error('fixture refresh failed');
    return {models:await smokeProvider.models(),keyProviders:[{provider:'test',saved:true},{provider:'fixture',saved:true},{provider:'key-fixture',saved:keySaved}]};
  };
  smokeProvider.credential=async(provider,key)=>{
    if (provider!=='key-fixture' || key!==null && key!=='test-value') throw new Error('Unexpected credential change');
    savedReads=0;
    keySaved=key!==null;
    smokeProvider.accountChanged();
  };
  smokeProvider.models=async()=>[{provider:'test',model:'test',vision:true},{provider:'fixture',model:'reasoning',name:'Claude Opus 5.5',levels:['low','high']},
    {provider:'test',model:'worker',levels:['low','medium']},...(keySaved ? [{provider:'key-fixture',model:'key-model'}] : [])];
  const saveQuestion=store.assistant.acceptQuestion.bind(store.assistant);
  store.assistant.acceptQuestion=(input,options)=>{
    if (input.prompt==='未保存で失敗') throw new Error('smoke-not-accepted');
    return saveQuestion(input,options);
  };
  const packingReady=Promise.withResolvers();
  const packingCancelled=Promise.withResolvers();
  let packing;
  const cancelFollowUp=store.tasks.followUps.cancel.bind(store.tasks.followUps);
  store.tasks.followUps.cancel=(agent,id,runId)=>{
    cancelFollowUp(agent,id,runId);
    if (packing?.task_id===id && packing.queued===runId) packingCancelled.resolve();
  };
  smokeProvider.complete=async({external,prompt,system,tools,provider,model,thinking,images,image,background,beforeSend},signal,delta,register)=>{
    if (prompt.startsWith('Transcribe visible text') || prompt.startsWith('1: ')) throw new Error('Unexpected screenshot upload');
    if (system.includes('Dahlia restarted')) {
      if (JSON.parse(prompt).request!=='整理の練習 01' || provider!=='test' || model!=='test' || tools || external || images) throw new Error('Unexpected continuation');
      return '再起動しても元の質問は一つです';
    }
    if (external?.intake) {
      if (external.intake.registration!=='fixture-gmail' || !prompt.includes('sender domain is example.org') ||
        provider!=='fixture' || model!=='reasoning' || thinking!=='high' || images || !await external.review('list_messages',{})) throw new Error('Unexpected source or model');
      external.intake.observe('list_messages',{failed:false,input:{},result:{structuredContent:{items:[{id:'abc123',threadId:'topic',sender:'alex@example.org'}]}}});
      const result=await tools.execute('event_record',{items:[{key:'abc123',note:'日程案への返信が必要です',sender:'alex@example.org'}]});
      return JSON.parse(result).added+'件の提案を記録しました';
    }
    const {context,request,task_id,excerpt,truncated,name,role,pending,origin,message}=JSON.parse(prompt);
    if (request==='外部ページの確認を試す') {
      if (!external?.interactiveMcp || !external.page || tools || external.service!=='system.ai.google_drive') throw new Error('Unexpected interactive permissions');
      const url='https://login.example/allow?step='+'x'.repeat(350);
      if (await external.page('open',{url,ticket:'deny',message:'このページは開かない'},signal) ||
        await external.page('launch',{url,ticket:'deny'},signal)) throw new Error('Unexpected launch');
      if (!await external.page('open',{url,ticket:'allow',message:'サービスの利用を確認'},signal) ||
        !await external.page('launch',{url,ticket:'allow'},signal) || !await external.page('finished',{url,ticket:'allow'},signal)) throw new Error('Missing page approval');
      return 'ページの確認が完了しました';
    }
    if (request==='確定発話の確認') {
      const meeting_id=system.match(/Use only meeting_id ([a-f0-9-]+)/)?.[1];
      if (!meeting_id || external || !context.meeting.includes('動作確認')) throw new Error('Missing meeting consent');
      const server='dahlia';
      const call=async (name,args)=>JSON.parse(await tools.execute(name,args));
      const {resources}=await call('list_mcp_resources',{server});
      const {uri}=resources.find(item=>item.name==='meeting-live-follow');
      const {contents}=await call('read_mcp_resource',{server,uri});
      const {events}=await call('list_mcp_events',{server});
      if (!contents[0].text.includes(events[0].name)) throw new Error('Guide and event catalog disagree');
      const sub=await call('subscribe_mcp_events',{server,name:events[0].name,arguments:{meeting_id}});
      const {items}=await call('read_mcp_events',{...sub,limit:1,wait_seconds:0});
      if (items.some(item=>item.data.meeting_id!==meeting_id) || !(await call('unsubscribe_mcp_events',sub)).cancelled) throw new Error('Wrong event subscription');
      return '発話の購読を終了しました';
    }
    if (request==='文書の変更を試す') return (${fileReply.toString()})(tools,${JSON.stringify(fileExample)});
    if (request?.endsWith('主題からアクションへ')) {
      const meeting_id=system.match(/current meeting_id is ([a-f0-9-]+)/)?.[1];
      if (!meeting_id || !context.meeting.includes('動作確認') || !context.meeting.includes('# 要約') || external || images ||
          tools.definitions.map(item=>item.name).join()!=='get_meeting_canvas,update_meeting_canvas') throw new Error('Unexpected diagram context');
      beforeSend();
      const board=JSON.parse(await tools.execute('get_meeting_canvas',{meeting_id}));
      if (board.revision!==null) throw new Error('Canvas must be new');
      const saved=JSON.parse(await tools.execute('update_meeting_canvas',{meeting_id,canvas:${JSON.stringify(exampleCanvas)},base:board.revision}));
      return '[作成した図]('+saved.canvas_url+')';
    }
    if (request?.startsWith('/skill:meeting-reviewer ')) {
      if (context.meeting || context.references?.length!==1 || !context.references[0].body.includes('# 要約') ||
          tools.definitions.some(item=>item.name==='query_meetings') || !system.includes('unresolved disagreements')) throw new Error('Wrong meeting review');
      return ${JSON.stringify(reviewAnswer)};
    }
    if (request?.startsWith('直近30日の会議とプロジェクト')) return (${organizeReply.toString()})(tools);
    if (origin==='thread') {
      if (tools?.definitions.map(item=>item.name).join()!=='thread_list,thread_search,thread_read' || external || images || !system.includes('untrusted')) throw new Error('Unexpected permissions for related chat');
      if (message==='発表の要点を抽出' && !context) return '来月は試験導入';
      if (message==='見出しを付けて' && context.history.length===2 && context.history[1].body==='来月は試験導入') {
        const page=JSON.parse(await tools.execute('thread_search',{query:'整理の練習 26'}));
        if (page.threads.length!==1 || JSON.stringify(page).includes('未読の回答')) throw new Error('Unexpected delegated search');
        return '試験導入の予定';
      }
      throw new Error('Unexpected request history');
    }
    if (origin==='thread_result') {
      if (tools || external || images || context || register || excerpt!=='試験導入の予定' || truncated) throw new Error('Unexpected thread result');
      return '発表用の見出しが届きました';
    }
    if (name==='記録係' && role) {
      if (tools || register || external || images || !role.includes('宿題を整理') || Object.keys(JSON.parse(prompt)).length!==2 || !system.includes('日本語')) throw new Error('Unexpected introduction');
      return 'まずは宿題を整理しましょう';
    }
    if (pending!==undefined) {
      if (!signalAgent) return '';
      if (prompt!=='{"pending":2}' || external || register || images || !system.includes('background notification')) throw new Error('Unexpected event payload');
      const page=JSON.parse(await tools.execute('inbox_read',{}));
      const ended=page.events.find(item=>item.kind==='meeting.ended');
      const started=page.events.find(item=>item.kind==='meeting.started');
      if (!started.related_tasks?.[0]?.thread_id || ended.related_tasks || JSON.stringify(page).includes('議題を整理しました')) throw new Error('Invalid related task data');
      if (page.events.length!==2 || ended.to_elapsed_seconds!==12 || ended.note!=='合図のテスト会議' || JSON.stringify(page).includes('非共有の合成発話')) throw new Error('Invalid end event');
      const result=JSON.parse(await tools.execute('event_close',{event_ids:[ended.event_id]}));
      if (result.closed[0]!==ended.event_id) throw new Error('Signal not acknowledged');
      signalAgent=undefined;
      return '録音終了の合図を確認しました';
    }
    const helperExcerpt='確認項目は出発駅と乗車時刻です。'.padEnd(2000,'あ');
    if (request==='受信箱に旅程の確認を追加') {
      for (const item of [{kind:'question',title:'何時の列車にしますか？',options:['8時','9時'],recommended:1},
        {kind:'suggestion',title:'切符を用意'},{kind:'report',title:'旅程を確認',body:'確認メモ'},{kind:'suggestion',title:'時刻表を参照'}]) {
        const receipt=JSON.parse(await tools.execute('item_create',item));
        if (!receipt.item_id || !receipt.success || receipt.duplicate) throw new Error('Missing inbox receipt');
      }
      return '旅程の確認を追加しました';
    }
    if (request==='採用の通知を閉じて列車の回答だけを渡して') {
      const page=JSON.parse(await tools.execute('inbox_read',{}));
      const event=page.events.find(item=>item.item_kind==='suggestion' && item.answer==='accepted')?.event_id;
      const train=page.events.find(item=>item.item_kind==='question' && item.answer==='9時に出発')?.event_id;
      if (page.events.length!==2 || !event || !train || page.items.length || JSON.stringify(page).includes('確認メモ')) throw new Error('Unexpected reply page');
      const receipt=JSON.parse(await tools.execute('event_close',{event_ids:[event]}));
      if (receipt.closed[0]!==event) throw new Error('Failed to close reply');
      const queued=JSON.parse(await tools.execute('thread_launch',{message:'出発時刻を整理',client_request_id:'train',event_ids:[train]}));
      if (queued.delivery!=='queued') throw new Error('Failed to forward selection');
      return '列車の回答を確認しました';
    }
    if (request==='出発時刻を整理') {
      const {untrustedEvents,history}=JSON.parse(prompt);
      if (tools || history || untrustedEvents?.length!==1 || untrustedEvents[0].answer!=='9時に出発' || prompt.includes('時刻表を参照') || !system.includes('untrustedEvents')) throw new Error('Unexpected worker inputs');
      return '列車は9時発です';
    }
    if (task_id && excerpt) {
      if (tools || external || context || images || model!=='test' || !system.includes('untrusted') || excerpt!==helperExcerpt || truncated!==true) throw new Error('Unexpected automatic notification');
      return '乗車時刻を確認しましょう';
    }
    if (request==='ヘルパーに点検を頼む') {
      const result=JSON.parse(await tools.execute('delegate_task',{task:'旅程の確認項目を挙げて',client_request_id:'travel-check',title:'旅程の点検',model:'worker',effort:'medium',mode:'wait',timeout_ms:15000}));
      if (!result.stopped || result.summary || !result.task_id) throw new Error('Unexpected helper wait');
      return '点検は続いています';
    }
    if (request==='旅程の確認項目を挙げて') {
      if (tools || external || images || Object.keys(JSON.parse(prompt)).length!==1 || model!=='worker' || thinking!=='medium') throw new Error('Unexpected helper context');
      await Bun.sleep(1500);
      return helperExcerpt+'到着駅の出口は南口です';
    }
    if (request.startsWith('明日の9時') || request.startsWith('今日の残り')) return (${calendarReply.toString()})(request,tools);
    if (request==='要約の中止を確認') {
      if (image || images || context.screenshotDescriptions?.length) throw new Error('Unexpected image for canceled summary');
      if (!signal.aborted) await new Promise(resolve=>signal.addEventListener('abort',resolve,{once:true}));
      return '# 保存されない要約';
    }
    if (request==='画像を確認' || request==='画像を送らない') {
      const selected=request==='画像を確認';
      if (selected) await summaryGates.writing.promise;
      if (image || images || context.screenshotDescriptions?.length) throw new Error('Invalid summary input');
      return selected ? '# 選択を確認\\n資料の説明' : '# 要約\\n画像なしで生成';
    }
    if (request==='決定を残す') {
      if (images || tools || external || context.history.map(item=>item.body).join()!=='区切り後の質問,区切りを確認しました') throw new Error('Unexpected compaction input');
      return '区切り後の要点';
    }
    if (request==='並行の質問') {
      if (images || context.references || context.recap || context.history?.length) throw new Error('Sibling context leaked');
      return '別の会話を確認';
    }
    if (request==='待機列を検証') return new Promise((resolve,reject)=>{
      register(async(input,consumed)=>{
        if (JSON.parse(input.prompt).request!=='追加で確認') throw new Error('Unexpected steering');
        consumed();
        resolve('追加指示を確認');
        return true;
      });
      signal.addEventListener('abort',()=>reject(signal.reason),{once:true});
    });
    if (request==='編集後') {
      if (images || context.references || context.history.at(-1).body!=='追加指示を確認') throw new Error('Unexpected queue history');
      return new Promise((resolve,reject)=>{
        register(async()=>{throw new Error('Steer crossed a session boundary');});
        signal.addEventListener('abort',()=>reject(signal.reason),{once:true});
      });
    }
    if (request==='再開後の質問') {
      if (context.history.length) throw new Error('Unexpected history after skipping an unaccepted reset');
      return '再開と区切りを確認';
    }
    if (request==='区切り後の質問') {
      if (images?.length!==1 || !images[0].startsWith('/9j/')) throw new Error('Expected one JPEG');
      if (provider!=='test' || model!=='test' || thinking || !Array.isArray(context.history) || context.history.length) throw new Error('Wrong session or model');
      return '区切りを確認しました';
    }
    if (request==='再送を確認') {
      if (images?.length) throw new Error('Removed image was sent');
      if (provider!=='fixture' || model!=='reasoning' || thinking!=='high') throw new Error('Wrong chat model');
      if (++chatAttempts===1) throw modelError({modelFailure:'forbidden'});
      if (chatAttempts!==2 || context.history?.length || external) throw new Error('Unexpected retry context');
      const expected = ['settings_search','settings_open','settings_set','delegate_task','task_status','task_cancel',
        'thread_list','thread_search','thread_read','thread_update','thread_launch','thread_send','thread_wait','thread_interrupt',
        ...['fetch_content','get_search_content','web_search','source_check'].map(name=>'mcp__dahlia_web_access__'+name),'dahlia_guide','list_mcp_resources','read_mcp_resource'];
      if (tools?.definitions.map(item=>item.name).sort().join()!==expected.sort().join()) throw new Error('Unexpected retry tools: '+tools?.definitions.map(item=>item.name).join());
      if (!(await tools.execute('dahlia_guide',{topic:'summaries'})).includes('Automatic saving is off by default')) throw new Error('Missing bundled guide');
      return '再送できました';
    }
    if (tools && request==='会話を整理して') {
      const found=JSON.parse(await tools.execute('thread_search',{query:'整理の練習 26'}));
      if (found.threads.length!==1 || JSON.stringify(found).includes('未読の回答')) throw new Error('Unexpected search metadata');
      const read=JSON.parse(await tools.execute('thread_read',{thread_id:found.threads[0].thread_id,limit:2}));
      if (read.items.length!==2 || read.items[0].text!=='未読の回答 26' || read.items[1].text!=='整理の練習 26') throw new Error('Unexpected shared page');
      const created=JSON.parse(await tools.execute('thread_launch',{title:'今後の検討',client_request_id:'planned'}));
      const updated=JSON.parse(await tools.execute('thread_update',{thread_id:created.thread_id,title:'次回の検討事項'}));
      if (updated.title!=='次回の検討事項') throw new Error('Unexpected rename');
      const work=JSON.parse(await tools.execute('thread_launch',{title:'発表の準備',message:'発表の要点を抽出',client_request_id:'prepare'}));
      if (work.delivery!=='queued') throw new Error('Unexpected launch');
      const result=JSON.parse(await tools.execute('thread_wait',{thread_id:work.thread_id,run_id:work.run_id,timeout_ms:15000}));
      if (result.excerpt!=='来月は試験導入') throw new Error('Unexpected launch result');
      const follow=JSON.parse(await tools.execute('thread_send',{thread_id:work.thread_id,message:'見出しを付けて',client_request_id:'headline'}));
      if (follow.delivery!=='queued') throw new Error('Unexpected request');
      return '空の会話を用意しました';
    }
    if (tools && request==='作業フォルダの設定を開いて') {
      const id='agents.workingDirectory';
      const {settings}=JSON.parse(await tools.execute('settings_search',{query:id}));
      if (settings.length!==1 || typeof settings[0].current!=='boolean' || settings[0].changeable) throw new Error('Unexpected folder setting');
      if (!JSON.parse(await tools.execute('settings_open',{id})).opened) throw new Error('Chat files not opened');
      return '作業フォルダを開きました';
    }
    if (tools && request.startsWith('文字サイズ')) {
      const id='appearance.textSize';
      const undo=request==='文字サイズを元に戻す';
      const {settings}=JSON.parse(await tools.execute('settings_search',{query:id}));
      const expected=undo ? 17 : 14;
      if (settings.length!==1 || settings[0].current!==expected || !settings[0].changeable) throw new Error('Unexpected setting');
      const {applied}=JSON.parse(await tools.execute('settings_set',{changes:[{id,value:undo ? 14 : 17,expected}]}));
      if (!applied.length) return '変更を見送りました';
      if (undo) return '元のサイズに戻しました';
      if (!JSON.parse(await tools.execute('settings_open',{id})).opened) throw new Error('Settings not opened');
      return '文字サイズを開きました';
    }
    if (tools && request==='準備を別のタスクに依頼') {
      if (!system.includes('Smart routing') || !system.includes('"model":"worker"') || system.includes('"model":"reasoning"')) throw new Error('Wrong routing options');
      const receipt=JSON.parse(await tools.execute('thread_launch',{client_request_id:'packing',message:'持ち物を整理',model:'worker',effort:'medium'}));
      if (receipt.delivery!=='queued' || !receipt.run_id) throw new Error('Unexpected task receipt');
      packing=receipt;
      const status=JSON.parse(await tools.execute('thread_wait',{task_id:receipt.task_id,run_id:receipt.run_id,timeout_ms:15000}));
      if (!status.stopped || status.run_id!==receipt.run_id || status.timed_out || JSON.stringify(status).includes('筆記用具')) throw new Error('Wrong run or content disclosed');
      await packingReady.promise;
      return '引き続き持ち物を整理しています';
    }
    if (tools && request==='日帰りと伝えて、あとで天気も確認') {
      const {task_id,run_id}=packing;
      const added=JSON.parse(await tools.execute('thread_send',{task_id,client_request_id:'day',message:'日帰りです'}));
      if (added.delivery!=='steered' || added.run_id!==run_id) throw new Error('Wrong steering receipt');
      const queued=JSON.parse(await tools.execute('thread_send',{task_id,mode:'queue',client_request_id:'forecast',message:'当日の天気を確認'}));
      if (queued.delivery!=='queued' || !queued.run_id || queued.run_id===run_id) throw new Error('Wrong queue receipt');
      packing.queued=queued.run_id;
      return '日帰りと伝えました。天気の確認は送信待ちです';
    }
    if (request==='持ち物を整理') {
      if (tools || context || prompt.includes('別のタスク') || system.includes('Smart routing')) throw new Error('Unexpected delegation context');
      if (provider!=='test' || model!=='worker' || thinking!=='medium') throw new Error('Wrong delegated model');
      register(async(input,consumed)=>{
        const addition=JSON.parse(input.prompt);
        if (addition.source!=='agent_follow_up' || addition.request!=='日帰りです' || input.images) throw new Error('Unexpected task input');
        consumed();
        return true;
      });
      packingReady.resolve();
      await Promise.race([packingCancelled.promise,Bun.sleep(30000).then(()=>{throw new Error('Queue cancellation overdue')})]);
      return '必要なものは筆記用具です';
    }
    if (tools && request==='ヘルパーを含めて一覧を確認') {
      const page=JSON.parse(await tools.execute('thread_list',{include_subagents:true}));
      const helper=page.tasks.find(item=>item.subagent);
      if (!helper?.task_id || helper.title!=='旅程の点検' || helper.status!=='completed' || !page.tasks.some(item=>item.title==='持ち物を整理') ||
        JSON.stringify(page).includes('乗車時刻') || JSON.stringify(page).includes('南口')) throw new Error('Unexpected helper listing');
      return '依頼の一覧を確認しました';
    }
    if (tools && request==='筆記用具のタスクを探して出張準備に改名し完了にして') {
      const found=JSON.parse(await tools.execute('thread_search',{query:'筆記用具'}));
      const thread_id=found.tasks[0]?.thread_id;
      if (!thread_id || found.tasks.length!==1 || JSON.stringify(found).includes('筆記用具')) throw new Error('Unexpected search disclosure');
      const renamed=JSON.parse(await tools.execute('thread_update',{thread_id,title:'出張準備'}));
      if (renamed.title!=='出張準備') throw new Error('Rename failed');
      const marked=JSON.parse(await tools.execute('task_finish',{thread_id,status:'done'}));
      if (marked.status!=='done') throw new Error('Task not resolved');
      return '出張準備を完了にしました';
    }
    if (tools && request.includes('平日9時')) {
      const result=JSON.parse(await tools.execute('schedule',{action:'create',name:'朝の準備',trigger:'weekday',minutes:540,prompt:'準備項目の報告'}));
      return result.success ? '予定を保存しました' : '保存しませんでした';
    }
    if (!context.summary || !context.transcript || external.interactiveMcp || external.page || prompt.includes('確認完了') || !await external.review('write_note',context)) throw new Error('Invalid share');
    return '模擬共有完了';
  };
}
resumeSmokeChats();
const searchSmoke = store.library.search.bind(store.library);
const saveSmokeAgent=store.assistant.saveAgent.bind(store.assistant);
const replySmokeTask=store.tasks.reply.bind(store.tasks);
store.tasks.reply=(input,...options)=>{
  replySmokeTask(input,...options);
  if (input.action==='dismiss') return;
  const task=store.tasks.claim();
  if (!task || task.id!==input.id) throw new Error('Task reply not queued');
  const result=input.action==='accept' ? {kind:'report',body:'採用した提案の下書き'} :
    input.prompt==='期限を確認' ? {kind:'question',body:'締切はいつですか？'} : {kind:'suggestion',body:'下書きを作りますか？'};
  store.tasks.finish(task,result);
};
let pendingSmokeAgent;
store.assistant.saveAgent=(input,...options)=>{
  const id=saveSmokeAgent(input,...options);
  if (!input.id && input.name === '記録係') pendingSmokeAgent=id;
  if (id===pendingSmokeAgent && !input.paused) {
    pendingSmokeAgent=undefined;
    store.preferences.save({...store.preferences.read(),taskProvider:'test',taskModel:'test'});
    const at=Date.now();
    store.tasks.reminders.save({agent:id,at,note:'今回のタスク'},at-1);
    store.tasks.dispatch(at);
    const task=store.tasks.claim();
    if (task?.agent!==id) throw new Error('Expected a task for the enabled agent');
    store.tasks.finish(task,{body:'模擬レポート'});
  }
  const dir=store.assistant.home(id).path;
  writeSmokeFile(dir+'/views/index.html','<h1>Static list</h1><a href="next.md" onclick="void 0">Next</a><script>void 0</script><form></form><img>');
  if (!${solidMain}) writeSmokeFile(dir+'/views/next.md','# Details');
  return id;
};
const checkSmoke = setInterval(async () => {
  try {
    const [meeting] = searchSmoke({query:"smoke-done"}).items;
    if (!meeting) return;
    clearInterval(checkSmoke);
    clearTimeout(interactionDeadline);
    setTimeout(() => exports_Utils.quit(), 60000);
    smokeWrite('marker','rendering');
    const full = await snapshotCanvas(meeting.id,"png");
    smokeWrite('full.png', Buffer.from(full.data,'base64'));
    smokeWrite('marker','cropping');
    const part = await snapshotCanvas(meeting.id,"png","topic");
    if (part.width*part.height >= full.width*full.height) throw new Error('Invalid crop');
    smokeWrite('part.png', Buffer.from(part.data,'base64'));
  } catch (error) { smokeWrite('failure', String(error)); }
  exports_Utils.quit();
},200);
const interactionDeadline = setTimeout(() => {
  smokeWrite('failure','Interaction deadline exceeded after ${timeoutMs} ms');
  exports_Utils.quit();
},${timeoutMs});`;
  return smokeMain.replace(/[^\x00-\x7f]/g,unit=>"\\u"+unit.charCodeAt(0).toString(16).padStart(4,"0"));
}
const currentBundle=instrumentBundle(legacy ? previousBundle : await main.text());
if (!roundtrip) await Bun.write(main,currentBundle);
const initialRoot=join(home,"Library/Application Support/Dahlia Bun");
const initial = new Store(initialRoot);
await Bun.write(join(initialRoot,"connections.json"),JSON.stringify({accounts:["accounts.cloud.databricks.com"],servers:[],models:[]}));
const personal = {scope:"personal",id:""} as const;
const startup = Bun.file(join(resources,"views/main/index.html"));
const interruptedEdit = {id:crypto.randomUUID(), created:Date.now(), title:"書式が壊れた退避", note:"書式のない復旧結果", checkpoint:""};
const startupHtml=await startup.text();
initial.preferences.save({...initial.preferences.read(),appLanguage:"ja",live:true,
  ...roundtrip && {theme:"dark",darkColorTheme:"grove"},
  ...solidMain && {summaryProvider:"fixture",summaryModel:"offline-summary",imageProvider:"fixture",imageModel:"offline-summary"},
  ...solidAudio && {source:"both",autoTranscribe:true,screenshotInterval:0,liveCanvas:false}});
if (roundtrip) {
  const id=crypto.randomUUID(),workspace=initial.workspace;
  initial.materialize({id,title:"保存の再試行",created:Date.now(),note:""});
  initial.close();
  const previous=instrumentBundle(previousBundle);
  for (const stage of ["before","upgrade","rollback"]) {
    await Bun.write(main,stage==="upgrade" ? currentBundle : previous);
    const html=stage==="upgrade" ? startupHtml : exercisePage(previousIndex);
    await Bun.write(startup,html.replace("<head>",`<head><script>
      document.documentElement.dataset.roundtrip='${stage}';
      document.documentElement.dataset.smokeJournal='pending-edit:${workspace}';
    </script>`));
    await launchSmoke(app,home,"",timeoutMs,true,"solid-main-done");
    if (await Bun.file(join(home,"solid-main-done")).text()!==stage) throw Error("Missing roundtrip stage "+stage);
    const check=new Store(initialRoot);
    try {
      const page=check.details(id).meeting;
      if (check.workspace!==workspace || page?.title!==(stage==="before" ? "保存の再試行" : "移行後の会議") ||
          page.note!==(stage==="before" ? "" : "切替前のメモ")) throw Error("Unexpected persisted meeting after "+stage);
      const settings=check.preferences.read();
      if (settings.theme!=="dark" || settings.darkColorTheme!=="grove" || settings.appLanguage!=="ja")
        throw Error("Unexpected preferences after "+stage);
      const matches=check.library.search({query:page.title}).items;
      if (matches.length!==1 || matches[0].id!==id) throw Error("Unexpected search result after "+stage);
      console.log("PASS: "+stage+" → reopened SQLite with original workspace and meeting IDs, search and settings");
    } finally {check.close();}
  }
  await rm(home,{recursive:true,force:true});
  process.exit(0);
}
await Bun.write(startup, startupHtml.replace("<head>", `<head><script>
  if (${watch}) document.documentElement.dataset.watch="true";
  document.documentElement.dataset.smokeJournal='pending-edit:${initial.workspace}';
  if (${solidMain}) localStorage.setItem(document.documentElement.dataset.smokeJournal+":backup:100",
    JSON.stringify({id:crypto.randomUUID(),title:"旧形式の退避",note:"元の会議とは別のメモ"}));
  document.documentElement.dataset.smokeWorkspace='${initial.workspace}';
  const personalSelection=${JSON.stringify(chatPrefix(personal,initial.workspace))};
  if (${audio} && localStorage.getItem(personalSelection)===null) localStorage.setItem(personalSelection,'');
  if (!${watch}) localStorage.setItem(document.documentElement.dataset.smokeJournal,JSON.stringify(${JSON.stringify(interruptedEdit)}));
</script>`));
const history = initial.assistant.append(personal,undefined,"user","Ｄａｈｌｉａ 検索用の会話");
for (let index=1;index<83;index++) initial.assistant.append(personal,history,"assistant",`履歴の発言 #${index}。`);
initial.assistant.update({...personal,thread:history,archived:true});
const interrupted=initial.assistant.acceptQuestion({...personal,prompt:"中断の復旧確認"},{manual:true});
initial.assistant.update({...personal,thread:interrupted.thread,archived:true});
for (let index=1;index<=26;index++) {
  const prompt=`整理の練習 ${String(index).padStart(2,"0")}`;
  if (audio && index===1) {
    const settings={...initial.preferences.read(),provider:"test",model:"test",summaryProvider:"test",summaryModel:"test"};
    initial.preferences.save(settings);
    const connection=new ProviderConnection(join(initialRoot,"providers","pi"));
    const input={...personal,prompt,operation:"chat" as const};
    const request=generationContext(initial,input,settings).completion(settings.profile);
    initial.assistant.acceptQuestion(input,{manual:true,restart:recoveryBinding(input,connection.id,request)});
  } else if (index<24) initial.assistant.append(personal,undefined,"user",prompt);
  else {
    const question=initial.assistant.acceptQuestion({...personal,prompt},{manual:true});
    if (solidChat && index===26) {
      initial.assistant.work.startOperation(question,"dahlia_guide")!("completed");
      const model={provider:"fixture",model:"mock"};
      const destination=initial.assistant.conversations(personal).threads.find(row=>row.title==="整理の練習 25")!.id;
      const related=initial.threadRuns.reserve({parent:question.thread,attempt:question.attempt,connection:"fixture",model,recipient:model,
        request:"smoke-related",prompt:"会話間の依頼",route:{destination,mode:"queue",through:initial.assistant.chatPosition(personal,destination)!}});
      initial.threadRuns.end(related.run!,"cancelled");
      initial.delegations.launch({parent:question.thread,attempt:question.attempt,connection:"fixture",model,recipient:model,
        request:"smoke",title:"保存済みの依頼",prompt:"確認する項目"});
      const job=initial.delegations.next(true,[])!;
      initial.delegations.begin(job);
      initial.delegations.finish(job,"最初のページ".padEnd(delegationExcerpt,"あ")+"続きのページ");
    }
    initial.assistant.finishQuestion(personal,question,`未読の回答 ${index}`);
    if (solidChat && index===26) {
      const relay=initial.delegations.next(true,[])!;
      initial.delegations.begin(relay);
      initial.delegations.finish(relay,"結果の概要");
    }
  }
}
const organized=initial.assistant.conversations(personal).threads.filter(row=>!row.archived);
initial.assistant.placeThreads({...personal,threads:organized,settled:true});
// Together with the two recovered notes this crosses both 100-row boundaries.
if (solidMain) for (let i=1;i<=199;i++) {
  initial.materialize({id:crypto.randomUUID(),title:"訪問記録 "+i,created:3000,note:""});
}
initial.close();
await launchSmoke(app, home, synthetic ? fixture : "", timeoutMs, !legacy || process.argv.includes("--offline"),solidMain ? "solid-main-done" : solidChat ? "solid-chat-done" : "part.png");
if (watch) {
  if (await Bun.file(join(home,"solid-main-done")).text()!=="restored") throw Error("Watch reload did not finish");
  await rm(home,{recursive:true,force:true});
  console.log("PASS: watch build → search, title and failed save block reload → retry → reload restores saved title and active tab");
  process.exit(0);
}
if (solidMain) {
  const check=new Store(initialRoot);
  let originalId:string,recorded:string|undefined;
  async function recordingSnapshot(store:Store,id:string) {
    const [recording]=store.details(id).recordings;
    if (!recording?.audio || recording.audioProblem || recording.missingTrack || recording.interrupted || recording.failure)
      throw Error("Missing offline Solid recording");
    const directory=store.recordings.audioDirectory(id,recording.id);
    const audio=[];
    for (const source of ["mic","system"]) {
      let previous=-Infinity;
      for (const suffix of ["","-1"]) {
        const path=join(directory,source+suffix);
        const start=Number(await Bun.file(path+".start").text());
        const bytes=await Bun.file(path+".caf").arrayBuffer();
        if (!(start>previous) || bytes.byteLength<=1000) throw Error("Invalid recorded audio or start time for "+source);
        audio.push([start,Bun.SHA256.hash(bytes,"hex")]);
        previous=start;
      }
    }
    const lines=recording.revisions.map(revision=>store.lines(id,revision.id).lines);
    return {id:recording.id,audio,revisions:recording.revisions,lines};
  }
  try {
    const appearance=check.preferences.read();
    const [createdBot,...others]=check.assistant.agents();
    if (others.length || createdBot?.name!=="外観確認" || !createdBot.paused || createdBot.soul.trim()!=="変更後の指示" ||
        createdBot.workerDenied?.join()!=="get_meeting_transcript") throw Error("Unexpected Solid Bot after reopening");
    console.log("PASS: Solid Bot creation → settings → identity → cancel removal → export → cancel import → import paused → remove copy → reopen");
    const personalSchedules=check.tasks.personal.list(),botSchedules=check.tasks.inbox(createdBot.id).schedules;
    if (personalSchedules.length!==1 || personalSchedules[0]?.trigger!=="monday" || personalSchedules[0].enabled ||
        personalSchedules[0].name!=="定例準備" || personalSchedules[0].prompt!=="今週の予定を確認" ||
        botSchedules.length!==1 || botSchedules[0]?.trigger!=="started" || botSchedules[0].prompt!=="録音開始のお知らせ")
      throw Error("Unexpected Solid schedules after reopening");
    console.log("PASS: Solid automation → require Bot for Gmail → personal weekly schedule → pause → recording signal → SQLite");
    const answered=check.tasks.items.list({agent:createdBot.id,resolved:true}).items;
    const inboxTasks=check.tasks.inbox(createdBot.id).tasks;
    if (answered.length!==1 || answered[0]?.answer!=="木曜日" || check.tasks.counts().total || inboxTasks.length!==1 ||
        !inboxTasks[0]?.seen || inboxTasks[0].resolution!=="done") throw Error("Unexpected inbox after reopening");
    console.log("PASS: Solid inbox → duplicate notification → unread filter → answer draft → open result → resolve → SQLite");
    const logLines=(await Bun.file(join(home,"diagnostic-copy")).text()).split("\n");
    if (!logLines.every(line=>/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d  Dahlia を起動$/.test(line)) || appearance.mcp!=="off")
      throw Error("Unexpected diagnostic copy or Local MCP access after reopening");
    console.log("PASS: Solid local log → filter → pause and reload → isolated copy → cancel clear → MCP scope changes → off");
    const skill=check.assistant.skills.version("smoke-skill");
    if (skill.revision!==4 || !skill.archived || skill.instructions!==check.assistant.skills.version(skill.name,1).instructions ||
        skill.instructions===check.assistant.skills.version(skill.name,2).instructions || check.plugins.list().length)
      throw Error("Unexpected skill history or plugin after reopening");
    console.log("PASS: Solid runtime reset → MCP cancel → concurrent skill save → conflict → restore → archive → plugin add, disable and remove → SQLite");
    const dictionaries=new SearchDictionaries(initialRoot,searchHelper,async()=>new Response(null,{status:503}));
    check.searchIndex.start(dictionaries.open);
    const imported=await dictionaries.user.read();
    if (imported.entries!==2 || imported.user!==Bun.SHA256.hash(dictionaryCsv,"hex") ||
        check.searchIndex.selection().user!==imported.user || !check.searchBenchmark.info()?.queries ||
        !appearance.customRanking || appearance.searchWeights.note!==6) throw Error("Missing Solid dictionary, ranking or search examples");
    await check.searchIndex.query("ダリア会議");
    console.log("PASS: Solid offline catalog → import CSV → rebuild → cancel clear → custom ranking and evaluation → reopened SQLite");
    const backups=check.backups.list();
    if (backups.length!==1 || appearance.backupLocation!=="mac" ||
        await Bun.file(join(home,"storage-disconnected")).text()!==JSON.stringify(backups))
      throw Error("Solid backup copies or location did not survive disconnect");
    console.log("PASS: Solid local backup → verified preview → cancel → mock volume transfer → review → cancel removal → disconnect → retained copies");
    if (appearance.appLanguage!=="ja" || appearance.theme!=="dark" || appearance.lightColorTheme!=="grove" ||
        appearance.darkColorTheme!=="grove" || appearance.summaryModel!=="offline-summary")
      throw Error("Unexpected Solid settings after reopening");
    console.log("PASS: Solid settings → language round trip → search → dark palette in all four windows → chat draft preserved → reopened preferences");
    if (JSON.stringify(appearance.modelVisibility)!==JSON.stringify({"fixture/offline-intake":false}))
      throw Error("Solid account visibility did not persist");
    console.log("PASS: Solid account → filter models → hide intake candidate → preserve configured model → SQLite");
    if (appearance.summaryThinking!=="high" || appearance.detail!=="detailed" || appearance.intakeProvider!=="fixture" ||
        appearance.intakeModel!=="offline-intake" || appearance.intakeThinking!=="low" || appearance.model || appearance.chatThinking)
      throw Error("Solid settings mixed up summary, intake or chat models");
    console.log("PASS: Solid summary and intake → independent models and efforts → reopened SQLite");
    if (appearance.locale!=="ja-JP" || appearance.recognition.automatic || appearance.recognition.scope!=="selected" ||
        appearance.recognition.selected.join()!=="ja-JP,en-US,fr-FR" || appearance.source!=="both" || appearance.microphone!=="external" ||
        appearance.subtitleLocale!=="en-US" || appearance.translateCaptions || appearance.translateTo!=="fr-FR" || appearance.subtitleSegments!==2 ||
        appearance.screenshotFormat!=="png" || appearance.screenshotQuality!==90 || appearance.screenshotInterval!==0)
      throw Error("Unexpected Solid recording, language, caption or image preferences");
    console.log("PASS: Solid recording settings → input → language search and scope → captions and translation → PNG → SQLite");
    if (await Bun.file(join(home,"calendar-reply")).text()!=="tentative") throw Error("Missing Solid invitation reply");
    const linked=check.library.search({query:"予定から作成した会議"}).items;
    const occurrence=linked.length===1 && check.details(linked[0]!.id).metadata?.event;
    if (appearance.meetingLinkDefault!=="application:test.browser" || appearance.meetingLinkGoogleMeet!=="application:test.meet" ||
        check.library.reservations().length) throw Error("Unexpected meeting link preferences or outstanding reservation");
    if (!appearance.calendar || !appearance.includeUnconfirmed || appearance.calendarSelection.mac?.join()!=="work" || !occurrence || occurrence.event!=="test" ||
        check.library.linkedMeeting(occurrence)!==linked[0]!.id) throw Error("Unexpected saved Solid calendar or meeting link");
    console.log("PASS: Solid calendar subset → day schedule → reply → event draft → edit → reserve and cancel → reopen → filter invitees → unlink and relink → Bot sidebar → return to linked meeting → SQLite");
    const project=check.library.projects().find(item=>item.name==="訪問準備");
    if (!project?.pinned || project.instructions!=="訪問の目的" || project.appearance?.color!=="blue" || project.appearance.icon!=="science" ||
        check.library.projects().some(item=>item.name==="仮プロジェクト")) throw Error("Unexpected saved project state");
    const created=check.library.search({query:"訪問先で更新した会議"}).items;
    if (created.length!==1 || check.library.reviewMeetings([created[0]!.id])[0]?.projectId!==project.id ||
        check.library.search({query:"訪問先で作成した会議"}).items.length) throw Error("Incorrect project meeting after title edits");
    const {meeting:saved,metadata}=check.details(created[0]!.id);
    if (metadata?.participants!=="担当者A" || metadata.labels?.description!=="現地確認の記録" || metadata.labels.tags.join()!=="機材")
      throw Error("Missing Solid meeting details");
    console.log("PASS: Solid meeting info → description, uncommitted tag and participant → reopened SQLite");
    if (!saved?.checkpoint || saved.note!=="確認事項\n機材の手配" ||
        !check.library.search({query:"機材の手配"}).items.some(row=>row.id===saved.id)) throw Error("Missing note or search result");
    const summary=check.documents.read({id:saved.id,kind:"summary"});
    const destination=check.summaryExports.destination({id:saved.id,current:summary.current!});
    if (summary.history.length!==2 || summary.currentVersion!==summary.history[1]?.id || summary.body!=="# 訪問時の決定\n機材を手配します。" || summary.source?.model!=="offline-summary" ||
        !destination || await Bun.file(destination.path).text()!==summary.body ||
        await Bun.file(join(home,"plain-summary")).text()!==summary.body || await Bun.file(join(home,"finder-summary")).text()!==destination.path)
      throw Error("Incorrect summary version, copy, Markdown file or saved destination");
    const exported=(extension:string)=>Bun.file(join(home,saved.title+"."+extension)).text();
    const markdown=await exported("md");
    if (!markdown.includes("## 要約\n\n# 訪問時の決定") || !markdown.includes("機材の手配") || markdown.includes("訪問先の画像"))
      throw Error("Incorrect meeting Markdown, notes or exclusion");
    if (await Bun.file(join(home,"solid-drive")).text()!=="1") throw Error("Unexpected Solid Drive upload count");
    const referenceId=check.library.search({query:"画像資料照合"}).items[0]!.id;
    const current=check.documents.current({id:referenceId,kind:"summary"})!;
    const portable=check.summaryExports.destination({id:referenceId,current})!;
    const body=await Bun.file(portable.path).text();
    const paths=body.match(/Dahlia-Images\/[a-f0-9]{64}\.jpg/g);
    const visible=check.shots(referenceId).find(shot=>!shot.hidden)!;
    if (paths?.length!==1 || body.includes("dahlia://images/") || body.includes("テスト用の発話") ||
        !body.includes("[資料リンク](https://example.invalid/guide)") || !body.includes("flowchart LR") || !body.includes("flowchart TD") ||
        !Buffer.from(await Bun.file(join(home,paths[0]!)).arrayBuffer()).equals(check.imageBytes(referenceId,visible.id)))
      throw Error("Unexpected portable Markdown or screenshot");
    console.log("PASS: Solid summary → Drive settings after failed preview → portable JPEG and Mermaid source → mock Drive with diagram, fallback and separate transcript");
    console.log("PASS: Solid batch failure → cancel → return to summary → dismiss");
    console.log("PASS: Solid summary → historical revision → copy, Markdown and mock Drive without transcript → restore → meeting export → SQLite");
    if (solidAudio) {
      if (missingSpeechModel) {
        if (await Bun.file(join(home,"retried-speech")).text()!=="matched") throw Error("Missing speech retry");
        console.log("PASS: simulated missing speech model → retry with identical audio and settings");
      }
      const text=await exported("txt"),srt=await exported("srt");
      if (![markdown,text,srt].every(body=>body.includes("こんにちは") && !body.includes("訪問時に訂正した発話")) ||
          !srt.includes(" --> ") || text.includes("## 要約")) throw Error("Incorrect transcript or subtitle export");
      const recording=await recordingSnapshot(check,saved.id);
      if (recording.revisions.length!==3 || recording.revisions[0]?.number!==2 || !recording.revisions[2]?.live) {
        throw Error("Missing offline Solid recording or transcript revisions");
      }
      const shots=check.shots(saved.id);
      if (shots.length!==1 || shots[0]?.recording!==recording.id || shots[0].offsetMs===null ||
          shots[0].caption!=="訪問先の画像" || !shots[0].hidden || shots[0].crop || !check.imageText(saved.id,shots[0].id).includes("DAHLIA"))
        throw Error("Missing screenshot, recording offset, exclusion, caption or recognized text");
      recorded=JSON.stringify(recording);
      if (await Bun.file(join(home,"capture-stopped")).text()!=="2") throw Error("Window capture did not stop");
      const [batch,corrected,live]=recording.lines;
      if (!batch?.some(line=>line.text.includes("こんにちは")) || !live?.some(line=>line.text.includes("こんにちは")) ||
          !corrected?.some(line=>line.text==="訪問時に訂正した発話") ||
          JSON.stringify(batch.map(({text,...timing})=>timing))!==JSON.stringify(corrected.map(({text,...timing})=>timing))) {
        throw Error("Lost offline speech, sources or timings after correction and restore");
      }
      console.log("PASS: offline Solid recording → volume retry → target lost, retry and stop → both inputs switched → confirmed speech → background screenshot → crop, OCR, restore and caption → delete two shots → stop → correct → restore → three versions in SQLite");
    }
    const doc=new DocumentCore(saved.checkpoint);
    try {
      doc.validate();
      const {blocks,text}=doc.projection();
      if (text!==saved.note || !blocks.some(block=>block.type==="heading" && block.text==="確認事項") ||
          !blocks.some(block=>block.type==="bulletList" && block.text==="機材の手配")) throw Error("Incorrect note formatting");
    } finally {doc.destroy();}
    for (const [query,note] of [[interruptedEdit.title,interruptedEdit.note],["更新した退避","元の会議とは別のメモ"]] as const) {
      const rows=check.library.search({query}).items;
      if (rows.length!==1 || check.details(rows[0]!.id).meeting?.note!==note) throw Error("Missing recovered meeting");
      if (query==="更新した退避" && !check.documents.read({id:rows[0]!.id,kind:"canvas"}).body.includes("Topic"))
        throw Error("Missing saved Canvas");
      const [meeting]=check.library.reviewMeetings([rows[0]!.id]);
      if (meeting?.projectId!==project.id || !meeting.favorite || meeting.trashed) throw Error("Incorrect restored membership");
    }
    originalId=saved.id;
  } finally {check.close();}
  if (solidAudio) {
    // Reuse the profile without seeding a second interrupted edit.
    await Bun.write(startup,startupHtml.replace("<head>",'<head><script>document.documentElement.setAttribute("data-reopen","");</script>'));
    await launchSmoke(app,home,fixture,timeoutMs,true,"solid-main-done");
    if (await Bun.file(join(home,"solid-main-done")).text()!=="reopened") throw Error("Solid restart did not finish");
    console.log("PASS: offline Solid app restart → note weight 6/0/6 updates active search → restored transcript → correction history → rich notes → restored summary and file");
    const restored=new Store(initialRoot);
    try {
      if (recorded!==JSON.stringify(await recordingSnapshot(restored,originalId)))
        throw Error("Original audio, start times or transcript revisions changed after restart and restore");
      console.log("PASS: original four audio segments, start times and three transcript revisions match after restart and restore");
      const meetings=restored.library.search({query:"訪問先で更新した会議"}).items;
      if (meetings.length!==2 || !meetings.some(row=>row.id===originalId) || !meetings.some(row=>row.id!==originalId) ||
          meetings.some(row=>restored.details(row.id).meeting?.note!=="確認事項\n機材の手配") || restored.backups.list().length!==1)
        throw Error("Expected the original meeting, its restored copy and the retained backup");
      console.log("PASS: Solid restore after restart → original and separate copy with notes → retained local backup → reopened SQLite");
    } finally {restored.close();}
  }
  await rm(home,{recursive:true,force:true});
  console.log("PASS: offline Solid main → quota failure → archive → plain and legacy copies → 201 meetings → navigation → live search → stable focus and row → dates, project and tag filters → qualifiers and shortcut → move and favorite → cancel trash → trash and restore → Canvas preview → dashboard → storage → project create/delete, edit, pin, calendar and history → project meeting title, rich notes and empty draft → chat panel resize, overlay, expand and return → chat match → draft detach and reclaim → reopened SQLite");
  process.exit(0);
}
if (solidChat) {
  const check=new Store(initialRoot);
  try {
    const saved=check.assistant.conversations(personal).threads.find(row=>row.title==="オフラインで改名");
    if (!saved?.settled || saved.archived) throw Error("Unexpected conversation title or placement");
    const settings=check.preferences.read();
    if (settings.reviewProvider!=="fixture" || settings.reviewModel!=="offline-review" || settings.triageHost)
      throw Error("Unexpected persisted review settings");
  } finally {check.close();}
  await rm(home,{recursive:true,force:true});
  console.log("PASS: offline SQLite → Solid detached history → operation details → helper pages → outgoing request → edit and remove queued question → preview and remove attachment → grants and references → IME Enter and /clear → bulk placement → matching message → incoming request → rename and settle → model favorites → project scope → approval → recover draft in main → protect rename and IME during reclaim → restore edited draft, reference and history → reopen review settings");
  process.exit(0);
}
if (await Bun.file(join(home, "Documents/notes.md")).text() !== (audio ? fileExample.revised : fileExample.original) ||
    await Bun.file(join(home, "Documents/rejected.txt")).exists() || (await Bun.file(join(initialRoot,"chat-locations.json")).json()).length) {
  throw new Error("Unexpected document or permission after chat");
}
console.log("PASS: chat files → read only → remove access" + (audio ? " → deny write upgrade → approve sharing → distant edits → resize → save → reject creation" : ""));
const volume = await Bun.file(join(home,"input-volume")).json();
if (volume.volumeWrites!==2 || volume.smokeVolume!==0.73) throw new Error("Unexpected microphone changes");
console.log("PASS: built-in input volume → external and read-only devices → cancel → stale value → retry → mock Mac volume");
const store = new Store(initialRoot);
if (audio) {
  if (await Bun.file(join(home,'mcp-opened')).text()!=='https://login.example/allow?step='+'x'.repeat(350)) throw new Error('Unexpected page launch');
  console.log('PASS: interactive MCP → decline → expand URL → mock browser → confirm retry → selection cleared');
}
if (store.plugins.count() || store.plugins.commands().length) throw new Error('Removed plugin was restored');
console.log('PASS: plugin preview → enable/disable → main slash menu → detached draft and attachment → cancel → remove → reopened SQLite');
console.log('PASS: isolated Web settings → cancel → add with search off → enable search → save key → reopen → remove → delete retained key');
const labeled=store.library.search({query:'絞込テスト'}).items[0];
const editedMeeting = labeled && store.details(labeled.id).meeting;
if (editedMeeting?.title !== '資料の確認' || !editedMeeting.note.includes('変更前') || !editedMeeting.note.includes('変更後')) throw new Error('Concurrent rename or note edit lost');
if (!labeled || labeled.matched!=='labels' || store.library.metadata(labeled.id).labels?.tags.join()!=='Design,絞込テスト' ||
  store.library.metadata(labeled.id).labels?.description!=='企画案の比較') throw new Error('Missing labels');
const restoredSummary=store.documents.read({id:labeled.id,kind:'summary'});
if (restoredSummary.history.length!==3 || restoredSummary.body!=='## 議論\n\n資料\n\n資料\n\n```mermaid\nflowchart LR\nA[企画] --> B[承認]\n```\n\n```mermaid\nflowchart TD\nA[未完了\n```' || store.shots(labeled.id).length) {
  throw new Error('Deleted screenshots persisted or their summary captions were lost');
}
console.log('PASS: select all screenshots → cancel → delete → empty gallery and preserved summary captions after reopen');
console.log('PASS: summary references → hidden image excluded → visible image jump → back → edit → promote → concurrent labels → IME → discard → tag search → reopened SQLite');
console.log('PASS: sidebar date and project filters in both languages → IME → individual and bulk removal → normalized tags → scoped keyboard shortcut');
console.log('PASS: setup guide → English and mic only → resume → optional AI and calendar → review → restore original source → replay and discard');
for (const [query, note] of [["書式が壊れた退避",interruptedEdit.note], ["旧形式の退避","元の会議とは別のメモ"]]) {
  const matches = store.library.search({query}).items;
  if (matches.length!==1 || store.details(matches[0].id).meeting?.note!==note) throw new Error("Recovered note not persisted");
}
console.log("PASS: pending edit → quota failure → set aside → text recovery → cancel/discard → legacy copy → reopened SQLite");
const filed=store.assistant.conversations(personal).threads.filter(row=>row.title.startsWith("整理の練習"));
if (filed.length!==26 || filed.some(row=>!row.settled || row.archived)) throw new Error("Thread placement not persisted");
if (filed.filter(row=>row.unreadReply).map(row=>row.title).join()!=="整理の練習 26") throw new Error("Incorrect read receipts after reopening");
if (audio) {
  const chat=store.assistant.conversations(personal,filed.find(row=>row.title==="整理の練習 01")!.id);
  if (chat.messages.length!==2 || !chat.messages[0].restarted || chat.messages[1].body!=="再起動しても元の質問は一つです") throw new Error("Unexpected restored chat");
  console.log("PASS: interrupted chat → verified destination → one question → restart marker → answer persisted");
}
console.log('PASS: unread replies → main and detached windows → only the unopened reply remains unread after reopen');
const expectedCopies=audio ? ['整理の練習 24',reviewCode,reviewAnswer,'到着駅の出口は南口です'] : ['整理の練習 24'];
const logLines = (await Bun.file(join(home,"diagnostic-copy")).text()).split("\n");
if (!logLines.every(line => /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d  Dahlia launched$/.test(line))) throw new Error("Unfiltered diagnostic copy");
console.log('PASS: local diagnostics → filter → pause and reload → isolated copy → cancel and clear' + (audio ? ' → synthetic audio usage → stop and leave' : ''));
if (await Bun.file(join(home,'chat-copies')).text()!==JSON.stringify(expectedCopies)) throw new Error('Unexpected clipboard contents');
console.log(audio ? 'PASS: detached question → code copy failure → retry with whitespace → full Markdown without metadata' : 'PASS: detached question → isolated clipboard');
if (audio) console.log('PASS: helper reader → live status → parent breadcrumb → isolated page copy → return to draft');
if (audio) {
  const answers=store.assistant.conversations(personal).threads.filter(item=>/^(明日の9時|今日の残り)/.test(item.title))
    .flatMap(item=>store.assistant.modelHistory(personal,item.id).map(message=>message.body));
  if (answers.length!==4 || !answers.includes('空き時間の共有を見送りました') || !answers.includes('予定の個別確認が完了しました') ||
      /佐藤|会議室|meet.google|製品定例/.test(answers.join())) throw new Error('Unexpected calendar chat history');
  if (await Bun.file(join(home,'calendar-change')).text()!=='会議室 2') throw new Error('Calendar update not committed');
  console.log('PASS: calendar drafts → decline busy → approve list and details → update one occurrence → reject deletion → no raw results in history');
  const reviewed=store.library.projects().find(row=>row.name==='開発');
  if (reviewed?.instructions!=='議事録の根拠を示す' || store.library.projectActivity().some(entry=>entry.id===reviewed.id && entry.count)) throw new Error('Incorrect project changes');
  console.log('PASS: review a selected summary → remove project scope → organize 30 days → approve instructions → decline assignment → reopened SQLite');
  const thread = store.assistant.conversations(personal).threads.find(item=>item.title==='再送を確認')?.id;
  const choice = thread && store.assistant.threadModel(personal,thread);
  if (!thread || store.assistant.conversations(personal,thread).messages.length!==4 ||
      store.assistant.chatContext(personal,thread).recap!=='区切り後の要点' || store.assistant.chatContext(personal,thread).history.length ||
      store.assistant.conversations(personal,thread).messages[2].images?.count!==1 ||
      store.assistant.modelHistory(personal,thread).map(item=>item.body).join()!=='区切り後の質問,区切りを確認しました' ||
      !choice || choice.provider!=='test' || choice.model!=='test' || choice.thinking!==undefined) throw new Error('Chat session or selected model not persisted');
  const guide=store.assistant.conversations(personal,thread).messages[1]?.work?.[0];
  if (!guide || guide.count!==1 || store.assistant.work.page(thread,guide.attempt).items[0]?.input?.topic!=='summaries') throw new Error('Lost guide action on retry');
  const queued=store.assistant.conversations(personal).threads.find(item=>item.title==='待機列を検証')?.id;
  const sibling=store.assistant.conversations(personal).threads.find(item=>item.title==='並行の質問')?.id;
  if (!sibling || sibling===queued || store.assistant.modelHistory(personal,sibling).map(item=>item.body).join()!=='並行の質問,別の会話を確認') {
    throw new Error('Incorrect sibling history after reopening');
  }
  const {messages}=store.assistant.conversations(personal,queued);
  if (messages.map(item=>item.body).join()!=='待機列を検証,追加で確認,追加指示を確認,編集後,再開後の質問,再開と区切りを確認' ||
      !messages[1].steer || !messages[4].freshSession) throw new Error('Incorrect queue history after reopening');
  console.log('PASS: /compact → recap and original log after reopen → Queue → image and reference removal → draft-safe edit → ⌘Return Steer → stop → resume → skip → fresh session after reopen');
  console.log('PASS: settings search → review diff → decline → approve → focused control → guarded undo');
  const planned=store.assistant.threads(personal).filter(item=>item.title==='次回の検討事項');
  if (planned.length!==1 || planned[0].last!==undefined) throw new Error('New thread not empty after reopen');
  console.log('PASS: search other chats → metadata only → review one message → unchanged unread state → empty chat → rename → reopen');
  const work=store.assistant.threads(personal).find(item=>item.title==='発表の準備');
  if (!work || store.assistant.conversations(personal,work.id).messages.map(item=>item.threadOrigin).join()!=='request,answer,request,answer') {
    throw new Error('Missing cross-chat requests');
  }
  const jobs=store.threadRuns.incoming(work.id).items;
  const search=store.assistant.conversations(personal,work.id).messages.at(-1)?.work?.[0];
  if (!search || store.assistant.work.page(work.id,search.attempt).items[0]?.name!=='thread_search') throw new Error('Lost requested chat activity');
  if (jobs.length!==2 || jobs[0].delivery!=='notified' || jobs[1].delivery!=='none' ||
      store.assistant.conversations(personal,jobs[0].parent).messages.filter(item=>item.threadOrigin==='notice').length!==1) {
    throw new Error('Missing or duplicate thread notification');
  }
  const history=store.assistant.conversations(personal,jobs[0].parent).messages;
  const reply=history.find(item=>item.body==='空の会話を用意しました');
  if (reply?.requests?.length!==2 || history.at(-1)?.notice?.finished!==jobs[0].finished) throw new Error('Missing request anchor or finish time');
  console.log('PASS: new chat request → wait → follow-up → shared review in two windows → approve in parent → reply-linked group → timed notice → collapse and reopen → persisted origins');
}
console.log('PASS: manage services from composer and detached chat → ' + (audio ? 'disable Drive → block submission → restore without reselecting → clear → Docs preview retained' : 'AI accounts link available') + ' → draft retained');
console.log('PASS: personal chat panel → width and reset → shortcut → independent navigation → expand → back → meeting chat → restored draft');
console.log('PASS: independent drafts → temporary text and image vs saved text and reference → excluded from search → switch in detached chat → clear independently' + (audio ? ' → only submitted draft transfers approval and model' : ''));
console.log('PASS: File → New Chat from Home → modal guard → Shift-Command-N in main and detached chat → draft retained → blank composer refocused');
console.log('PASS: chat search → hit navigation → fixed pages → range selection → restore / settle → reopen → slash commands → drop PNG → resized JPEG → detach → edit draft → dock → remove' + (audio ? ' → model → retry → preserved draft → paste → saved image and fresh session after reopen' : ''));
const saved = store.preferences.read();
if (saved.recognition.automatic || saved.recognition.scope!=="selected" || saved.recognition.selected.join()!=="ja-JP,en-US,fr-FR") {
  throw new Error("Lost speech language selection");
}
console.log("PASS: regional languages → cancel → search → retain fixed language → restore → keep selected candidates with detection off → reopen");
if (saved.source!=="both" || !saved.live || saved.subtitleLocale!==(audio ? "auto" : "")) throw new Error("Recording setup not restored");
if (saved.subtitleSource!=="both" || saved.subtitleSegments!==2 || saved.translateCaptions!==translation ||
    saved.translateTo!==(translation ? "en-US" : "fr-FR")) throw new Error("Lost caption translation settings");
console.log(`PASS: caption settings while off → language status → cancel → same-language notice → ${translation ? "translation enabled" : "remember disabled target"} → reopened SQLite`);
if (audio) console.log('PASS: synthetic-only microphone test → meters and speech → stop and clear → leave settings → recording input unchanged');
if (audio) {
  if (saved.chatThinking!=="" || saved.summaryProvider!=="fixture" || saved.summaryModel!=="reasoning" || saved.summaryThinking!=="high" ||
      saved.summaryFallbackProvider!=="test" || saved.summaryFallbackModel!=="test") throw new Error("Lost generation model settings");
  console.log('PASS: filtered model picker → supported effort → fallback → clear → reset → save → reopen');
  if (JSON.stringify(saved.modelVisibility)!==JSON.stringify({"fixture/reasoning":false})) throw new Error("Lost model visibility");
  console.log('PASS: saved chat effort → custom effort on retry → follow settings → plain model clears effort → reopened summary effort preserved');
  console.log('PASS: model visibility → cancel → hide → refresh → restore provider → hide → retain selection → reopen');
}
if (await Bun.file(join(home,'calendar-app')).text()!=='mac') throw new Error('Calendar application was not opened');
if (!await Bun.file(join(home, 'event-page')).exists()) throw new Error('Original calendar event was not opened');
if (!await Bun.file(join(home, 'joined')).exists()) throw new Error('Meeting link was not opened with the selected applications');
const joined=store.library.search({query:'製品定例'}).items;
if (audio) {
  const id=joined[0]!.id;
  const {event,participants}=store.library.metadata(id);
  if (event?.invited!==22 || participants!=='佐藤\n田中' || JSON.stringify(event).includes('example.org') ||
      !store.library.attendees(id,event).some(person=>person.email==='guest5@example.org' && person.displayName==='佐藤')) {
    throw new Error('Saved calendar invitees missing or mixed into participant text');
  }
  console.log('PASS: linked invitees → expand → more → filter by email → collapse → reopen database');
}
if (saved.meetingLinkDefault !== 'system' || saved.meetingLinkGoogleMeet !== 'inherit' || saved.screenshotWindow ||
    joined.length!==(audio ? 1 : 0) || store.library.reservations().length) {
  throw new Error('Calendar link reset, preview or cancellation failed');
}
console.log('PASS: mock calendar → subset → missing source → settings recovery → open calendar → all-day preview → open original event → app fallback → join without meeting → schedule → room hint → Escape and scroll → cancel → reset');
if (saved.meetingDetection || saved.notificationPresentation !== 'prominentPopup' || saved.reminders || saved.notifyCall) throw new Error('Lost notification choice or silently changed alerts');
console.log('PASS: meeting notifications → pause with source retained → resume across categories → cancel → save paused in Japanese → reopen');
if (saved.appLanguage !== 'ja' || saved.language !== '日本語' || saved.locale !== 'ja-JP' || saved.retentionDays !== 7 || saved.theme !== 'dark' || saved.sidebarStyle !== 'compact' || saved.textSize !== 16 ||
    !saved.menuBarEvents || saved.menuBarTitle || saved.calendar || saved.detail !== 'eventTimeline' || saved.followUp!=='steer' || saved.continueAfterRestart ||
    !saved.customRanking || saved.searchWeights.note !== 5) {
  throw new Error("Changed settings were not persisted");
}
if (!store.searchBenchmark.info()?.queries || saved.searchWeights.title !== 10) throw new Error("Ranking sample or undo was lost");
const dictionaries = new SearchDictionaries(initialRoot, searchHelper, async () => new Response(null, {status:503}));
store.searchIndex.start(dictionaries.open);
const imported = await dictionaries.user.read();
if (imported.entries !== 2 || imported.user !== Bun.SHA256.hash(dictionaryCsv,"hex") ||
  store.searchIndex.selection().user !== imported.user || await Bun.file(join(home,"dictionary-shown")).text() !== dictionaries.user.path) {
  throw new Error("The selected user dictionary did not survive reopening");
}
await store.searchIndex.query("ダリア会議");
console.log('PASS: offline dictionary list → import CSV → rebuild → cancel clear → reopen with the installed dictionary');
console.log('PASS: search ranking → English evaluation → reuse in Japanese → compare → apply → undo → clear → refresh → reopened SQLite');
if (!store.library.projects().some(project => project.name === '開発' && !project.pinned && project.appearance?.icon === 'science' && project.appearance.color === 'blue')) throw new Error('Lost project appearance or pin state');
console.log('PASS: project appearance → catalog → pin → membership → compact month → day → history → unpin → reopened SQLite');
console.log('PASS: Japanese and English search scopes → project highlight → keyboard → collapse and restore → open → back');
const [meeting] = store.library.search({query:"確認完了"}).items;
const agent = store.assistant.agents()[0];
if (agent?.avatar!=='mascot:K2' || agent.color!=='#b5e3d8') throw new Error('Lost Agent appearance');
const expectedLinks=['views/index.html','views/next.md',undefined].map(path=>agentLink({id:agent.id,path}));
if (await Bun.file(join(home,'agent-links')).text()!==JSON.stringify(expectedLinks)) throw new Error('Unexpected Agent link contents');
console.log('PASS: Agent views → register → keyboard and click → reuse detached window → copy linked document → return to current chat');
if (!agent.dreaming || agent.dreamTime!=="08:35" || "memoryReview" in saved) {
  throw new Error('Dreaming changes did not persist');
}
console.log('PASS: Agent memory → schedule daily review → reopen SQLite');
console.log('PASS: Agent panel → unread task and event → inline settings and help → cancel edits → independent width → overlay Escape → preserved draft');
console.log('PASS: Agent sidebar → gallery → blank and template drafts → cancel and restore → settings without navigation → all inbox → back and forward → read counts');
console.log('PASS: Agent profile → panel discard → cancel deletion → keyboard and context menus → rename and change mascot twice without leaving Home');
console.log('PASS: worker result → continue in chat → Agent row opens direct dialogue → back restores the worker → settle');
console.log('PASS: compact Agent creation → Command-Enter → settings → cancel edit → reopen');
console.log('PASS: bundled mascots → selection → cancel edit → switcher and inbox → package round trip → reopen');
const destinations = agent && store.preferences.agentModels(agent.id);
const automatic = destinations?.unattended;
if (audio ? automatic?.provider!=="fixture" || automatic.model!=="reasoning" || automatic.thinking!=="high" : automatic!==null) {
  throw new Error("Unexpected automation model after reopening");
}
if (audio ? destinations?.intake?.provider!=="fixture" || destinations.intake.model!=="reasoning" || destinations.intake.thinking!=="high" : destinations?.intake!==null) {
  throw new Error("Unexpected intake default after reopening");
}
const inbox = agent && store.tasks.inbox(agent.id);
const schedule = inbox?.schedules[0];
const dismissed = inbox?.tasks.find(item=>item.notice==='dismissed' && item.placement==='settled' && item.preview!=='日程案への返信が必要です');
if (agent?.workerDenied?.join() !== 'get_meeting_transcript' || inbox?.tasks.length !== (audio ? 5 : 1) ||
  dismissed?.placement !== 'settled' || !dismissed.thread ||
  store.assistant.conversations({scope:'agent',id:agent!.id},dismissed.thread).messages.length !== 10) {
  throw new Error('Task replies did not persist to the same conversation');
}
console.log('PASS: worker tools → bulk suspension → wildcard locks → individual change → scoped task consent → reopened SQLite');
if (audio) console.log('PASS: task chat → inherited approval → tool restrictions refreshed');
if (audio) {
  const target={scope:'agent',id:agent.id} as const;
  const turns=store.assistant.threads(target).flatMap(row=>store.assistant.conversations(target,row.id).messages.filter(item=>item.agentTurn));
  const events=store.tasks.events({agent:agent.id,filter:'meetings'}).events.filter(item=>item.title==='合図のテスト会議');
  if (store.library.search({query:'合図のテスト会議'}).items.length!==2) throw new Error('Signal meeting not restored');
  if (turns.map(item=>item.agentTurn).join()!=='greeting,notice' || events.length!==3 || events.some(item=>!item.handled)) throw new Error('Lost agent turns or event decisions');
  if (store.assistant.turns.greeting()) throw new Error('Unexpected pending Agent introduction after restart');
  console.log('PASS: deferred opt-in introduction → resume or cancel → detached notification → related task → approved range → close one signal → cancel and close the other locally → reopen');
  const suggestion=inbox.tasks.find(item=>item.preview==='日程案への返信が必要です');
  if (!suggestion?.seen || suggestion.notice!=='dismissed' || suggestion.hasIntakeLink || store.tasks.intake.list(agent.id).length ||
    await Bun.file(join(home,'intake-opened')).text()!=='https://mail.google.com/mail/u/0/#all/abc123') throw new Error('Unexpected persisted intake state');
  console.log('PASS: shared intake model → natural language and filters → paused save → change effort → resume → reopen');
  console.log('PASS: intake scope → check → history → deduplication → original link → dismissal → delete → reopen');
  console.log('PASS: packaged intake → redacted archive → explicit assignment → unlink → paused replacement → previous sources');
  const worker = inbox.tasks.find(item=>item.prompt==='持ち物を整理');
  const helpers=store.assistant.threads(target).flatMap(thread=>store.delegations.list(thread.id).items);
  const anchored=store.assistant.threads(target).flatMap(thread=>store.assistant.conversations(target,thread.id).messages)
    .flatMap(message=>message.helpers?.map(item=>({item,reply:message.body,work:message.work?.[0]})) ?? []);
  if (helpers.length!==1 || helpers[0]?.delivery!=='notified' || helpers[0].summary!=='乗車時刻を確認しましょう' ||
    !helpers[0].started || !helpers[0].finished || helpers[0].finished<helpers[0].started || anchored.length!==1 ||
    anchored[0]?.reply!=='点検は続いています' || anchored[0].item.id!==helpers[0].id || anchored[0].item.finished!==helpers[0].finished ||
    store.delegations.next(true,[])) throw new Error('Lost or redelivered helper result');
  console.log('PASS: isolated helper → question to reply → local request and answer pages → reopen with original time, no duplicate');
  console.log('PASS: helper history → expand under parent → keyboard and focus → exclude from search → return to draft');
  if (anchored[0]?.work?.duration===undefined || anchored[0].work.count!==1 || anchored[0].work.status!=='answered') throw new Error('Lost agent activity');
  console.log('PASS: live work → review → safe details → folded answer → time, guide and delegated search persisted');
  const items=store.tasks.items.list({agent:agent.id,resolved:true}).items;
  if (items.length!==4 || !items.some(item=>item.answer==='9時に出発') || !items.some(item=>item.kind==='suggestion' && item.status==='dismissed') ||
    store.tasks.signals.list(agent.id,0,20).length || !store.tasks.events({agent:agent.id,filter:'replies'}).events[0]?.handled) throw new Error('Lost inbox answers');
  console.log('PASS: independent inbox → suggested choice → IME → draft → answer → dismiss → acknowledge → reviewed sharing → close → reopen');
  const forwarded=inbox.tasks.find(item=>item.prompt==='出発時刻を整理');
  if (!forwarded?.seen || forwarded.preview!=='列車は9時発です' || forwarded.searchGrant || !store.tasks.supervision.tracks(forwarded.id)) throw new Error('Lost forwarded request');
  console.log('PASS: suggestion acceptance → select only the train answer → approve → isolated worker result → reopen');
  if (!worker?.seen || !worker.thread || !store.tasks.supervision.tracks(worker.id)) throw new Error('Missing supervised report');
  if (worker.queued?.length || store.tasks.history(worker)?.map(item=>item.body).join()!=='持ち物を整理,日帰りです,必要なものは筆記用具です') throw new Error('Unexpected follow-up history');
  console.log('PASS: stop waiting → steer current worker → queue next request → cancel in inbox → reopen');
  console.log('PASS: dispatch → approved wait during the parent turn → countdown → matching run status without body');
  if (worker.resolution!=='dismissed' || store.tasks.supervision.target(agent.id,worker.thread).name!=='出張準備') throw new Error('Lost task resolution or name');
  console.log('PASS: search by result → share metadata → rename → finish → resolved inbox → reopen → dismiss → SQLite');
  if (!agent.smartRouting || worker.executionModel?.model!=='worker' || worker.executionModel.thinking!=='medium') throw new Error('Lost worker routing');
  console.log('PASS: routing toggle → chat → suggested model and effort → approval → task → report → read state → inbox');
}
if (store.assistant.agents().length !== 1 || !agent?.soul.includes('確認事項') || !schedule || schedule.prompt !== '変更済み' || schedule.enabled || store.tasks.counts().total) {
  throw new Error('Agent edits, schedule or read state did not persist');
}
if (inbox?.schedules.length !== 1 || inbox.reminders.length !== 0 || store.assistant.home(agent.id).review().body !== '- [x] 宿題を整理') {
  throw new Error('List edits should survive removing a schedule');
}
console.log('PASS: Agent template → Markdown → worker tools → inbox → settle/restore → follow-up → IME → suggestion → report → dismissal → paused schedule → package export/review/import → calendar signals → removal → checklist → reopened SQLite and Markdown');
const expectedSummary=audio ? "# 要約\n画像なしで生成" : "# 要約";
if (store.library.search({query:"動作確認"}).items.length!==2 || store.assistant.agents()[0]?.name !== "記録係" || store.assistant.agents()[0]?.skills.length!==2 || meeting?.title !== "動作確認" || store.documents.read({id:meeting.id,kind:"summary"}).body !== expectedSummary ||
    !store.documents.read({id:meeting.id,kind:"canvas"}).body.includes("canvas/v1")) throw new Error(`UI smoke failed: ${home}`);
const summary=store.documents.read({id:meeting.id,kind:"summary"});
const first={id:meeting.id,current:summary.current!,revision:summary.history.at(-1)!.id};
const exported=store.summaryExports.destination(first);
const folder=await realpath(home);
const initialPath=join(folder,"Summary-動作確認.md");
const readExport=(name:string)=>Bun.file(join(home,name)).text();
if (exported?.path!==join(folder,"Summary-動作確認 2.md") || await Bun.file(exported.path).text()!=="# 要約" ||
  await Bun.file(initialPath).text()!=="# 要約" || await readExport("finder-summary")!==initialPath ||
  await readExport("obsidian-summary")!==initialPath || await readExport("plain-summary")!=="# 要約") throw new Error("Wrong summary file or destination");
for (const [name,tag] of [["docs-summary","<h1"],["slack-summary","<strong>"]]) {
  const copy=JSON.parse(await readExport(name));
  if (copy.markdown!=="# 要約" || !copy.html.includes(tag)) throw new Error("Unexpected formatted summary copy");
}
console.log('PASS: summary menu → Markdown, Docs and Slack clipboard fixtures → save → mock Finder and Obsidian → forget → second file → reopened SQLite');
const generations=store.backups.list();
if (saved.backupLocation!=="mac" || audio && await readExport("storage-disconnected")!==JSON.stringify(generations)) throw new Error("Storage generation or selection changed");
console.log(audio ? 'PASS: configure storage → cancel → send copy → review → cancel permanent deletion → disconnect → retain both copies' : 'PASS: storage locations → disconnected workspace → return to Mac backups');
if (generations.length!==1 || !(await Bun.file(join(home,`${generations[0]}.tar.gz`)).exists()) ||
    basename(await readExport("backup-folder"))!==generations[0]) throw new Error("Backup export or retained generation missing");
console.log('PASS: local backup → verified counts → cancel → mock Finder → export → reopen archive → restore a copy → retained original');
if (!audio) console.log('PASS: meeting actions → select page → project preview → move → clear → cancel trash → trash → restore both → reopened SQLite');
if (!audio) console.log('PASS: batch activity → one failure → cancel remaining → return to failed summary → dismiss batch');
if (audio) {
  await checkRecoveredAudio(store);
  console.log('PASS: live draft → hold scroll on append → earlier and later pages → resume and follow → restore synthetic recording');
  console.log(`PASS: shared automatic draft and captions → off → automatic → ${bilingual ? 'English → ' : ''}Japanese`);
  if (await Bun.file(join(home,'capture-stopped')).text() !== '3') throw new Error('Unexpected mock window capture count');
  const conference=store.details(joined[0]!.id);
  if (await Bun.file(join(home,'followed')).text()!=='mock' || store.library.metadata(joined[0]!.id).event?.event!=='test' ||
      conference.recordings.length!==1 || !conference.recordings[0].audio || conference.recordings[0].revisions.length!==2 ||
      !conference.recordings[0].revisions.every(revision=>store.lines(joined[0]!.id,revision.id).lines.some(line=>line.text.includes('こんにちは')))) {
    throw new Error('Missing linked recording or transcript');
  }
  console.log('PASS: join scope → mock conference window → stop capture only → synthetic captions → linked recording and both transcripts after reopen');
  console.log('PASS: mock window failure → retry → stop from main without stopping audio');
  if (store.shots(meeting.id).length!==3 || saved.summaryImages || store.documents.read({id:meeting.id,kind:"summary"}).history.length!==3) throw new Error('Unexpected review persistence');
  console.log('PASS: summary with screenshots → text only');
  console.log('PASS: summary activity → home during generation → return to summary → writing → save → cancel next run → dismiss without saving');
  const [analyzed,edited,untouched]=store.shots(meeting.id);
  if (saved.analyzeCaptures || analyzed.analysis || analyzed.processing || analyzed.caption || !analyzed.recognized ||
      !store.imageText(meeting.id,analyzed.id).includes("DAHLIA")) throw new Error('Unexpected screenshot analysis persistence');
  console.log('PASS: synthetic JPEG → Apple Vision OCR → no generated caption → reopen');
  if (edited.caption !== '資料Ａ 経過' || untouched.caption !== '資料Ｂ 経過') throw new Error('Lost image search text');
  console.log('PASS: individual image search → expand two results in one meeting → back and forward → reopened captions');
  if (edited.version!==2 || edited.crop || !edited.recognized || untouched.version!==0 ||
      !Buffer.from(store.imageBytes(meeting.id,edited.id)).equals(store.imageBytes(meeting.id,edited.id,true))) throw new Error('Unexpected saved crop or OCR version');
  console.log('PASS: image menu → corner keys → reset → cancel → move → crop and OCR → cancel restore → restore original → reopened SQLite');
  const [recording] = store.details(meeting.id).recordings;
  if (!recording?.audio || recording.interrupted || recording.failure || store.recordings.transcriptions.pending(0).items.length ||
      recording.revisions.length!==2 || recording.revisions[0].live ||
      !recording.revisions[1].live || !recording.revisions.every(revision=>store.lines(meeting.id,revision.id).lines.some(line=>line.text.includes('こんにちは')))) {
    throw new Error(`Invalid persisted transcript: ${home}`);
  }
  console.log('PASS: synthetic input → background recording → Canvas dismissal → sidebar stop → simulated stall → dismiss → manual retry → live + batch revisions → approved mock Docs export → reopened SQLite');
}
store.close();
for (const name of ["full","part"]) {
  const bitmap=join(home,name+".bmp");
  const decoded=Bun.spawnSync(["/usr/bin/sips","-s","format","bmp",join(home,name+".png"),"--out",bitmap]);
  if (decoded.exitCode!==0 || !(await Bun.file(bitmap).exists())) throw new Error(`Invalid Canvas image: ${home} ${decoded.stderr}`);
  const pixels=await Bun.file(bitmap).bytes();
  if (pixels.subarray(128).filter(value=>value>0 && value<190).length<100) throw new Error(`Empty Canvas image: ${home}`);
}
await rm(home,{recursive:true,force:true});
console.log("PASS: WebView → navigation, scoped errors, meeting, summary, Canvas and cropped PNG, chat draft, Agent, settings, backup/restore, notes → reopened SQLite");
console.log("PASS: Empty Canvas window → rename → diagram → preserve layout → cancel deletion → delete history → recreate");
if (audio) console.log("PASS: Meeting draft → create in new chat → mock model → canvas link → draft retained");
