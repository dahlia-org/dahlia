import { intakeKind } from "../contract/gateway";
import type { Harness } from "../contract/pi-launch";
import type { ReadObservation, ToolAccess } from "../contract/provider";
import { connectMcp, importedTransport, mcpPath, unityTransport } from "../platform/mcp-client";
import type { connections } from "./connections";
import { declinedAction, type ToolReviews } from "./tool-reviews";

export async function connectedTools(registry:ReturnType<typeof connections>,harness:Harness,base:ToolAccess|undefined,
  reviews:Pick<ToolReviews,"ask">,signal:AbortSignal,check:()=>void,environment?:()=>Promise<Record<string,string>>,
  lifecycle?:{beforeReview?:()=>void;beforeCall?:()=>void;readOnly?:"schedule"|"notice";
    // Intake: one selected server regardless of harness, its allowed tools and every read result.
    intake?:{server:string;allows:(name:string)=>boolean;observe:(name:string,read:ReadObservation)=>void}}) {
  const sessions:Awaited<ReturnType<typeof connectMcp>>[]=[];
  const close=async()=>{await Promise.all(sessions.map(session=>session.close()));};
  const definitions=base?.definitions.slice() ?? [];
  const calls=new Map<string,(args:Record<string,unknown>)=>Promise<string>>();
  const intake=lifecycle?.intake;
  const servers=registry.servers().filter(server=>intake ? server.id===intake.server.split(":")[0] : server.enabled.includes(harness));
  let variables:Record<string,string>|undefined,path:string|undefined;
  for (const server of servers) {
    const kind=intakeKind(server.name);
    const detailsOnly=lifecycle?.readOnly && (kind==="mail" || kind==="slack");
    const host=server.source==="Unity" ? server.host : `${server.source} · ${server.endpoint}`;
    function validate() {
      signal.throwIfAborted();
      check();
      if (!registry.servers().includes(server)) throw new Error("MCP settings changed.");
    }
    const start=definitions.length;
    let opened:typeof sessions[number]|undefined;
    try {
      const config=server.source==="Unity" ? undefined : await registry.config(server.id);
      if (config && environment) variables??=await environment();
      if (config?.type==="stdio") path??=await mcpPath();
      const inputs:string[]=[];
      const transport=server.source==="Unity" ? unityTransport(registry.toolAuth,server.host,server.name,validate)
        : importedTransport(config!,variables,path,inputs);
      if (intake && await registry.intakeRegistration(server.id,inputs)!==intake.server) throw new Error("MCP settings changed.");
      validate();
      const session=await connectMcp(transport,signal);
      opened=session;
      let cursor:string|undefined;
      const seen=new Set<string>();
      do {
        const page=await session.client.listTools({cursor},{signal,timeout:15000});
        for (const tool of page.tools) {
          if ((intake || lifecycle?.readOnly) && (!tool.annotations?.readOnlyHint || tool.annotations.destructiveHint)) continue;
          const name=tool.name;
          // shortcut: MCP has no discovery annotation. Filter known mailbox and channel feeds until it does.
          if (detailsOnly && lifecycle.readOnly==="schedule" && /(?:^|[_.-])search(?:[_.-]|$)/i.test(name)) continue;
          if (detailsOnly && /(?:^|[_.-])(?:(?:list|get)[_.-](?:messages|emails|threads)|(?:conversations|channel)[_.-]history|list[_.-]history|unread)$/i.test(name)) continue;
          if (config?.deny.includes(name) || config?.allow && !config.allow.includes(name)) continue;
          if (!/^[\w.-]{1,128}$/.test(name) || intake && !intake.allows(name)) continue;
          const hash=Bun.CryptoHasher.hash("sha256",`${server.id}/${name}`,"hex").slice(0,10);
          const alias=`mcp_${hash}_${name.replace(/\W/g,"_").slice(0,35)}`;
          if (definitions.some(item=>item.name===alias) || calls.size>=512) throw new Error("Invalid MCP catalog");
          const origin=server.source==="Unity" ? server.host : server.source;
          definitions.push({name:alias,description:`Dahlia / ${origin} / ${server.name} / ${name}: ${tool.description ?? ""}`,inputSchema:tool.inputSchema});
          calls.set(alias,async args=>{
            validate();
            lifecycle?.beforeReview?.();
            let denial:string|undefined;
            if (!await reviews.ask({kind:"external",owner:"Dahlia",serverId:server.id,host,service:server.name,name,arguments:JSON.stringify(args,null,2)},reason=>{denial=reason;}))
              return JSON.stringify(declinedAction(denial));
            validate();
            lifecycle?.beforeCall?.();
            let result;
            try { result=await session.client.callTool({name,arguments:args},undefined,{signal}); }
            catch (error) { validate(); intake?.observe(name,{input:args,result:undefined,failed:true}); throw error; }
            validate();
            intake?.observe(name,{input:args,result,failed:result.isError===true});
            return JSON.stringify(result);
          });
        }
        cursor=page.nextCursor;
        if (cursor && (seen.has(cursor) || seen.size>=100)) throw new Error("Invalid MCP cursor");
        if (cursor) seen.add(cursor);
      } while (cursor);
      validate();
      sessions.push(session);
      registry.report(server,harness,true);
    } catch {
      for (const item of definitions.splice(start)) calls.delete(item.name);
      await opened?.close();
      try { signal.throwIfAborted(); check(); }
      catch (error) { await close(); throw error; }
      registry.report(server,harness,false);
    }
  }
  const tools:ToolAccess={definitions,execute(name,args) {
    const call=calls.get(name);
    if (!call && base?.definitions.some(item=>item.name===name)) return base.execute(name,args);
    if (!call || !args || typeof args!=="object" || Array.isArray(args)) throw new Error("Invalid MCP tool request");
    return call(args as Record<string,unknown>);
  }};
  return {tools:calls.size ? tools : base,close};
}
