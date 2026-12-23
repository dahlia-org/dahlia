import type { Request } from "./request";

export const microphoneTestSeconds = 30;
export type TestInput = {microphone:string; locale:string};
export type InputMeasurement = {buffers:number; sampleRate:number; levels:number[]; latencyMs?:number};
export type MicrophoneResult = {
  device?:string;
  input?:InputMeasurement;
  recognition?:"unavailable" | "interrupted";
  recognitionFormat?:{sampleRate:number; channels:number};
  text?:string;
  failure?:"permission" | "input";
};
export type MicrophoneTestStatus = MicrophoneResult & {remaining:number};

export type MicrophoneTestRequests = {
  startMicrophoneTest: Request<TestInput & {id:string}>;
  microphoneTestStatus: Request<{id:string}, MicrophoneTestStatus | null>;
  stopMicrophoneTest: Request<{id:string}>;
};
