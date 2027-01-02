import { expect, test } from "bun:test";
import { join } from "node:path";
import { writeFileSync } from "node:fs";
import { Meetings } from "../src/main/meetings";
import { recordingControls, recordingRequests } from "../src/main/recording-requests";
import { shellLanguage } from "../src/main/shell-language";
import { captionMenu, captionSelection } from "../src/main/tray-captions";
import type { CaptionChange, CaptureEvents } from "../src/platform/audio-capture";
import { Media } from "../src/platform/media";
import { LibraryFixture } from "./fixtures/library";

function session({store,id}:LibraryFixture,live:boolean) {
  const media=new Media("unused");
  const changes:CaptionChange[]=[];
  const done=Promise.withResolvers<void>();
  let events!:CaptureEvents;
  store.preferences.save({...store.preferences.read(),live,subtitleLocale:"",autoTranscribe:false});
  media.record=async(directory,_settings,capture)=>{
    events=capture;
    capture.ready(done.resolve,{resume:async()=>{},changeCaptions:async selection=>{
      if (selection.subtitleLocale==="fr-FR") throw new Error("write failed");
      changes.push(selection);
    }});
    await done.promise;
    for (const source of ["system","mic"]) {
      writeFileSync(join(directory,source+".caf"),"audio");
      writeFileSync(join(directory,source+".start"),"0");
    }
  };
  const app=new Meetings(store,media,()=>{});
  app.record(id);
  const job=app.active!;
  const choose=(locale:string|null)=>({recording:job.recording,expected:job.captionControl!.revision,locale});
  const main=recordingRequests(app,store),panel=recordingControls(app);
  const acknowledge=(applied=true)=>events.captionsChanged(changes.at(-1)!.revision,applied);
  return {app,job,events,changes,choose,main,panel,acknowledge};
}

test("the tray lists the applied language and invalidates its old actions during and after a switch",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,choose,acknowledge}=session(fixture,true);
  const shell=shellLanguage("en");
  try {
    const menu=captionMenu(job,shell)!;
    expect(menu.submenu.find(item=>item.checked)?.label).toContain("Japanese");
    const disable=menu.submenu.find(item=>item.label==="Captions off")!.action;
    expect(captionSelection(job,disable)).toEqual(choose(null));
    expect(captionSelection(job,disable+"bad")).toBeUndefined();
    await app.changeCaptions(captionSelection(job,disable)!);
    expect(captionMenu(job,shell)!.submenu.every(item=>!item.enabled)).toBeTrue();
    expect(captionSelection(job,disable)).toBeUndefined();
    acknowledge();
    shell.setChoice("ja");
    expect(captionMenu(job,shell)!.submenu.find(item=>item.checked)?.label).toBe("字幕をオフ");
    expect(captionSelection(job,menu.submenu.at(-1)!.action)).toBeUndefined();
    expect(captionMenu(undefined,shell)).toBeUndefined();
  } finally { await app.shutdown(); }
});

test("changing preferences during capture does not change the available caption actions",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,choose,main,acknowledge}=session(fixture,true);
  try {
    const {preferences}=fixture.store;
    const current=preferences.read();
    preferences.save({...current,recognition:{...current.recognition,selected:["fr-FR"]}});
    const prefix=`caption-language:${job.captionControl!.revision}:`;
    expect(captionSelection(job,prefix+"fr-FR")).toBeUndefined();
    expect(captionSelection(job,prefix+"en-US")).toEqual(choose("en-US"));
    await expect(Promise.resolve(main.changeCaptions(choose("fr-FR")))).rejects.toThrow();
    await main.changeCaptions(choose("en-US"));
    acknowledge();
    expect(job.captionLocale).toBe("en-US");
    expect(job.captionControl?.locales).toEqual(["auto","ja-JP","en-US"]);
    await main.changeCaptions(choose(null));
    acknowledge();
    expect(job.captionLocale).toBeUndefined();
    expect(job.resumeCaptionLocale).toBe("en-US");
    expect(captionSelection(job,prefix+"ja-JP")).toBeUndefined();
  } finally { await app.shutdown(); }
});

test("choose another language after a rejected start without enabling captions",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,choose,main,changes,acknowledge}=session(fixture,false);
  try {
    await main.changeCaptions(choose("ja-JP"));
    acknowledge(false);
    const stale=choose("ja-JP");
    await main.changeCaptions({...choose("en-US"),resumeOnly:true});
    expect(job.resumeCaptionLocale).toBe("en-US");
    expect(job.captionLocale).toBeUndefined();
    expect(changes).toHaveLength(1);
    await expect(Promise.resolve(main.changeCaptions(stale))).rejects.toThrow();
    await main.changeCaptions(choose(job.resumeCaptionLocale!));
    acknowledge();
    expect(job.captionLocale).toBe("en-US");
    await expect(Promise.resolve(main.changeCaptions({...choose("ja-JP"),resumeOnly:true}))).rejects.toThrow();
  } finally { await app.shutdown(); }
});

test("enable captions mid-recording, keep the selected source and reject delayed translations from previous settings",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,events,changes,choose,main,panel,acknowledge}=session(fixture,false);
  try {
    const first=choose("ja-JP");
    expect(()=>main.changeCaptions({...first,recording:"old"})).toThrow();
    for (const locale of ["", "invalid", null]) await expect(Promise.resolve(panel.changeCaptions(choose(locale)))).rejects.toThrow();
    await panel.changeCaptions(first);
    expect(changes[0]).toMatchObject({subtitleSource:"system",subtitleLocale:"ja-JP"});
    expect(job.captionControl?.pending).toBeTrue();
    await expect(Promise.resolve(main.changeCaptions(choose("en-US")))).rejects.toThrow();
    events.captionsChanged("previous",true);
    expect(job.live).toBeUndefined();
    acknowledge();
    expect(job.live).toBe("system");
    expect(job.captionLocale).toBe("ja-JP");
    const previous=changes[0]!.revision;
    events.caption("system", [{text:"OK", partial:true}], previous);
    expect(app.captions(job.recording)).toEqual({system:"OK"});
    await main.changeCaptions(choose("en-US"));
    expect(job.captionLocale).toBe("ja-JP");
    acknowledge();
    expect(app.captions(job.recording)).toEqual({});
    const current=changes[1]!.revision;
    events.caption("system", [{text:"OK", partial:true}], current);
    events.caption("system", [{text:"OK", partial:true, translation:"old"}], previous);
    events.caption("mic", [{text:"ignored", partial:true}], current);
    expect(app.captions(job.recording)).toEqual({system:"OK"});
    events.caption("system", [{text:"OK", partial:true, translation:"new"}], current);
    expect(app.captions(job.recording)).toEqual({system:"OK\nnew"});
    events.trackFailed("system","lost");
    expect(job.live).toBeUndefined();
    await panel.resumeInput({recording:job.recording,interruption:job.recovery!.id});
    events.resumed("system");
    expect(job.live).toBe("system");
    await expect(Promise.resolve(panel.changeCaptions(first))).rejects.toThrow();
    await main.changeCaptions(choose(null));
    expect(changes.at(-1)?.subtitleSource).toBeUndefined();
    acknowledge();
    expect(job.live).toBeUndefined();
    expect(fixture.store.preferences.read().live).toBeFalse();
  } finally { await app.shutdown(); }
});

test("unavailable speech models and failed writes preserve the current captions, and stopping beats a late switch",async()=>{
  using fixture=new LibraryFixture();
  const settings=fixture.store.preferences.read();
  fixture.store.preferences.save({...settings,recognition:{...settings.recognition,scope:"all"}});
  const {app,job,events,choose,main,panel,acknowledge}=session(fixture,true);
  try {
    events.caption("system", [{text:"current", partial:true}], "");
    await expect(Promise.resolve(main.changeCaptions(choose("fr-FR")))).rejects.toThrow("write failed");
    expect(job.captionControl?.pending).toBeFalse();
    await main.changeCaptions(choose("de-DE"));
    acknowledge(false);
    expect(job.captionLocale).toBe("ja-JP");
    expect(app.captions(job.recording)).toEqual({system:"current"});
    expect(app.state().errors?.some(error=>error.message.includes("字幕言語"))).toBeTrue();
    await panel.changeCaptions(choose(null));
    acknowledge();
    expect(app.captions(job.recording)).toEqual({});
    expect(fixture.store.preferences.read().live).toBeTrue();
    expect(app.state().errors?.some(error=>error.message.includes("字幕言語"))).toBeFalse();
    await main.changeCaptions(choose("en-US"));
    await panel.stop({recording:job.recording});
    acknowledge();
    expect(job.captionControl).toBeUndefined();
    expect(job.live).toBeUndefined();
  } finally { await app.shutdown(); }
});

test("automatic captions survive hide, resume and switch back without changing the saved locale",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,choose,main,changes,acknowledge}=session(fixture,true);
  try {
    const action=captionMenu(job,shellLanguage("en"))!.submenu.find(item=>item.label==="Auto-detect")!.action;
    await main.changeCaptions(captionSelection(job,action)!);
    expect(changes.at(-1)).toMatchObject({subtitleSource:"system",subtitleLocale:"auto"});
    acknowledge();
    expect(job.captionLocale).toBe("auto");
    await main.changeCaptions(choose(null));
    acknowledge();
    expect(job.resumeCaptionLocale).toBe("auto");
    await main.changeCaptions(choose(job.resumeCaptionLocale!));
    acknowledge();
    await main.changeCaptions(choose("ja-JP"));
    acknowledge();
    expect(job.captionLocale).toBe("ja-JP");
    expect(fixture.store.preferences.read().subtitleLocale).toBe("");
  } finally { await app.shutdown(); }
});
