export type Args = Record<string,unknown>;
export const text = {type:"string"};
const requestPattern=/^[a-zA-Z0-9._:-]{1,100}$/;
export const requestId={...text,pattern:requestPattern.source};
export const index = {type:"integer",minimum:0};
const seconds = {type:"number",minimum:0};
export const elapsedFilters = {from_elapsed_seconds:seconds, to_elapsed_seconds:seconds};
export const dates = {created_from:{...text,format:"date-time"},created_before:{...text,format:"date-time"}};
export const pagination = {cursor:text,limit:{type:"integer",minimum:1,maximum:100}};

export function tool(name:string,description:string,properties:Record<string,object>,required=Object.keys(properties)) {
  return {name,description,inputSchema:{type:"object",properties,required,additionalProperties:false}};
}

export function validCall(tools:ReturnType<typeof tool>[],name:unknown,args:unknown):args is Args {
  const spec=tools.find(item=>item.name===name)?.inputSchema;
  return !!spec && !!args && typeof args==="object" && !Array.isArray(args) &&
    spec.required.every(key=>Object.hasOwn(args,key)) && Object.keys(args).every(key=>Object.hasOwn(spec.properties,key));
}

export function string(value:unknown) {
  if (typeof value!=="string") throw new Error("Invalid string");
  return value;
}

export function clientRequestId(value:unknown) {
  if (typeof value!=="string" || !requestPattern.test(value)) throw new Error("Invalid request ID");
  return value;
}

export function term(value:unknown) {
  if (value===undefined) return;
  const result=string(value).trim();
  if (!result || result.length>1024) throw new Error("Invalid filter");
  return result;
}

export function position(value:unknown=0) {
  if (typeof value!=="number" || !Number.isSafeInteger(value) || value<0) throw new Error("Invalid offset");
  return value;
}

function elapsedSeconds(value: unknown) {
  if (value === undefined) return;
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0) throw new Error("Invalid time");
  return value;
}

export function elapsedRange(args: Args) {
  const elapsedFrom = elapsedSeconds(args.from_elapsed_seconds);
  const elapsedUntil = elapsedSeconds(args.to_elapsed_seconds);
  if (elapsedUntil !== undefined && elapsedUntil <= (elapsedFrom ?? 0)) throw new Error("Invalid range");
  return {elapsedFrom, elapsedUntil};
}

export function timestamp(value:unknown) {
  if (value===undefined) return;
  const literal=string(value);
  if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/.test(literal) || !Number.isFinite(Date.parse(literal))) {
    throw new Error("Invalid date");
  }
  return Date.parse(literal);
}

export function instant(value:unknown) {
  const input = string(value);
  const at = timestamp(input);
  const date = input.slice(0,10);
  if (at === undefined || new Date(`${date}T00:00:00Z`).toISOString().slice(0,10)!==date || input.slice(11,13)==="24") {
    throw new Error("Invalid date");
  }
  return at;
}

export function searchPage(name:string,workspace:string,args:Args,defaultLimit:number,revision?:number) {
  const {cursor,offset,limit=defaultLimit,workspace_id,...filters}=args;
  const size=position(limit), from=timestamp(args.created_from), until=timestamp(args.created_before);
  if (!size || size>100 || (from!==undefined && until!==undefined && until<=from)) throw new Error("Invalid page");
  const identity = [name, workspace, Object.entries(filters).sort(([left],[right])=>left.localeCompare(right))];
  const scope=Bun.SHA256.hash(JSON.stringify(revision === undefined ? identity : [...identity, revision]),"hex");
  let start=position(offset);
  if (cursor!==undefined) {
    const [identity,count,extra]=string(cursor).split(":");
    if (offset!==undefined || identity!==scope || extra!==undefined || !count || !/^\d+$/.test(count)) throw new Error("Invalid cursor");
    start=position(Number(count));
  }
  return {from,until,limit:size,offset:start,next:`${scope}:${start+size}`};
}

type SearchRevisions = {revision(): number; sourceRevision(): number};

export function indexedSearchPage(name: string, workspace: string, args: Args, limit: number, index: SearchRevisions) {
  const source = index.sourceRevision();
  const read = () => searchPage(name, workspace, args, limit, args.simple === true ? source : args.query ? index.revision() : undefined);
  const {offset, from, until, limit: size} = read();
  return {offset, from, until, limit: size, finish(more: boolean) {
    if (source !== index.sourceRevision()) throw new Error("Unavailable search results: source changed");
    const {next} = read();
    return more ? next : null;
  }};
}

export function content(value:unknown) {
  return {content:[{type:"text",text:JSON.stringify(value)}]};
}
