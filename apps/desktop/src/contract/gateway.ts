import type { Request } from "./request";

export const googleDriveService="system.ai.google_drive";
export const triageModel="system.ai.openjev-qwen35-4b";
export const triageAPI="typesafe/v1/systemone";

export function offersTriage(services:unknown) {
  return Array.isArray(services) && services.some(service=>typeof service?.name==="string" &&
    service.name.split("/").at(-1)===triageModel && Array.isArray(service.supported_api_types) && service.supported_api_types.includes(triageAPI));
}

export type GatewayService = {name:string; signInState:string; comment?:string; metadataUnavailable?:boolean};
export type Gateway = {host:string; services:string[]; managed?:boolean};
export function gatewayFile(host:string,managed=false) {
  return `${managed ? "unity" : "gateway"}-${gatewayHost(host)}.json`;
}
export type ServiceSelection = {host:string; service:string};
export type ServiceRegistration = ServiceSelection & {registration:string;origin?:string;displayName?:string};
export type IntakeConnection = ServiceRegistration & {server:string};

export function serviceAliases(services:string[],saved:Record<string,string>={},reserved:Iterable<string>=[]) {
  const taken=new Set(["dahlia","dahlia_web_access",...reserved]);
  const aliases:Record<string,string>={};
  for (const service of services) {
    const name=saved[service];
    if (!name) continue;
    if (!/^[a-z0-9_]{1,40}$/.test(name) || name.includes("__") || taken.has(name)) throw new Error("Invalid MCP server name");
    aliases[service]=name;
    taken.add(name);
  }
  for (const service of services) {
    if (aliases[service]) continue;
    const base=serviceName(service).split(".").at(-1)!.toLowerCase().replace(/[^a-z0-9]+/g,"_").slice(0,36);
    let name=base;
    for (let index=2;taken.has(name);index++) name=`${base.replace(/_$/,"")}_${index}`;
    aliases[service]=name;
    taken.add(name);
  }
  return aliases;
}

export function intakeKind(service:string) {
  const name=service.toLowerCase().split(".").at(-1)!;
  if (/google[_-]?(drive|calendar)|web[_-]?search/.test(name)) return;
  if (name.includes("slack")) return "slack";
  if (/mail|outlook/.test(name)) return "mail";
  return "other";
}

export function restrictDiscovery(service:string) {
  const kind=intakeKind(service);
  return kind==="mail" || kind==="slack";
}

export function isGmail(service:string) {
  return /(?:^|[._-])gmail(?:[_-][^.]+)?$/i.test(service);
}

export type AutoReviewConfig={reviewProvider:string;reviewModel:string;triageHost:string};
export type AutoReviewRequests={
  autoReviewConfig:Request<{},AutoReviewConfig>;
  saveAutoReview:Request<{previous:AutoReviewConfig;value:AutoReviewConfig}>;
};
export type GatewayRequests = AutoReviewRequests & {
  gateways:Request<{},Gateway[]>;
  gatewayLogin:Request<{host:string; service?:string}>;
  gatewayLogout:Request<{host:string}>;
  gatewayRefresh:Request<{host:string},GatewayService[]>;
  gatewayServices:Request<Gateway>;
  setReviewTriage:Request<{host:string;previous:string}>;
};

export function isGateway(host:string) {
  return typeof host==="string" && host.length<=253 && (
    /^adb-\d+\.\d+\.azuredatabricks\.net$/.test(host) ||
    /^\d+\.\d+\.gcp\.databricks\.com$/.test(host) ||
    /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.(?:cloud\.databricks\.com|azuredatabricks\.net|gcp\.databricks\.com)$/.test(host));
}

export function defaultWorkspaceName(host:string) {
  return host.split(".",1)[0]!;
}

export function checkedWorkspaceName(value:string) {
  if (typeof value!=="string" || value.length>64 || /[\p{Cc}\p{Cf}/]/u.test(value))
    throw new Error("ワークスペース名は「/」や制御文字を含めず、64文字以内で入力してください。");
  return value.trim();
}

export function workspaceAddressHost(address:string) {
  const authority=address.trim().replace(/^https:\/\//i,"").split(/[/?#]/,1)[0]!.toLowerCase().replace(/:443$/,"");
  if (!isGateway(authority)) throw new Error("Databricks ワークスペースの HTTPS URL を入力してください。");
  return authority;
}

export function gatewayHost(address:string) {
  const host=address.trim().toLowerCase().replace(/^https:\/\//,"").replace(/\/$/,"");
  if (!isGateway(host)) throw new Error("Databricks ワークスペースの HTTPS URL を入力してください。");
  return host;
}

export function serviceName(name:string) {
  if (typeof name!=="string" || !/^[\w-]{1,255}(?:\.[\w-]{1,255}){2}$/.test(name)) {
    throw new Error("サービス名を catalog.schema.service の形式で入力してください。");
  }
  return name;
}
