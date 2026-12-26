import { rename, unlink } from "node:fs/promises";
import { join } from "node:path";
import { intakeKind, isGateway, offersTriage, serviceAliases, serviceName } from "./gateway.ts";
import { listMCPServices, provider, registerDatabricksConnectionLoginCommand, registerDatabricksModelServicesCommand } from "./databricks-provider.ts";
import catalog from "./databricks-models.json";
import { signOutVolume, volumeOperation } from "./volume.mjs";

const defaultModels = new Set(catalog.models.filter(item=>item.onByDefault).map(item=>item.id));

export function gatewayModelDefault(id) {
  return defaultModels.has(id);
}

export function intakeConnections(workspaces) {
  const servers=new Map();
  for (const [host,config] of workspaces) {
    for (const service of config.services) {
      const server=config.aliases[service],registration=config.registrations[service];
      servers.set(server,servers.has(server) || !registration || !intakeKind(service) ? null : {host,service,registration,server});
    }
  }
  return [...servers.values()].filter(Boolean);
}

export function models(host, services) {
  const result = new Map();
  for (const service of services) {
    const id = service.name?.split("/").at(-1);
    if (!id || !/^[\w.-]+$/.test(id) || service.capabilities?.function_calling === false) continue;
    const name = id.split(".").at(-1);
    const model = { provider:host, id, name };
    for (const template of catalog.templates) if (new Bun.Glob(template.match).match(name)) Object.assign(model, template);
    Object.assign(model, catalog.models.find(item => item.id === id));
    if (typeof service.capabilities?.image_input === "boolean") model.input = service.capabilities.image_input ? ["text","image"] : ["text"];
    const { match, gatewayApi, onByDefault, ...config } = model;
    if (!gatewayApi || (service.supported_api_types && !service.supported_api_types.includes(gatewayApi))) continue;
    result.set(id, { ...config, baseUrl:`https://${host}${config.baseUrl}` });
  }
  return [...result.values()];
}

async function command(register, args, host, token, notify) {
  let handler;
  register({ registerCommand(_, definition) { handler = definition.handler; } });
  await handler(args, {
    ui:{notify}, modelRegistry:{getRegisteredProviderIds:()=>[host], getApiKeyForProvider:()=>token},
  });
}

async function modelServices(origin,host,token) {
  const prefix = "databricks:model_services ";
  let services;
  await command(registerDatabricksModelServicesCommand,origin,host,token,message=>{
    if (message.startsWith(prefix)) services=JSON.parse(message.slice(prefix.length));
  });
  return services;
}

export function registerGatewayModels(runtime,id,services,managed) {
  const available=models(id,services);
  const native=provider(id,{origin:`https://${id}`,client:{clientId:"databricks-cli",scopes:"ai-gateway unity-catalog offline_access"}});
  const auth=managed ? {apiKey:{name:"Dahlia",resolve:async({credential})=>
    credential && {auth:{apiKey:credential.key},source:"Dahlia"}}} : native.auth;
  runtime.registerNativeProvider({...native,auth,getModels:()=>available,getAllModels:()=>available});
}

export async function gateways(runtime, dir, accounts, request, interaction) {
  const connected = accounts.filter(isGateway);
  const { host, gateway, service } = request;
  if (gateway==="login" && request.adding && connected.includes(host)) throw new Error("登録済みです。接続を更新するには再ログインしてください。");
  if (gateway && (!isGateway(host) || (!connected.includes(host) && (gateway !== "login" || service)))) throw new Error("Unknown workspace");
  const configs = new Map();
  const path = id => join(dir, `gateway-${id}.json`);
  for (const id of new Set([...connected, ...(gateway === "login" ? [host] : [])])) {
    const file = Bun.file(path(id));
    const data = await file.exists() ? await file.json() : { services:[], models:[] };
    const services=data.services.map(serviceName);
    const registrations=Object.fromEntries(services.map(name=>[name,data.registrations?.[name] ?? data.revision]));
    const aliases=serviceAliases(services,data.aliases);
    configs.set(id, { services, models:data.models, revision:data.revision, registrations, aliases, volume:data.volume });
    registerGatewayModels(runtime,id,data.models,false);
  }
  if (!gateway) return configs;
  const origin = `https://${host}`;
  const config = configs.get(host);
  async function save() {
    const tmp = `${path(host)}.${crypto.randomUUID()}`;
    await Bun.write(tmp,JSON.stringify(config),{mode:0o600});
    await rename(tmp,path(host));
  }
  if (gateway==="volume") return volumeOperation(runtime,host,config,request.operation,interaction,save);
  if (gateway === "login" && config.services.length) {
    if (service && !config.services.includes(serviceName(service))) throw new Error("Service not enabled");
    for (const name of service ? [service] : config.services) config.registrations[name]=crypto.randomUUID();
    config.revision=crypto.randomUUID();
    await save();
  }
  if (gateway === "login" && !service) {
    await runtime.login(host,"oauth",interaction);
  } else if (gateway === "login") {
    if (!config.services.includes(serviceName(service))) throw new Error("Service not enabled");
    let success = false;
    await command(registerDatabricksConnectionLoginCommand,`${origin} ${service}`,host,null,message=>{
      if (message.startsWith("databricks:connection_auth_url ")) interaction.notify({type:"auth_url",url:message.split(" ")[1]});
      if (message === "databricks:connection_login_succeeded") success = true;
    });
    if (!success) throw new Error("Service sign-in failed");
  } else if (gateway === "logout") {
    await signOutVolume(runtime,host);
    await runtime.logout(host);
    await runtime.settleCredentialWrites();
    await unlink(path(host)).catch(error=>{ if (error.code !== "ENOENT") throw error; });
  } else {
    let result = "ok";
    if (gateway === "refresh" || gateway === "triage") {
      const token = (await runtime.getAuth(host))?.auth.apiKey;
      if (!token) throw new Error("Sign-in required");
      const listing=await modelServices(origin,host,token);
      if (gateway==="triage") return offersTriage(listing);
      if (listing) config.models = listing.filter(item=>typeof item.name === "string");
      result = await listMCPServices(origin,token,interaction.signal,config.services);
    } else if (gateway === "services") {
      config.services = [...new Set(request.services.map(serviceName))];
      const reserved=[...configs.values()].filter(other=>other!==config).flatMap(other=>Object.values(other.aliases));
      config.aliases=serviceAliases(config.services,config.aliases,reserved);
      config.registrations=Object.fromEntries(config.services.map(name=>[name,config.registrations[name] ?? crypto.randomUUID()]));
      config.revision = crypto.randomUUID();
    }
    else throw new Error("Unknown gateway operation");
    await save();
    return result;
  }
  await runtime.settleCredentialWrites();
  return "ok";
}
