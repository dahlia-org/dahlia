import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { Assistant } from "../src/main/assistant";
import { Meetings } from "../src/main/meetings";
import { summaryDriveJobs, driveShutdown, summaryExportRequests } from "../src/main/summary-export";
import { Media } from "../src/platform/media";
import { summaryDrive, summaryDriveAccount } from "../src/platform/summary-drive";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { waitFor } from "./fixtures/meetings";

const email="fixture@example.invalid";
const href="https://docs.google.com/document/d/fixture/edit";

function status(drive:ReturnType<typeof summaryDriveJobs>,store:LibraryFixture["store"],id:string) {
  return drive.state(id)?.[store.documents.read({id,kind:"summary"}).currentVersion!];
}

function setup({store}:LibraryFixture) {
  const {provider,errors}=assistantService(store,async()=>"決定事項");
  const uploads:{html:string;transcript?:string}[]=[];
  const adc={email};
  const drive=summaryDriveJobs({store,png:async data=>data,drive:async()=>({
    email:adc.email,upload:async(_title,html,_images,read)=>{
      uploads.push({html,transcript:read?.()});
      return {href,verified:true,transcriptVerified:!!read};
    },
  })},()=>{});
  const media=new Media("unused");
  const assistant=new Assistant(store,provider,()=>{},{errors,media,summarySaved:drive.start});
  return {assistant,media,errors,uploads,adc,drive,provider};
}

test("stop recording, transcribe, save the summary and export it with finalized speech once",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {assistant,media,errors,drive,uploads}=setup(fixture);
  expect(store.preferences.read().summaryDriveEmail).toBe("");
  store.preferences.save({...store.preferences.read(),source:"mic",autoTranscribe:true,autoSummary:true,summaryDriveEmail:email});
  media.record=async(directory,_,events)=>{
    await new Promise<void>(resolve=>events.ready(resolve));
    writeFileSync(join(directory,"speech.ndjson"),'{"count":0}\n');
    writeFileSync(join(directory,"mic.caf"),"audio");
    writeFileSync(join(directory,"mic.start"),"0");
  };
  media.transcribe=async()=>[{source:"mic",startMs:1000,endMs:1200,text:"承認しました"}];
  const app=new Meetings(store,media,()=>{},{errors,transcribed:(key,settings)=>assistant.afterTranscript(key,settings)});
  app.record(id);
  app.stop(app.active!.recording);
  await waitFor(()=>status(drive,store,id)?.pending,false);
  expect(errors.list(id)).toEqual([]);
  const page=store.documents.read({id,kind:"summary"});
  expect(page.body).toBe("決定事項");
  expect(status(drive,store,id)).toMatchObject({result:{href,verified:true,transcriptVerified:true}});
  await drive.start(id,page.current!,email,status(drive,store,id)!.runId,store.preferences.summaryDriveRevision);
  expect(uploads).toHaveLength(1);
  expect(uploads[0]?.html).toContain("決定事項");
  expect(uploads[0]?.html).not.toContain("予算");
  expect(uploads[0]?.transcript).toBe("00:00:01 マイク 承認しました");
  expect(fixture.reopen().preferences.read().summaryDriveEmail).toBe(email);
});

test("changing the ADC account blocks an automatic export without failing generation",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {assistant,drive,uploads,adc,provider}=setup(fixture);
  const api=assistant.requests(()=>{});
  const generate=()=>api.generate({id,operation:"summary",prompt:"",base:store.documents.current({id,kind:"summary"})});
  await generate();
  expect(drive.state(id)).toBeUndefined();
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  adc.email="other@example.invalid";
  await generate();
  await waitFor(()=>drive.busy,false);
  expect(status(drive,store,id)?.error).toContain("Google アカウント");
  expect(store.documents.read({id,kind:"summary"}).body).toBe("決定事項");
  expect(uploads).toHaveLength(0);
  adc.email=email;
  provider.complete=async()=>{throw new Error("offline");};
  await expect(Promise.resolve(generate())).rejects.toThrow("offline");
  expect(uploads).toHaveLength(0);
  provider.complete=async()=>"決定事項";
  const previous=status(drive,store,id)!;
  const version=store.documents.current({id,kind:"summary"});
  await generate();
  await waitFor(()=>drive.busy,false);
  expect(store.documents.current({id,kind:"summary"})).toBe(version);
  expect(status(drive,store,id)?.runId).not.toBe(previous.runId);
  expect(uploads).toHaveLength(1);
  expect(status(drive,store,id)?.result?.href).toBe(href);
  provider.complete=async()=>"再生成";
  await generate();
  await waitFor(()=>drive.busy,false);
  expect(uploads).toHaveLength(2);
  expect(uploads[1]?.html).toContain("再生成");
  expect(status(drive,store,id)?.error).toBeUndefined();
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:""});
  await generate();
  expect(status(drive,store,id)?.href).toBe(href);
  expect(uploads).toHaveLength(2);
});

test("opt-in does not apply retroactively and opting out during preparation blocks sending",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {assistant,drive,uploads}=setup(fixture);
  const initial=store.preferences.recording();
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  assistant.afterTranscript(id,initial);
  await waitFor(()=>assistant.busy,false);
  const current=store.documents.current({id,kind:"summary"})!;
  expect(current).toBeTruthy();
  expect(drive.state(id)).toBeUndefined();
  const saving=drive.start(id,current,email,"running",store.preferences.summaryDriveRevision);
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:""});
  await saving;
  expect(status(drive,store,id)?.error).toContain("自動保存設定");
  expect(uploads).toEqual([]);
});

test("ADC check requires Drive creation scope, checks identity and makes no write",async()=>{
  for (const scope of ["drive.readonly","drive.file","drive"]) {
    const urls:string[]=[];
    const result=summaryDriveAccount(async()=>({token:"fixture",project:"fixture"}),async(url,init)=>{
      urls.push(url);
      if (url.endsWith("/tokeninfo")) {
        expect(String(init.body)).toBe("access_token=fixture");
        expect(init.redirect).toBe("error");
        return Response.json({scope:"openid https://www.googleapis.com/auth/"+scope});
      }
      expect(url).toContain("/about?");
      return Response.json({user:{emailAddress:email}});
    });
    if (scope==="drive.readonly") await expect(result).rejects.toThrow("書き込み権限");
    else expect(await result).toBe(email);
    expect(urls).toHaveLength(scope==="drive.readonly" ? 1 : 2);
  }
});

test("Drive sign-in passes the selected OAuth client to gcloud only after confirmation",async()=>{
  using fixture=new LibraryFixture();
  const client=join(fixture.root,"OAuth, デスクトップ.json");
  const log=join(fixture.root,"args");
  writeFileSync(join(fixture.root,"gcloud"),'#!/bin/sh\nprintf "%s\\n" "$@" >> "$LOG"\n',{mode:0o700});
  const child=Bun.spawn([process.execPath,"-e",`
    import {loginSummaryDrive} from "./src/platform/summary-drive";
    const controller=new AbortController();
    await loginSummaryDrive(controller.signal,Date.now()+60_000,async()=>undefined).catch(()=>{});
    await loginSummaryDrive(controller.signal,Date.now()+10,async()=>{Bun.sleepSync(20);return process.env.CLIENT;}).catch(()=>{});
    await loginSummaryDrive(controller.signal,Date.now()+60_000,async()=>process.env.CLIENT);
    await loginSummaryDrive(controller.signal,Date.now()+60_000,async()=>{controller.abort();return process.env.CLIENT;}).catch(()=>{});
  `],{cwd:join(import.meta.dir,".."),env:{PATH:fixture.root,LOG:log,CLIENT:client},stderr:"pipe"});
  expect(await child.exited,await new Response(child.stderr).text()).toBe(0);
  const args=(await Bun.file(log).text()).trim().split("\n");
  expect(args.slice(0,5)).toEqual(["auth","application-default","login","--quiet","--client-id-file="+client]);
  expect(args).toHaveLength(6);
  expect(args[5]!.slice("--scopes=".length).split(",")).toContain("https://www.googleapis.com/auth/drive.file");
});

test("the Settings deadline aborts a pending picker before late selection can start gcloud",async()=>{
  using fixture=new LibraryFixture();
  let started=false,verified=false;
  const api=summaryExportRequests({store:fixture.store,png:async data=>data,
    chooseDirectory:async()=>[],showItemInFolder:()=>{},openInObsidian:async()=>false,
    driveAccount:async()=>{verified=true;return email;},
    loginDrive:async signal=>{
      started=true;
      await new Promise<void>(resolve=>signal.addEventListener("abort",()=>resolve(),{once:true}));
      signal.throwIfAborted();
    },
  });
  await expect(Promise.resolve(api.summaryDriveAccount({loginUntil:Date.now()-1}))).rejects.toThrow("時間切れ");
  expect(started).toBeFalse();
  await expect(Promise.resolve(api.summaryDriveAccount({loginUntil:Date.now()+50}))).rejects.toThrow("時間切れ");
  expect(started).toBeTrue();
  expect(verified).toBeFalse();
  expect(await api.summaryDriveAccount({})).toBe(email);
});

test("checking ADC never signs in implicitly and an interactive sign-in can be cancelled",async()=>{
  using fixture=new LibraryFixture();
  let logins=0;
  const api=summaryExportRequests({store:fixture.store,png:async data=>data,
    chooseDirectory:async()=>[],showItemInFolder:()=>{},openInObsidian:async()=>false,
    driveAccount:async()=>email,loginDrive:signal=>new Promise((_,reject)=>{
      logins++;
      signal.addEventListener("abort",()=>reject(new Error("cancelled")));
    }),
  });
  expect(await api.summaryDriveAccount({})).toBe(email);
  expect(logins).toBe(0);
  const login=api.summaryDriveAccount({loginUntil:Date.now()+60_000});
  await expect(Promise.resolve(api.summaryDriveAccount({loginUntil:Date.now()+60_000}))).rejects.toThrow("認証中");
  await api.cancelSummaryDriveLogin({});
  await expect(Promise.resolve(login)).rejects.toThrow("cancelled");
  expect(logins).toBe(1);
});

test("a queued summary rechecks consent before using gcloud",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const save=(id:string)=>store.documents.save({id,kind:"summary",base:null,body:"内容"}).current!;
  const gate=Promise.withResolvers<void>();
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  let calls=0;
  const drive=summaryDriveJobs({store,png:async data=>data,drive:async()=>{
    calls++;
    return {email,upload:async()=>{await gate.promise;return {href,verified:true};}};
  }},()=>{});
  const first=drive.start(id,save(id),email,"first",store.preferences.summaryDriveRevision);
  const second=drive.start(other,save(other),email,"second",store.preferences.summaryDriveRevision);
  await Bun.sleep(0);
  expect(calls).toBe(1);
  expect(status(drive,store,other)?.pending).toBe(true);
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:""});
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  gate.resolve();
  await Promise.all([first,second]);
  expect(calls).toBe(1);
  expect(status(drive,store,id)?.result?.href).toBe(href);
  expect(status(drive,store,other)?.error).toContain("自動保存設定");
  expect(drive.busy).toBe(false);
});

test("a pending Drive quit decision keeps the host responsive and blocks duplicate quit and reload",async()=>{
  const jobs={busy:true};
  const choice=Promise.withResolvers<boolean>();
  const controller=new AbortController();
  let prompts=0;
  const shutdown=driveShutdown(jobs,()=>{prompts++;return choice.promise;},()=>{throw Error("unexpected quit");},controller);
  expect(shutdown.holdQuit()).toBeTrue();
  await Bun.sleep(0);
  jobs.busy=false;
  expect(shutdown.busy).toBeTrue();
  expect(shutdown.holdQuit()).toBeTrue();
  expect(prompts).toBe(1);
  choice.resolve(false);
  await Bun.sleep(0);
  expect(controller.signal.aborted).toBeFalse();
  expect(shutdown.busy).toBeFalse();
  expect(shutdown.holdQuit()).toBeFalse();
});

test("quitting during manual and automatic uploads requires explicit interruption",async()=>{
  const jobs={busy:true};
  let prompts=0, quits=0;
  const controller=new AbortController();
  const shutdown=driveShutdown(jobs,async()=>++prompts===2,()=>{quits++;},controller);
  expect(shutdown.holdQuit()).toBeTrue();
  expect(shutdown.holdQuit()).toBeTrue();
  await Bun.sleep(0);
  expect(prompts).toBe(1);
  expect(quits).toBe(0);
  expect(controller.signal.aborted).toBeFalse();
  jobs.busy=false;
  expect(shutdown.busy).toBeFalse();
  jobs.busy=true;
  expect(shutdown.holdQuit()).toBeTrue();
  await Bun.sleep(0);
  expect(quits).toBe(1);
  expect(controller.signal.aborted).toBeTrue();
  expect(shutdown.holdQuit()).toBeFalse();
});

test("pending uploads and links follow the version, including when opening history during regeneration",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const gate=Promise.withResolvers<void>();
  const uploads:string[]=[];
  const files={store,png:async(data:Uint8Array)=>data,drive:async()=>({
    email,upload:async(_title:string,html:string)=>{
      uploads.push(html);
      await gate.promise;
      return {href:href+uploads.length,verified:true};
    },
  })};
  const drive=summaryDriveJobs(files,()=>{});
  const api=summaryExportRequests({...files,manualDrive:drive.manual,
    chooseDirectory:async()=>[],showItemInFolder(){},openInObsidian:async()=>false});
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  const first=store.documents.save({id,kind:"summary",base:null,body:"初版"}).current!;
  const older=drive.start(id,first,email,"one",store.preferences.summaryDriveRevision);
  await waitFor(()=>uploads.length,1);
  const second=store.documents.save({id,kind:"summary",base:first,body:"再生成"}).current!;
  const latest=drive.start(id,second,email,"two",store.preferences.summaryDriveRevision);
  const target={id,current:second,revision:first};
  const retry={...target,...await api.previewSummaryDrive(target)};
  await api.uploadSummaryDrive(retry);
  expect(drive.state(id)?.[first]?.pending).toBeTrue();
  expect(drive.state(id)?.[second]?.pending).toBeTrue();
  gate.resolve();
  await Promise.all([older,latest]);
  await api.uploadSummaryDrive(retry);
  expect(drive.busy).toBeFalse();
  expect(uploads).toHaveLength(2);
  expect(uploads[0]).toContain("初版");
  expect(uploads[1]).toContain("再生成");
  expect(drive.state(id)?.[first]).toMatchObject({runId:"one",pending:false,href:href+"1"});
  expect(drive.state(id)?.[second]).toMatchObject({runId:"two",pending:false,href:href+"2"});
});

test("same-version automatic generations wait for a manual save and retain the last accepted link",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const gate=Promise.withResolvers<void>();
  let count=0;
  const files={store,png:async(data:Uint8Array)=>data,drive:async()=>({email,upload:async()=>{
    count++;
    if (count===3) throw new Error("offline");
    await gate.promise;
    return {href:href+count,verified:true};
  }})};
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  const current=store.documents.save({id,kind:"summary",base:null,body:"同じ本文"}).current!;
  const jobs=summaryDriveJobs(files,()=>{});
  const api=summaryExportRequests({...files,manualDrive:jobs.manual,
    chooseDirectory:async()=>[],showItemInFolder(){},openInObsidian:async()=>false});
  const target={id,current};
  await api.uploadSummaryDrive({...target,...await api.previewSummaryDrive(target)});
  await waitFor(()=>count,1);
  const first=jobs.start(id,current,email,"one",store.preferences.summaryDriveRevision);
  const second=jobs.start(id,current,email,"two",store.preferences.summaryDriveRevision);
  await Bun.sleep(0);
  expect(count).toBe(1);
  expect(jobs.state(id)?.[current]).toMatchObject({pending:true,runId:"two"});
  gate.resolve();
  await Promise.all([first,second]);
  expect(count).toBe(3);
  expect(jobs.state(id)?.[current]).toMatchObject({pending:false,runId:"two",error:"offline",href:href+"2"});
});

test("earlier failures and incomplete documents remain observable after the same version succeeds",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  const current=store.documents.save({id,kind:"summary",base:null,body:"同じ要約"}).current!;
  let attempts=0;
  const jobs=summaryDriveJobs({store,png:async data=>data,drive:async()=>({email,upload:async()=>{
    attempts++;
    if (attempts===1) throw Error("offline");
    return {href:href+attempts,verified:attempts!==2,transcriptVerified:attempts!==3};
  }})},()=>{});
  const save=(run:string)=>jobs.start(id,current,email,run,store.preferences.summaryDriveRevision);
  await Promise.all(["first","second","third","fourth"].map(save));
  expect(jobs.state(id)?.[current]).toMatchObject({runId:"fourth",pending:false,href:href+"4",earlierIssues:[
    {runId:"first",error:"offline"},
    {runId:"second",result:{verified:false,href:href+"2"}},
    {runId:"third",result:{transcriptVerified:false,href:href+"3"}},
  ]});
  await save("fifth");
  expect(jobs.state(id)?.[current]?.earlierIssues).toHaveLength(3);
});

test("confirmed interruption cuts off transcript reads and queued exports before audio shutdown finishes",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const controller=new AbortController();
  const gate=Promise.withResolvers<void>();
  const started=Promise.withResolvers<void>();
  const {recording}=store.beginRecording(id);
  store.recordings.started(recording,1000);
  store.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:500,text:"残さない"}]);
  store.recordings.finish(recording,"finished");
  let auth=0,sent=0;
  const drive=summaryDriveJobs({store,driveSignal:controller.signal,png:async data=>data,drive:async()=>{
    auth++;
    return {email,upload:async(_title,_html,_images,read)=>{
      started.resolve();
      await gate.promise;
      if (read?.()) sent++;
      return {href,verified:true};
    }};
  }},()=>{});
  store.preferences.save({...store.preferences.read(),summaryDriveEmail:email});
  const save=(id:string)=>drive.start(id,store.documents.save({id,kind:"summary",body:"議事録",base:null}).current!,email,id,store.preferences.summaryDriveRevision);
  const shutdown=driveShutdown(drive,async()=>true,()=>gate.resolve(),controller);
  const first=save(id),second=save(other);
  await started.promise;
  expect(shutdown.holdQuit()).toBeTrue();
  await Promise.all([first,second]);
  expect(auth).toBe(1);
  expect(sent).toBe(0);
  expect(controller.signal.aborted).toBeTrue();
  expect(drive.busy).toBeFalse();
});

test("re-enabling the same account never renews consent for a recording or outstanding batch",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const {assistant,uploads,drive,provider}=setup(fixture);
  const toggle=(summaryDriveEmail:string)=>store.preferences.save({...store.preferences.read(),summaryDriveEmail});
  toggle(email);
  const recording=store.preferences.recording();
  toggle("");
  toggle(email);
  assistant.afterTranscript(id,recording);
  await waitFor(()=>assistant.busy,false);
  expect(store.documents.read({id,kind:"summary"}).body).toBe("決定事項");
  expect(uploads).toHaveLength(0);
  const api=assistant.requests(()=>{});
  const reply=Promise.withResolvers<string>();
  provider.complete=async()=>reply.promise;
  api.summarizeMany({ids:[id,other]});
  toggle("");
  toggle(email);
  reply.resolve("一括");
  await waitFor(()=>assistant.busy,false);
  expect(assistant.summaryActivity().batch?.saved).toBe(2);
  expect(uploads).toHaveLength(0);
  await api.generate({id,operation:"summary",base:store.documents.current({id,kind:"summary"}),prompt:""});
  await waitFor(()=>drive.busy,false);
  expect(uploads).toHaveLength(1);
});

test.each(["account","login","preview"])("shutdown during %s blocks subsequent ADC and Google requests",async step=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const current=store.documents.save({id,kind:"summary",base:null,body:"内容"}).current!;
  const controller=new AbortController();
  const gate=Promise.withResolvers<void>();
  let sent=0;
  const access=async()=>{await gate.promise;return {token:"fixture",project:""};};
  const send=async()=>{sent++;return Response.json({});};
  const api=summaryExportRequests({store,driveSignal:controller.signal,chooseDirectory:async()=>[],showItemInFolder(){},
    openInObsidian:async()=>false,png:async bytes=>bytes,
    loginDrive:async signal=>{expect(signal.aborted).toBeFalse();await gate.promise;},
    driveAccount:signal=>summaryDriveAccount(access,send,signal),
    drive:signal=>summaryDrive(access,send,signal)});
  const request=step==="preview" ? api.previewSummaryDrive({id,current}) : api.summaryDriveAccount(step==="login" ? {loginUntil:Date.now()+60_000} : {});
  controller.abort();
  gate.resolve();
  await expect(Promise.resolve(request)).rejects.toThrow();
  expect(sent).toBe(0);
});
