import type { ReadObservation } from "../contract/provider";

const byteLimit=64*1024;
const omitted=/^(?:_?meta|(?:request|response|http)?headers|(?:proxy)?authorization|cookies?|setcookie|(?:access|refresh|id|auth|bearer)?token|(?:api|private)key|password|(?:client)?secret|credentials?|base64|blob|binary)$/i;

function field(key:string,value:unknown):unknown {
  if (omitted.test(key.replace(/[-_]/g,""))) return undefined;
  if (typeof value==="string") {
    if (/^data:[^,]*;base64,/i.test(value)) return undefined;
    return value.replace(/\bBearer\s+[\w+./=~-]+/gi,"Bearer …");
  }
  if (value && typeof value==="object" && "type" in value && (value.type==="image" || value.type==="audio" || value.type==="resource")) return undefined;
  return value;
}

function bounded(value:unknown) {
  const text=JSON.stringify(value,field,2) ?? "null";
  if (text.length<=byteLimit/3) return {text,truncated:false};
  const {read}=new TextEncoder().encodeInto(text,new Uint8Array(byteLimit));
  return {text:text.slice(0,read),truncated:read<text.length};
}

// Truncated previews may end in the middle of a JSON token.
export function checkToolPreview(value:string|null,truncated:number) {
  if (truncated!==0 && truncated!==1 || value===null && truncated || value!==null && Buffer.byteLength(value)>byteLimit) {
    throw new Error("Invalid tool preview");
  }
  if (value!==null && !truncated) JSON.parse(value);
}

function textPart(text:string) {
  try { return JSON.parse(text); } catch { return text; }
}

function visibleResult(result:unknown) {
  if (!result || typeof result!=="object") return null;
  const {content,structuredContent}=result as Record<string,unknown>;
  if (structuredContent!==undefined) return structuredContent;
  if (!Array.isArray(content)) return null;
  return content.filter(part=>part?.type==="text" && typeof part.text==="string").map(part=>textPart(part.text));
}

export function intakeToolDetails({input,result}:ReadObservation,local:boolean) {
  const args=bounded(input);
  const visible=local ? result : visibleResult(result);
  const output=visible==null ? undefined : bounded(visible);
  return {input:args.text,inputTruncated:args.truncated,result:output?.text ?? null,resultTruncated:output?.truncated ?? false};
}
