const meetingDomains = ["meet.google.com", "zoom.us", "teams.microsoft.com", "webex.com", "bluejeans.com",
  "whereby.com", "gotomeeting.com", "chime.aws"];

export function conferenceURL(value?: string) {
  if (!value || !URL.canParse(value)) return;
  const url = new URL(value);
  if (url.protocol === "https:" && !url.username && !url.password) return url;
}

export function conferenceIn(...fields: (string | undefined)[]) {
  for (const field of fields) {
    for (const [match] of field?.matchAll(/https:\/\/[^\s<>"']+/gi) ?? []) {
      const url = conferenceURL(match.replace(/[.,;:!?)\]}]+$/, ""));
      if (!url) continue;
      const matches = (domain: string) => url.hostname === domain || url.hostname.endsWith(`.${domain}`);
      if (meetingDomains.some(matches) || (matches("slack.com") && /^\/huddle(?:\/|$)/i.test(url.pathname))) return url.href;
    }
  }
  return "";
}
