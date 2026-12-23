import type { MicrophoneResult, TestInput } from "../contract/microphone-test";

type Publish = (change:MicrophoneResult)=>void;

function rate(value:unknown):value is number {
  return typeof value==="number" && Number.isFinite(value) && value>0;
}

export function microphoneEvent(line:string):MicrophoneResult {
  const event=JSON.parse(line);
  if (event && typeof event==="object") {
    if (event.failure==="permission") return {failure:"permission"};
    if (typeof event.device==="string") return {device:event.device.slice(0,256)};
    if (typeof event.text==="string") return {text:event.text.slice(-4096)};
    if (event.recognition==="unavailable" || event.recognition==="interrupted") return {recognition:event.recognition};
    const {buffers,sampleRate,levels,latencyMs,recognitionRate,recognitionChannels}=event;
    if (rate(recognitionRate) && Number.isSafeInteger(recognitionChannels) && recognitionChannels>0) {
      return {recognitionFormat:{sampleRate:recognitionRate,channels:recognitionChannels}};
    }
    if (Number.isSafeInteger(buffers) && buffers>0 && rate(sampleRate) && Array.isArray(levels) && levels.length &&
        levels.every(level=>Number.isInteger(level) && level>=0 && level<=100) &&
        (latencyMs===undefined || (Number.isSafeInteger(latencyMs) && latencyMs>=0))) {
      return {input:{buffers,sampleRate,levels,latencyMs}};
    }
  }
  throw new Error("Invalid microphone measurement");
}

export async function testMicrophone(helper:string, options:TestInput, signal:AbortSignal, publish:Publish) {
  signal.throwIfAborted();
  const child=Bun.spawn([helper,"test-microphone",JSON.stringify(options)],{stdin:"pipe",stdout:"pipe",stderr:"ignore"});
  let deadline:ReturnType<typeof setTimeout> | undefined;
  function stop() {
    if (deadline || child.exitCode!==null) return;
    deadline=setTimeout(()=>child.kill(),750);
    child.stdin.end();
  }
  signal.addEventListener("abort",stop,{once:true});
  try {
    const reader=child.stdout.getReader();
    const decoder=new TextDecoder();
    let pending="";
    while (!signal.aborted) {
      const {done,value}=await reader.read();
      if (done || signal.aborted) break;
      const lines=(pending+decoder.decode(value,{stream:true})).split("\n");
      pending=lines.pop()!;
      if (pending.length>32768) throw new Error("Incomplete microphone measurement");
      for (const line of lines) publish(microphoneEvent(line));
    }
    if (!signal.aborted && (pending || await child.exited!==0)) throw new Error("Microphone unavailable");
  } finally {
    signal.removeEventListener("abort",stop);
    stop();
    await child.exited;
    clearTimeout(deadline);
  }
}
