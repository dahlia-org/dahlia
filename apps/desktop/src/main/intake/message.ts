import type { Args } from "../tool-input";

export type MessageFacts={key:string; alias?:string; sender?:string|null; url?:string};

export function record(value:unknown):value is Args {
  return !!value && typeof value==="object" && !Array.isArray(value);
}

export function identifier(value:unknown) {
  if (typeof value==="string" && value && value.length<=1024 && value.trim()===value) return value;
}
