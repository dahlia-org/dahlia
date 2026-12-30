import { SessionManager } from "@earendil-works/pi-coding-agent";

const usage={input:0,output:0,cacheRead:0,cacheWrite:0,totalTokens:0,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}};

export function restoreSession(piSession,cwd,model) {
  if (!piSession) return {sessionManager:SessionManager.inMemory(cwd),restored:new Set()};
  const {id,history}=piSession;
  if (typeof id!=="string" || !Array.isArray(history) ||
      !history.every(({role,body,created})=>["user","assistant"].includes(role) && typeof body==="string" && body && Number.isFinite(created))) {
    throw new Error("Invalid Pi session");
  }
  const sessionManager=SessionManager.inMemory(cwd,{id});
  // A provider no model uses marks restored replies as foreign, so no provider replays them as its own output.
  const restored=new Set(history.map(({role,body,created,threadOrigin,agentTurn})=>{
    const text=threadOrigin || agentTurn ? JSON.stringify({threadOrigin,agentTurn,body}) : body;
    const message={role,content:[{type:"text",text}],timestamp:created};
    return sessionManager.appendMessage(role==="user" ? message :
      {...message,api:model.api,provider:"dahlia",model:"thread",usage,stopReason:"stop"});
  }));
  return {sessionManager,restored};
}
