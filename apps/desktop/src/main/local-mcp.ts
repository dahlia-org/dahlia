import type { Store } from "../storage/store";
import { allowsMcpWrites } from "../contract/mcp-skills";
import type { Connection } from "../platform/local-socket";
import { readTranscript } from "./transcript-access";
import { TranscriptEvents } from "./transcript-events";
import { event } from "./transcript-replay";
import { mcpSkills } from "./mcp-skills";
import type { canvasImages } from "./canvas-image";
import { canvasImageTool, meetingTools, queryMeetings, readTools, writeTools, type MeetingSearchStore } from "./meeting-tools";
import { mcpMeetings } from "./meeting-read";
import { updateSummary } from "./mcp-summary";
import { MCPRequests } from "./mcp-requests";
import { projectReads, projectTool, projectWrites } from "./project-tools";
import { getScreenshots, imageReads, queryScreenshots } from "./mcp-images";
import type { Media } from "../platform/media";
import { content, text, validCall } from "./tool-input";
import { canvasTool, readCanvasTool, writeCanvasTool } from "./canvas-tools";

type LocalMcpStore = MeetingSearchStore & Pick<Store,"preferences"|"requireMeeting"|"imageBytes">;

export function localMCP(store:LocalMcpStore, changed:(id:string,kind:"meeting"|"projects"|"canvas"|"content")=>void, snapshot?:ReturnType<typeof canvasImages>,preview?:Media["preview"]) {
  const call=meetingTools(store);
  const readable=[...readTools,...projectReads,...imageReads,...(snapshot ? [canvasImageTool] : [])];
  const projectNames=new Set([...projectReads,...projectWrites].map(item=>item.name));
  const withScope=(tools:typeof readable)=>tools.map(item=>({...item,inputSchema:{...item.inputSchema,
    properties:{...item.inputSchema.properties,workspace_id:text}}}));
  const read=withScope(readable), edit=[...read,...withScope(writeTools)], manage=[...edit,...withScope(projectWrites)];
  const requests=new MCPRequests();
  let readingImages=false;
  const events=new TranscriptEvents(store,requests);
  const serverInfo={name:"dahlia-bun",version:"1"};
  const supported=["2026-07-28","2025-06-18"];
  return async (line:string,write:boolean,connection?:Connection)=>{
    let id:string|number|null = null;
    const error = (code:number,message:string,data?:object)=>JSON.stringify({jsonrpc:"2.0",id,error:{code,message,data}});
    let input;
    try { input=JSON.parse(line); } catch { return error(-32700,"Parse error"); }
    if (input?.jsonrpc!=="2.0" || typeof input.method!=="string") return error(-32600,"Invalid request");
    if (input.id===undefined) {
      if (connection && input.method==="notifications/cancelled") requests.cancel(connection,input.params?.requestId);
      return;
    }
    if (typeof input.id!=="number" && typeof input.id!=="string") return error(-32600,"Invalid request");
    id=input.id;
    const meta=input.params?._meta;
    const version=meta?.["io.modelcontextprotocol/protocolVersion"];
    const client=meta?.["io.modelcontextprotocol/clientCapabilities"];
    const modern=version!==undefined || client!==undefined || input.method==="server/discover" || input.method.startsWith("skills/");
    if (modern && (typeof version!=="string" || !client || typeof client!=="object" || Array.isArray(client))) return error(-32602,"Missing protocol metadata");
    if (modern && version!==supported[0]) return error(-32022,"Unsupported protocol version",{supported,requested:version});
    const cache=input.method.endsWith("/list") || ["server/discover","resources/read","skills/get"].includes(input.method);
    const result = (data:object)=>{
      const response=JSON.stringify({jsonrpc:"2.0",id,result:modern ? {...data,resultType:"complete",
        _meta:{"io.modelcontextprotocol/serverInfo":serverInfo},...cache && {ttlMs:300000,cacheScope:"private"}} : data});
      return Buffer.byteLength(response)>8_000_000 ? error(-32000,"Response too large; request fewer items.") : response;
    };
    try {
      const mode = store.preferences.read().mcp;
      if (mode==="off") return error(-32000,"Local MCP disabled");
      const organize=write && mode==="organize";
      const writable=write && allowsMcpWrites(mode);
      const tools=organize ? manage : writable ? edit : read;
      const skills=mcpSkills(writable);
      const {instructions}=skills;
      const capabilities={tools:{},resources:{}};
      switch (input.method) {
        case "initialize": return result({protocolVersion:supported[1],capabilities,serverInfo,instructions});
        case "server/discover": return result({supportedVersions:supported,instructions,capabilities:{...capabilities,
          extensions:{"io.modelcontextprotocol/events":{},"io.modelcontextprotocol/skills":{}}}});
        case "skills/list": return result({skills:skills.entries});
        case "resources/list": return result({resources:skills.resources});
        case "resources/templates/list": return result({resourceTemplates:[]});
        case "skills/get": {
          const skill=skills.get(input.params?.uri);
          return skill ? result({skill}) : error(-32602,"Unknown skill");
        }
        case "resources/read": {
          const file=skills.read(input.params?.uri);
          return file ? result({contents:[file]}) : error(-32602,"Unknown skill resource");
        }
        case "events/list": return modern ? result({events:[event]}) : error(-32601,"Method not found");
        case "events/stream": return modern && connection ? events.open(connection,input.id,input.params,error) : error(-32601,"Method not found");
        case "events/subscribe": case "events/unsubscribe": case "events/poll":
          return modern ? error(-32026,"Unsupported",{feature:"deliveryMode",value:input.method==="events/poll" ? "poll" : "webhook"}) : error(-32601,"Method not found");
        case "ping": return result({});
        case "tools/list": return result({tools});
        case "tools/call": {
          const {name,arguments:args={}} = input.params ?? {};
          if (!validCall(tools,name,args) || args.workspace_id!==undefined && args.workspace_id!==store.workspace) return error(-32602,"Invalid tool or arguments");
          if (projectNames.has(name)) return result(projectTool(store,changed,name,args,organize));
          if (name==="get_meetings") return result(mcpMeetings(store,args));
          if (name==="update_meeting_summary") return result(updateSummary(store,args,changed));
          if (name==="get_screenshots" || name==="get_screenshot") {
            const images=name==="get_screenshot" || args.include_images!==false;
            const request=requests.begin(connection,input.id);
            if (!request) return error(-32602,"Request already exists");
            if (images && readingImages) {
              request.close();
              return result({isError:true,content:[{type:"text",
                text:"Screenshot images are busy; retry after the current read finishes, or use get_screenshots with include_images: false."}]});
            }
            if (images) readingImages=true;
            try {
              const images=await getScreenshots(store,args,request.signal,preview);
              request.signal.throwIfAborted();
              if (store.preferences.read().mcp==="off") return error(-32000,"Local MCP disabled");
              return result(images);
            } catch (reason) {
              if (!request.signal.aborted) throw reason;
              return;
            } finally { if (images) readingImages=false; request.close(); }
          }
          if (name===readCanvasTool.name || name===writeCanvasTool.name) {
            const request=requests.begin(connection,input.id);
            if (!request) return error(-32602,"Request already exists");
            try {
              const check=(meeting:string)=>{
                request.signal.throwIfAborted();
                const current=store.preferences.read().mcp;
                if (current==="off" || name===writeCanvasTool.name && !(write && allowsMcpWrites(current))) throw new Error();
                store.published.meeting(meeting);
              };
              const {workspace_id,...canvasArgs}=args;
              const board=await canvasTool(store,{check,changed:meeting=>changed(meeting,"canvas"),origin:"Local MCP"},name,canvasArgs);
              return result(content(board));
            } catch (reason) {
              if (!request.signal.aborted) throw reason;
              return;
            } finally { request.close(); }
          }
          if (name==="query_meetings" || name==="query_screenshots" || name==="get_meeting_transcript" && args.revision===undefined) {
            const request=requests.begin(connection,input.id);
            if (!request) return error(-32602,"Request already exists");
            try {
              const readPage=name==="query_meetings" ? queryMeetings : name==="query_screenshots" ? queryScreenshots : readTranscript;
              const page=await readPage(store,args,request.signal);
              if (request.signal.aborted) return;
              if (store.preferences.read().mcp==="off") return error(-32000,"Local MCP disabled");
              return result(page);
            } catch (reason) {
              if (!request.signal.aborted) throw reason;
              return;
            } finally { request.close(); }
          }
          if (name==="get_meeting_transcript") {
            if (Object.keys(args).some(key=>!["workspace_id","meeting_id","revision","ordinal","offset"].includes(key))) return error(-32602,"Invalid revision arguments");
          }
          if (snapshot && name===canvasImageTool.name) {
            const {meeting_id,crop,format="webp"}=args;
            if (typeof meeting_id!=="string" || (crop!==undefined && typeof crop!=="string") ||
                (format!=="png" && format!=="jpeg" && format!=="webp")) return error(-32602,"Invalid image arguments");
            const {data,mimeType,width,height}=await snapshot(meeting_id,format,crop);
            if (store.preferences.read().mcp==="off") return error(-32000,"Local MCP disabled");
            return result({content:[{type:"image",mimeType,data},{type:"text",text:JSON.stringify({width,height})}]});
          }
          return result(call(name,args));
        }
        default: return error(-32601,"Method not found");
      }
    } catch { return result({isError:true,content:[{type:"text",text:"Check the requested IDs, current revision and arguments."}]}); }
  };
}
