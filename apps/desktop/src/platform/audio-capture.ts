import type { CaptionLine } from "./floating-captions";
import type { AudioInput, InputSelection } from "../contract/media";
import type { RecordingPreferences } from "../contract/recording-preferences";

export type CaptureSettings = Pick<RecordingPreferences,
  "locale" | "recognition" | "source" | "microphone" | "externalEcho" | "live" | "subtitleLocale" | "subtitleSource" |
  "subtitleSegments" | "translateCaptions" | "translateTo">;

export type InputChange = InputSelection & {revision:string};
export type CaptionChange = {revision:string; subtitleLocale:string; subtitleSource?:RecordingPreferences["subtitleSource"]};
export type CaptureCommands = {
  resume?: (source:AudioInput)=>Promise<void>;
  changeInput?: (input:InputChange)=>Promise<void>;
  changeCaptions?: (input:CaptionChange)=>Promise<void>;
};
export type CaptureEvents = {
  ready: (stop:()=>void, commands?:CaptureCommands)=>void;
  inputChanged: (source:AudioInput,revision:string,applied:boolean)=>void;
  captionsChanged: (revision:string,applied:boolean)=>void;
  draining: ()=>void;
  resumed: (source:AudioInput)=>void;
  trackFailed: (source:AudioInput,message:string)=>void;
  speechWarning: (message:string)=>void;
  level: (source:AudioInput,level:number)=>void;
  caption: (source:AudioInput,lines:readonly CaptionLine[],revision:string)=>void;
};

function recordingOptions(settings:CaptureSettings) {
  const {source,microphone,externalEcho,locale,subtitleLocale,subtitleSegments,translateTo}=settings;
  return {
    source, microphone, externalEcho, subtitleSegments, translateTo: settings.translateCaptions ? translateTo : "",
    captionDetection: {preferred:locale,candidates:settings.recognition.scope==="selected" ? settings.recognition.selected : undefined},
    subtitleLocale: subtitleLocale || locale,
    subtitleSource: settings.live ? settings.subtitleSource : undefined,
  };
}

function invalidNotice(events:CaptureEvents) {
  events.speechWarning("録音ヘルパーからの通知を読み取れませんでした。停止後に録音結果を確認してください。");
}

function receiveNotice(line:string, events:CaptureEvents, capturing:boolean) {
  let event;
  try { event=JSON.parse(line); } catch { return invalidNotice(events); }
  if (event && typeof event==="object" && "level" in event) {
    if (capturing && (event.source==="mic" || event.source==="system") && Number.isInteger(event.level) && event.level>=0 && event.level<=100) {
      events.level(event.source,event.level);
    }
    return;
  }
  if ((event?.status==="captionsChanged" || event?.status==="captionsRejected") && typeof event.revision==="string") {
    if (capturing) events.captionsChanged(event.revision,event.status==="captionsChanged");
    return;
  }
  if (event?.source!=="mic" && event?.source!=="system") return invalidNotice(events);
  if (typeof event.warning==="string") return events.trackFailed(event.source,event.warning);
  if (typeof event.speechWarning==="string") return events.speechWarning(event.speechWarning);
  if ((event.status==="changed" || event.status==="rejected") && typeof event.revision==="string") {
    if (capturing) events.inputChanged(event.source,event.revision,event.status==="changed");
    return;
  }
  if (event.status==="resumed") {
    if (capturing) events.resumed(event.source);
    return;
  }
  if (typeof event.revision!=="string" || !Array.isArray(event.lines) || event.lines.length>5 ||
      !event.lines.every((line:CaptionLine)=>line && typeof line.text==="string" && typeof line.partial==="boolean" &&
        (line.translation===undefined || typeof line.translation==="string") &&
        (line.translationFailed===undefined || (line.translationFailed===true && line.translation===undefined)))) return invalidNotice(events);
  if (capturing) events.caption(event.source,event.lines,event.revision);
}

export async function captureAudio(helper:string,cwd:string,settings:CaptureSettings,events:CaptureEvents) {
  const options=recordingOptions(settings);
  const child=Bun.spawn([helper,"record",JSON.stringify(options)],{cwd,stdin:"pipe",stderr:"pipe",stdout:"pipe"});
  const errors=new Response(child.stderr).text();
  const reader=child.stdout.getReader();
  const decoder=new TextDecoder();
  let pending="";
  let stopRequested=false;
  let started=false;
  let draining=false;
  function stop() {
    if (stopRequested || draining) return;
    stopRequested=true;
    child.stdin.end();
  }
  async function send(command:string) {
    if (stopRequested || draining || child.exitCode!==null) throw new Error("録音は終了しました。");
    child.stdin.write(command);
    await child.stdin.flush();
  }
  try {
    while (true) {
      const {done,value}=await reader.read();
      if (done) break;
      const lines=(pending+decoder.decode(value,{stream:true})).split("\n");
      pending=lines.pop()!;
      for (const line of lines) {
        if (line==="ready" && !started) {
          started=true;
          const configure=(input:InputChange | CaptionChange)=>send(JSON.stringify(input)+"\n");
          events.ready(stop, {resume:source=>send(source==="mic" ? "m" : "s"),changeInput:configure,changeCaptions:configure});
        } else if (line==="draining" && started && !draining) {
          draining=true;
          if (!stopRequested) child.stdin.end();
          events.draining();
        } else receiveNotice(line,events,started && !stopRequested && !draining);
      }
    }
  } catch (error) {
    stop();
    await child.exited;
    throw error;
  }
  if (pending || decoder.decode()) invalidNotice(events);
  if (await child.exited || !stopRequested) throw new Error((await errors).trim() || "録音が中断されました。");
}
