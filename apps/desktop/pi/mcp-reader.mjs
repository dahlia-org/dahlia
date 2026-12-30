import { eventTools, resourceTools, validateMcpCall } from "../src/contract/mcp-chat.ts";
import { createEvents } from "./pi-mcp-events/events.ts";
import { withElicitation } from "./pi-mcp-elicitation/elicitation.ts";

export function pageTransport(transport,server,page,checkService) {
  const grants=new WeakMap();
  const tickets=new WeakMap();
  return withElicitation(transport,server,{
    async open(_,url,message,signal) {
      await checkService(signal);
      const ticket=crypto.randomUUID();
      if (!await page("open",{url:url.href,message,ticket},signal)) return false;
      grants.set(signal,ticket);
      tickets.set(url,ticket);
      return true;
    },
    async finished(_,url,signal) {
      await checkService(signal);
      const ticket=tickets.get(url);
      tickets.delete(url);
      if (!ticket) return false;
      const completed=await page("finished",{url:url.href,ticket},signal);
      await checkService(signal);
      return completed;
    },
  },async (url,signal)=>{
    const ticket=grants.get(signal);
    grants.delete(signal);
    await checkService(signal);
    if (!ticket || !await page("launch",{url,ticket},signal)) throw new Error("The browser did not open.");
  });
}

export function mcpReader(client, server) {
  const events = createEvents({maxSubscriptions:4, maxUnreadBytes:1_048_576, maxPageBytes:96_000});
  const calls = {
    list_mcp_resources: ({cursor},signal)=>client.listResourcesPage(cursor,{signal}),
    read_mcp_resource: ({uri},signal)=>client.readResource(uri,{signal}),
    list_mcp_events: ({cursor},signal)=>events.list(server,cursor,signal),
    subscribe_mcp_events: async ({name,arguments:args,cursor},signal)=>({
      subscription_id:await events.subscribe(server,name,args,cursor,signal),
    }),
    read_mcp_events: ({subscription_id,wait_seconds=25,limit},signal)=>events.read(subscription_id,{limit,waitMs:wait_seconds*1000,signal}),
    unsubscribe_mcp_events: ({subscription_id})=>({cancelled:events.unsubscribe(subscription_id)}),
  };
  return {
    wrap:transport=>events.wrap(transport,server),
    close:()=>events.closeAll(),
    tools(capabilities,execute) {
      const definitions = [...(capabilities.resources ? resourceTools(server) : []), ...eventTools(server)];
      return definitions.map(definition=>({
        name:definition.name, label:definition.name, description:definition.description, parameters:definition.inputSchema,
        execute(_,args,signal) {
          validateMcpCall(definition,server,args);
          return execute(definition.name,args,signal,calls[definition.name]);
        },
      }));
    },
  };
}
