import type { CalendarProvider } from "../contract/calendar-selection";

export async function openCalendarApplication(provider:CalendarProvider) {
  const args = provider === "mac" ? ["-b", "com.apple.iCal"] : ["https://calendar.google.com/"];
  const launcher = Bun.spawn(["/usr/bin/open", ...args], {stdout:"ignore", stderr:"ignore", signal:AbortSignal.timeout(10_000)});
  return await launcher.exited === 0;
}

export function appleCalendarPage(identifier?:string) {
  if (typeof identifier!=="string" || !/^[A-Za-z0-9_:-]{1,1024}$/.test(identifier)) return;
  return `ical://ekevent/${identifier}?method=show&options=more`;
}

export function googleCalendarPage(link?:string) {
  if (typeof link!=="string" || link.length>4096 || /[\s\\]/.test(link)) return;
  const page=URL.parse(link);
  if (!page || page.username || page.password || !["https://www.google.com","https://calendar.google.com"].includes(page.origin)) return;
  if (!/^\/calendar\/(?:u\/\d+\/)?event$/.test(page.pathname) || !page.searchParams.get("eid")?.trim()) return;
  return page.href;
}

export function calendarPage({calendarPage:page,provider="mac"}:{calendarPage?:string;provider?:CalendarProvider}) {
  if (provider==="google") return googleCalendarPage(page);
  if (provider!=="mac" || typeof page!=="string" || page.length>1100) return;
  const identifier=page.match(/^ical:\/\/ekevent\/([^/]+)\?method=show&options=more$/)?.[1];
  return appleCalendarPage(identifier);
}
