import { normalizeRoute, type AutomationRoute } from "./automation";
import { intakeKind, isGateway, serviceName, type IntakeConnection, type ServiceRegistration } from "./gateway";
import { thinkingLevels, type ModelChoice } from "./provider";
import type { Request } from "./request";

export const intakeIntervals=[5,15,30,60,180,360,720,1440] as const;
export const slackScopes=["mentions","joined","all"] as const;
export const intakeLimit=20;
export const intakeToolPageSize=25;
export const intakeChanged="取り込み設定が変わりました。最新の状態を確認してください。";
export const unavailableSource="接続が解除されました。新しい取り込み元を追加してください。";
export const intakeRestricted="この Bot は event_record を使えないため、外部サービスから取り込めません。";
export type IntakeRule={
  route?:AutomationRoute;
  name:string; minutes:number; instructions:string; direct:boolean; senders:string[]; domains:string[];
  scope:typeof slackScopes[number]; include:string[]; exclude:string[];
};
export type IntakeDraft={agent:string; connection:ServiceRegistration; rule:IntakeRule; destination:ModelChoice};
export type IntakeTarget={agent:string; id:string; revision:number};
export type IntakeResult="running"|"success"|"limit"|"incomplete"|"failed"|"stopped"|"disconnected";
export type IntakeRun={id:string; started:number; since:number; finished:number|null; status:IntakeResult; observed:number; added:number};
export type IntakeSource=IntakeDraft & IntakeTarget & {
  enabled:boolean; keepToolDetails:boolean; due:number; since:number|null; last?:IntakeRun;
  binding?:{key:string; state:"assigned"|"unbound"|"retired"};
};
export type IntakeConnector={
  id:string; name:string; purpose:{en:string;ja?:string}; required:boolean; expected:string;
  kind:"mail"|"slack"|"other"|null; sources:{name:string; minutes:number}[];
  connection?:ServiceRegistration; configured:boolean;
};
export type IntakeAssignment={
  agent:string; connector:string; expected:string;
  assignment:{connection:ServiceRegistration; destination?:ModelChoice}|null;
};
export function canResume(source:IntakeSource) {
  return !source.binding || source.binding.state==="assigned";
}
export type IntakeHistory=IntakeRun & {prompt:string; response:string; destination:ModelChoice; toolCount:number; detailsCount:number};
export type IntakeRunTarget={agent:string; id:string; run:string};
export type IntakeToolCall={ordinal:number; name:string; failed:boolean; hasDetails:boolean};
export type IntakeToolDetails={input:string; result:string|null; inputTruncated:boolean; resultTruncated:boolean};
export type IntakeRequests={
  intakeSources:Request<{agent:string},IntakeSource[]>;
  intakeConnections:Request<{agent:string},IntakeConnection[]>;
  intakeConnectors:Request<{agent:string},IntakeConnector[]>;
  assignIntake:Request<IntakeAssignment>;
  saveIntake:Request<IntakeDraft & {previous?:Pick<IntakeTarget,"id"|"revision">; enabled:boolean; keepToolDetails?:boolean},string>;
  changeIntake:Request<IntakeTarget & {action:"pause"|"delete"|"run"|"stop"}>;
  intakeHistory:Request<{agent:string;id:string;before?:string},IntakeHistory[]>;
  intakeToolCalls:Request<IntakeRunTarget & {after?:number},IntakeToolCall[]>;
  intakeToolDetails:Request<IntakeRunTarget & {ordinal:number},IntakeToolDetails>;
  clearIntakeToolDetails:Request<IntakeRunTarget>;
  openIntakeItem:Request<{agent:string;task:string}>;
};

export function initialRule(service:string):IntakeRule {
  const kind=intakeKind(service);
  return {name:kind==="slack" ? "Slack" : kind==="mail" ? "Mail" : "MCP",minutes:30,instructions:"",direct:true,
    senders:[],domains:[],scope:"mentions",include:[],exclude:[]};
}

export function sameRegistration(left:ServiceRegistration,right:ServiceRegistration) {
  return left.host===right.host && left.service===right.service && left.registration===right.registration;
}

function invalid():never { throw new Error("取り込み元の条件を確認してください。"); }

function tokens(values:string[],prefix:RegExp) {
  if (!Array.isArray(values) || values.length>100) invalid();
  return [...new Set(values.map(value=>{
    if (typeof value!=="string" || value.length>255) invalid();
    const token=value.trim().replace(prefix,"").trim().toLowerCase();
    if (!token || /[\s,]/.test(token)) invalid();
    return token;
  }))];
}

export function normalizeRule(service:string,input:IntakeRule):IntakeRule {
  const kind=intakeKind(serviceName(service));
  if (!kind || !Number.isSafeInteger(input.minutes) || input.minutes<5 || input.minutes>525600 || typeof input.name!=="string" ||
      !input.name.trim() || input.name.length>512 || /[\r\n]/.test(input.name) || typeof input.instructions!=="string" || input.instructions.length>32000) invalid();
  const rule={...initialRule(service),name:input.name.trim(),minutes:input.minutes,instructions:input.instructions.trim()};
  if (input.route!==undefined) rule.route=normalizeRoute(input.route);
  if (kind==="slack") {
    if (!slackScopes.includes(input.scope)) invalid();
    rule.scope=input.scope;
    rule.include=rule.scope==="mentions" ? [] : tokens(input.include,/^#/);
    rule.exclude=tokens(input.exclude,/^#/);
    if (rule.scope==="all" && !rule.include.length && !rule.instructions) throw new Error("対象チャンネルか補足を指定してください。");
  } else {
    if (kind==="other" && !rule.instructions) throw new Error("実行する指示を入力してください。");
    if (typeof input.direct!=="boolean") invalid();
    rule.direct=kind==="mail" && input.direct;
    rule.senders=tokens(input.senders,/^$/);
    rule.domains=tokens(input.domains,/^@/);
    if (rule.domains.some(domain=>!/^([a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]+$/.test(domain)) ||
        kind==="mail" && rule.senders.some(sender=>!/^([^@]+)@([^@]+)$/.test(sender))) invalid();
  }
  return rule;
}

export function normalizeDestination(destination:IntakeDraft["destination"]):IntakeDraft["destination"] {
  if (!destination || typeof destination!=="object") invalid();
  const {provider,model,thinking}=destination;
  if (![model,provider].every(value=>typeof value==="string" && value.trim() && value.length<=512) ||
      thinking!==undefined && !thinkingLevels.includes(thinking)) invalid();
  return {provider,model,thinking};
}

export function normalizeIntake({agent,connection,rule,destination}:IntakeDraft):IntakeDraft {
  const {host,service,registration}=connection;
  if (!isGateway(host) || typeof registration!=="string" || !registration || registration.length>255) invalid();
  return {agent,connection:{host,service,registration},rule:normalizeRule(service,rule),destination:normalizeDestination(destination)};
}

export function acceptsSender({senders,domains}:IntakeRule,sender:unknown) {
  if (!senders.length && !domains.length) return true;
  if (typeof sender!=="string") return false;
  const value=sender.trim().toLowerCase();
  if (senders.includes(value)) return true;
  const domain=/^[^@\s]+@([^@\s]+)$/.exec(value)?.[1];
  return !!domain && domains.some(allowed=>domain===allowed || domain.endsWith(`.${allowed}`));
}

export function intakeRequest(service:string,rule:IntakeRule,since?:number) {
  const kind=intakeKind(service);
  const lines=[`Source: ${rule.name} (${service}). Read new incoming items since ${since===undefined ? "<last successful check>" : new Date(since).toISOString()}.`];
  if (kind==="mail" && rule.direct) lines.push("Only mail explicitly addressed to me in To or Cc, not groups or mailing lists.");
  if (kind==="slack") {
    lines.push({mentions:"Only mentions and DMs.",joined:"Include channels I belong to, mentions and DMs.",all:"Include channels I have not joined, mentions and DMs."}[rule.scope]);
    if (rule.include.length) lines.push(`Limit channel messages to ${rule.include.join(", ")}; keep mentions and DMs in scope.`);
    if (rule.exclude.length) lines.push(`Never read these channels, even for mentions: ${rule.exclude.join(", ")}.`);
  } else if (rule.senders.length || rule.domains.length) {
    const filters=[rule.senders.length && `sender is one of ${rule.senders.join(", ")}`,rule.domains.length && `sender domain is ${rule.domains.join(", ")} or a subdomain`];
    lines.push(`Only when ${filters.filter(Boolean).join(" OR ")}. Provide the exact sender in event_record.`);
  }
  if (rule.instructions) lines.push(rule.instructions);
  else if (kind==="slack") lines.push("Select Slack messages that need my reply or action, and changes to deadlines.");
  else if (kind==="mail") lines.push("Select emails that need my reply or action, and changes to deadlines.");
  lines.push("Use event_record once per selected item to add it to the Bot's event inbox. If nothing matches, record nothing.");
  return lines.join("\n");
}
