export const meetingLinkFields = [
  {service:"default",key:"meetingLinkDefault",name:"",domain:""},
  {service:"googleMeet",key:"meetingLinkGoogleMeet",name:"Google Meet",domain:"meet.google.com"},
  {service:"zoom",key:"meetingLinkZoom",name:"Zoom",domain:"zoom.us"},
  {service:"teams",key:"meetingLinkTeams",name:"Microsoft Teams",domain:"teams.microsoft.com"},
  {service:"slack",key:"meetingLinkSlack",name:"Slack",domain:"slack.com"},
] as const;

export type MeetingLinkField = typeof meetingLinkFields[number];
export type MeetingLinkPreferences = Record<MeetingLinkField["key"],string>;
export type MeetingApplication = {id:string; name:string; service?:Exclude<MeetingLinkField["service"],"default">};
export type MeetingApplications = () => Promise<MeetingApplication[]>;
const applicationID = /^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*$/;

export function isMeetingApplication(value:unknown):value is MeetingApplication {
  if (!value || typeof value!=="object") return false;
  const {id,name,service} = value as MeetingApplication;
  return typeof id==="string" && id.length<=255 && applicationID.test(id) && typeof name==="string" && !!name.trim() &&
    (service===undefined || meetingLinkFields.some(field=>field.service!=="default" && field.service===service));
}

export const defaultMeetingLinks:MeetingLinkPreferences = {
  meetingLinkDefault:"system", meetingLinkGoogleMeet:"inherit", meetingLinkZoom:"inherit",
  meetingLinkTeams:"inherit", meetingLinkSlack:"inherit",
};

export function meetingLinkOptions(field:MeetingLinkField, applications:MeetingApplication[]) {
  const options = field.service === "default" ? ["system"] : ["inherit","system"];
  for (const app of applications) {
    if (!app.service || app.service === field.service) options.push(`application:${app.id}`);
  }
  return options;
}

export function validateMeetingLinks(settings:MeetingLinkPreferences) {
  for (const field of meetingLinkFields) {
    const target = settings[field.key];
    if (meetingLinkOptions(field,[]).includes(target)) continue;
    const id = target.slice("application:".length);
    if (!target.startsWith("application:") || id.length>255 || !applicationID.test(id)) throw new Error("会議リンクを開くアプリを確認してください。");
  }
}

export async function validateMeetingAppChanges(previous:MeetingLinkPreferences, next:MeetingLinkPreferences, load:MeetingApplications) {
  const changed = meetingLinkFields.filter(({key})=>next[key]!==previous[key] && next[key].startsWith("application:"));
  if (!changed.length) return;
  const installed = await load();
  if (changed.some(field=>!meetingLinkOptions(field,installed).includes(next[field.key]))) {
    throw new Error("選択したアプリは利用できません。会議リンクの設定を確認してください。");
  }
}

export function meetingLinkService(host:string) {
  return meetingLinkFields.find(({domain})=>domain && (host===domain || host.endsWith(`.${domain}`)));
}

export function meetingLinkApplications(host:string, settings:MeetingLinkPreferences) {
  const field = meetingLinkService(host);
  const specific = field ? settings[field.key] : "inherit";
  if (specific === "system") return [];
  const targets = new Set([specific,settings.meetingLinkDefault]);
  return [...targets].filter(value=>value.startsWith("application:")).map(value=>value.slice("application:".length));
}
