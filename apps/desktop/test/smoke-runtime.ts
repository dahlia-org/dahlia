declare global {
  interface Window {
    smokeBot:{views:()=>void;detach:()=>Promise<void>;copy:()=>Promise<void>};
  }
}

import { join } from "node:path";

export async function instrumentSmoke(resources: string, home: string) {
  const assets = join(resources, "views/main/assets");
  const entry = /([\w$]+)\.request\.workspaceId\(\{\}\)/;
  for await (const name of new Bun.Glob("index-*.js").scan(assets)) {
    const view = Bun.file(join(assets, name));
    const source = await view.text();
    if (!entry.test(source)) continue;
    // Exercise view and detached-window fixtures without adding controls to the Bot header.
    const heading=/place:([\w$]+),visit:([\w$]+),shelf:([\w$]+),dock:/;
    if (!heading.test(source)) throw new Error("Agent navigation fixture not found");
    await Bun.write(view, source.replace(entry, "(window.smokeTrace=data=>$1.request.smokeTrace(data),window.smokeRequests=$1.request,$&)")
      .replace(heading, `place:(window.smokeBot={
        views:()=>$2({page:"ai",agent:$1.agent,section:"views"}),
        detach:()=>window.smokeRequests.openChatWindow({...$3.target,thread:$3.agentThread}),
        copy:()=>window.smokeRequests.copyAgentLink({id:$1.agent})
      },$1),visit:$2,shelf:$3,dock:`));
    const main = await Bun.file(join(resources, "bun/index.js")).text();
    const handler = "workspaceId: () => store.workspace,";
    if (!main.includes(handler)) throw new Error("Smoke RPC handler not found");
    const packageSetup = "var packages = agentPackages({";
    if (!main.includes(packageSetup)) throw new Error("Smoke package service not found");
    const appSetup = "var meetingApps = meetingApplications(nativeHelper);";
    if (!main.includes(appSetup)) throw new Error("Smoke meeting application service not found");
    const directory = "calendarDirectory(() => store.preferences.read(), () => macCalendars(nativeHelper), openCalendarApplication)";
    if (main.split(directory).length!==2) throw new Error("Smoke calendar directory handler not found");
    const writer = "var calendarWriter = appleCalendarWriter(nativeHelper);";
    if (main.split(writer).length!==2) throw new Error("Cannot isolate the calendar writer");
    const assistant=/var assistant = new Assistant\(store, ([\w$]+), ([\w$]+),/;
    if (!assistant.test(main)) throw new Error("Cannot isolate the assistant provider");
    if (main.includes("new CaptureAnalysis(")) throw new Error("Screenshot uploads must be disabled");
    const resume="assistant.recovery.start();";
    if (main.split(resume).length!==2) throw new Error("Cannot isolate chat recovery");
    const availability="agentTurnAvailable: () => ";
    if (main.split(availability).length!==2) throw new Error("Cannot control the start of Agent turns");
    const opener="open: exports_Utils.openExternal";
    if (main.split(opener).length!==2) throw new Error("Cannot isolate the intake link opener");
    const clipboard=/const copyChatText = \(\{ text(?:: [\w$]+)? \}\) => exports_Utils\.clipboardWriteText\([\w$]+\);/;
    if (main.split(clipboard).length!==2) throw new Error("Cannot isolate the chat clipboard");
    const agentClipboard=/exports_Utils\.clipboardWriteText\(agentLink\(([\w$]+)\)\);/;
    if (main.match(new RegExp(agentClipboard,"g"))?.length!==1) throw new Error("Cannot isolate the Agent link clipboard");
    const diagnosticClipboard = /(var localLog = diagnosticLog\(diagnosticFile\(\w+\), )exports_Utils\.clipboardWriteText\);/;
    if ((main.match(new RegExp(diagnosticClipboard,"g")) ?? []).length !== 1) throw new Error("Cannot isolate the log clipboard");
    const autoSetup="summaryDriveJobs(driveFiles,";
    if (main.split(autoSetup).length!==2) throw new Error("Cannot isolate automatic Drive exports");
    const exportsSetup="var fileRequests = exportRequests({";
    if (main.split(exportsSetup).length!==2) throw new Error("Cannot isolate export dialogs and file launches");
    const backupSetup="var backups = backupRequests({";
    if (main.split(backupSetup).length!==2) throw new Error("Cannot isolate backup dialogs");
    const fileSetup="var chatFiles = chatFileAccess({";
    const mcpOpener="openMcpPage: exports_Utils.openExternal,";
    if (main.split(mcpOpener).length!==2) throw new Error("Cannot isolate MCP browser requests");
    if (main.split(fileSetup).length!==2) throw new Error("Cannot isolate chat file dialogs");
    const pluginSetup = /pluginDownloader\([\w$]+\("bun"\), [\w$]+\.registry\)/;
    const webSetup = "var web = webAccess({";
    if (main.split(webSetup).length !== 2) throw new Error("Cannot isolate Web tool installation");
    if (main.split(pluginSetup).length!==2) throw new Error("Cannot isolate plugin downloads");
    const dictionaries = /new SearchDictionaries\([\w$]+, [\w$]+\("DahliaSearch"\)\)/;
    const dictionarySetup = "var dictionaries = dictionaryRequests({";
    if (main.split(dictionaries).length !== 2 || main.split(dictionarySetup).length !== 2) {
      throw new Error("Cannot isolate dictionary downloads and file dialogs");
    }
    const isolated=main.replace(writer,"var calendarWriter = smokeWriter();").replace(assistant,"var smokeProvider = $1, smokeChanged = $2, smokeHoldAgentTurns = false;\n$&")
      .replace(availability,`${availability}!smokeHoldAgentTurns && `)
      .replace(dictionaries, match => `${match.slice(0, -1)}, async () => new Response(null, {status:503}))`)
      .replace(dictionarySetup, "var dictionaries = smokeDictionaries({")
      .replace(autoSetup,'summaryDriveJobs({...driveFiles,drive:async()=>{throw new Error("Unexpected automatic export");}},')
      .replace(exportsSetup,"var fileRequests = smokeExports({")
      .replace(backupSetup,"var backups = smokeBackups({")
      .replace(fileSetup,"var chatFiles = smokeFiles({")
      .replace(mcpOpener,`openMcpPage: url => { smokeWrite('mcp-opened',url); return true; },`)
      .replace(webSetup, `function smokeWeb(services) {
        let installed = false;
        return webAccess({...services, node: async () => 'fixture', packages: {
          installed: async () => installed,
          install: async () => { installed = true; },
          remove: async () => { installed = false; },
          entry: async () => 'fixture',
        }, open: async () => { throw new Error('Unexpected external Web access'); }});
      } var web = smokeWeb({`)
      .replace(pluginSetup, `async source => {
        if (source.name !== 'meeting-tools') throw new Error('Unexpected plugin source');
        return {name:source.name,version:'1.2.0',resources:[{kind:'prompt',name:'minutes',description:'議事録',body:'決定と期限を整理'}]};
      }`)
      .replace(clipboard,"const copyChatText = ({ text }) => smokeCopyChat(text);")
      .replace(agentClipboard,"smokeCopyAgentLink(agentLink($1));")
      .replace(diagnosticClipboard,"$1text => smokeWrite('diagnostic-copy', text));")
      .replace(resume,"function resumeSmokeChats() { assistant.recovery.start(); }")
      .replace(opener,"open: url => { smokeWrite('intake-opened',url); return true; }");
    if (isolated.includes("appleCalendarWriter(nativeHelper)")) throw new Error("Unexpected native writer");
    return isolated.replace(directory, `calendarDirectory(() => store.preferences.read(), async () => smokeCalendars(), async provider => {
      if (provider !== 'mac') throw new Error('Unexpected calendar application');
      smokeWrite('calendar-app',provider);
      return true;
    })`).replace(appSetup, `var meetingApps = {
      list: async () => [{id:'test.browser',name:'Fixture Browser'},
        {id:'test.meet',name:'Google Meet (PWA)',service:'googleMeet'},
        {id:'us.zoom.xos',name:'Zoom',service:'zoom'}],
      open: async () => { throw new Error('Unexpected external launch'); },
      follow: (url, apps) => async (signal, select) => {
        if (!process.env.DAHLIA_TEST_JA_CAF || url!==smokeEvent.url || apps.join()!=='test.meet,test.browser') throw new Error('Unexpected meeting window');
        select(null);
        await Bun.sleep(150);
        signal.throwIfAborted();
        select({id:42,pid:120});
        smokeWrite('followed','mock');
      }
    };`).replace(packageSetup, `let smokePackagePath;
      function smokePackages(services) {
        return agentPackages({...services, chooseSource:async () => smokePackagePath,
          chooseDirectory:async () => ${JSON.stringify(home)}, show:path => { smokePackagePath = path; }});
      }
      var packages = smokePackages({`).replace(handler, `${handler}
      smokeTrace: ({step, failure, seedSummary, reviseReference, summaryImages, releaseSummary, batchFixture, reviewFixture, captureAnalysis, saveFailure, recordingSignals, speech, referenceImage, hideShots, trashReference, changeLabels, newMeeting, newChat, detachDraft, readCaptions, recoverInputs, openAgentLink, holdAgentTurns}) => {
        if (reviewFixture!==undefined) toggleReviewFixture(reviewFixture);
        if (holdAgentTurns!==undefined) smokeHoldAgentTurns=holdAgentTurns;
        if (openAgentLink) links.openAgentLink({href:smokeAgentLinks.at(-1)});
        if (newMeeting) rpc.send.openMeeting({start:false});
        if (newChat) void menu.select('chat');
        if (detachDraft) {
          const target={scope:'personal',id:''};
          const draft=drafts.requests.chatDraftMarkers(target).find(row=>row.temporary);
          if (!draft) throw Error('Missing temporary chat draft');
          chats.requests.openChatWindow({...target,thread:draft.thread});
        }
        if (readCaptions) return meetings.captions(meetings.active?.recording).mic ?? '';
        if (recoverInputs) {
          store.preferences.save({...store.preferences.read(),source:'both'});
          showMeeting(undefined,true);
        }
        if (seedSummary) return seedSummaryDocument(seedSummary);
        if (referenceImage) seedReferenceMeeting(referenceImage);
        if (step==="release-linked-save") releaseLinkedSave();
        if (step==="hold-file-failure") failedSave=Promise.withResolvers();
        if (step==="release-file-failure") failedSave.resolve();
        if (trashReference) {
          const {id}=store.library.search({query:"画像資料照合"}).items[0];
          store.library.organize({id,trashed:true});
          smokeChanged({kind:"meeting",id});
        }
        if (hideShots!==undefined) {
          const {id}=store.library.search({query:"画像資料照合"}).items[0];
          const shot=store.shots(id).find(item=>item.created===2);
          store.documents.annotate({id,shot:shot.id,hidden:hideShots,caption:""});
          smokeChanged({kind:"content",id});
        }
        if (reviseReference) reviseReferenceSummary(reviseReference);
        if (changeLabels) updateReferenceLabels();
        if (speech) changeSmokeSpeech(speech);
        if (saveFailure!==undefined) smokeSaveFailure=saveFailure;
        if (summaryImages) seedSummaryImages(summaryImages);
        if (releaseSummary) summaryGates[releaseSummary].resolve();
        if (batchFixture!==undefined) toggleBatchFixture(batchFixture);
        if (captureAnalysis) seedCaptureAnalysis();
        if (recordingSignals) seedRecordingSignals();
        if (failure) { smokeWrite('failure', failure); exports_Utils.quit(); }
        else smokeWrite('step', step);
      },`)+`
      function smokeFiles(services) {
        const folder = ${JSON.stringify(join(home,"Documents"))};
        return chatFileAccess({...services, choose: async working => working ? folder : folder + '/readonly.md'});
      }
      function smokeBackups(services) {
        const destination=${JSON.stringify(home)};
        return backupRequests({...services, chooseDirectory:async()=>[destination],
          choose:async()=>destination+'/'+services.local.list()[0]+'.tar.gz',
          show:path=>smokeWrite('backup-folder', path),trash:()=>{throw new Error('Unexpected backup removal');}});
      }
      function smokeDictionaries(services) {
        return dictionaryRequests({...services, choose:async()=>${JSON.stringify(join(home,"dictionary.csv"))},
          show:path=>smokeWrite('dictionary-shown',path)});
      }
      var releaseLinkedSave,failedSave;
      function smokeExports(services) {
        let signedIn=false, saveCount=0;
        const api=exportRequests({...services,
          driveAccount:async()=>{if (!signedIn) throw new Error("gcloud の認証情報と Google Drive の書き込み権限を確認してください。");return "fixture@example.invalid";},
          loginDrive:async()=>{signedIn=true;},
          drive:async()=>({email:"fixture@example.invalid",upload:async(title,html,images,readTranscript)=>{
            if (readTranscript?.()!=="00:00:01 マイク テスト用の発話" || html.includes("テスト用の発話")) throw new Error("Invalid Drive transcript");
            if (!html.includes('<pre><code class="language-mermaid">') || !html.includes('flowchart TD\\nA[未完了')) throw new Error("Invalid Mermaid fallback");
            if (images!==2 || !html.includes('src="data:image/png;base64,iVBOR') || html.includes('flowchart LR') ||
                !html.includes('src="data:image/jpeg;base64,') || html.includes('dahlia://images/')) throw new Error("Invalid Drive images");
            return {href:"https://docs.google.com/document/d/fixture/edit",verified:++saveCount===2,transcriptVerified:true};
          }}),
          chooseDirectory:async()=>[${JSON.stringify(home)}],
          showItemInFolder:path=>smokeWrite('finder-summary',path),
          openInObsidian:async path=>{smokeWrite('obsidian-summary',path);return true;},
          clipboardWriteText:text=>smokeWrite('plain-summary',text),
          copySummary:({html,markdown})=>smokeWrite(html.includes('<strong>')?'slack-summary':'docs-summary',JSON.stringify({html,markdown})),
        });
        return {...api,saveSummaryFile:async target=>{
          if (failedSave) {
            await failedSave.promise;
            failedSave=undefined;
            throw new Error("保存先が変わりました。要約を開き直してください。");
          }
          if (target.referenceImages) {
            const paused=new Promise(resolve=>{releaseLinkedSave=resolve;});
            const preview=await api.previewSummaryDrive(target);
            api.uploadSummaryDrive({...target,...preview});
            await paused;
          }
          return api.saveSummaryFile(target);
        }};
      }`;
  }
  throw new Error("Smoke renderer entry not found");
}

export async function launchSmoke(app: string, home: string, fixture: string, timeout: number) {
  const cwd = join(app, "Contents/MacOS");
  const launcher = Bun.spawn([join(cwd, "launcher")], {
    cwd, env: {...process.env, HOME: home, DAHLIA_TEST_JA_CAF: fixture, DAHLIA_TEST_INTERRUPT_SYSTEM: fixture ? "1" : undefined},
    stdout: "inherit", stderr: "inherit",
  });
  const read = (name: string) => Bun.file(join(home, name)).text().catch(() => "");
  const watchdog = setTimeout(async () => {
    const child = Number(await read("pid"));
    if (!Number.isSafeInteger(child) || child <= 1 || launcher.exitCode !== null) return;
    const parent = Bun.spawnSync(["/bin/ps", "-p", String(child), "-o", "ppid="]);
    if (Number(parent.stdout.toString()) === launcher.pid && launcher.exitCode === null) process.kill(child, "SIGKILL");
  }, timeout + 75000);
  const exit = await launcher.exited.finally(() => clearTimeout(watchdog));
  const failure = await read("failure");
  if (failure || exit !== 0 || !await Bun.file(join(home, "part.png")).exists()) {
    throw new Error(`${failure || `Smoke incomplete (exit ${exit})`}: ${home} ${await read("marker")} ${await read("step")}`);
  }
}
