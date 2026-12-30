export type CalendarAttendee = {email:string; displayName?:string};
type Person = {email?:string; displayName?:string; self?:boolean; resource?:boolean};

function address(raw:unknown) {
  if (typeof raw !== "string") return;
  const value = raw.trim();
  if (value.length > 254 || /[^\x21-\x7e]/.test(value)) return;
  const [local,domain,extra] = value.toLowerCase().split("@");
  if (!local || !domain || extra !== undefined || local.length > 64 || !/^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+$/.test(local) ||
      local.startsWith(".") || local.endsWith(".") || local.includes("..")) return;
  const labels = domain.split(".");
  if (labels.length < 2 || labels.some(label => !/^[a-z0-9-]{1,63}$/.test(label) || label.startsWith("-") || label.endsWith("-"))) return;
  return `${local}@${domain}`;
}

const graphemes = new Intl.Segmenter(undefined,{granularity:"grapheme"});

function nameOf(raw:unknown) {
  if (typeof raw !== "string") return;
  const name = raw.trim();
  if (name.length <= 500) return name || undefined;
  const last = graphemes.segment(name).containing(500);
  return name.slice(0,last?.index ?? 500) || undefined;
}

export function calendarAttendees(people:Person[]) {
  const invited = new Map<string,CalendarAttendee>();
  const excluded = new Set<string>();
  for (const person of people) {
    const email = address(person.email);
    if (!email) continue;
    if (person.self || person.resource) {
      excluded.add(email);
      invited.delete(email);
    } else if (!excluded.has(email)) {
      const displayName = nameOf(person.displayName);
      if (displayName || !invited.has(email)) invited.set(email,displayName ? {email,displayName} : {email});
    }
  }
  return [...invited.keys()].sort().slice(0,1000).map(email => invited.get(email)!);
}

// Local filter data includes self and is never serialized with the invitation list.
export const participantFields=Symbol("participantFields");
export function eventAttendees(people:Person[]) {
  const fields=people.flatMap(person=>person.resource ? [] : [person.displayName,person.email])
    .filter((value):value is string=>typeof value==="string" && !!value.trim());
  return {attendees:calendarAttendees(people),[participantFields]:fields};
}

export function readAttendees(source:unknown):CalendarAttendee[] {
  if (typeof source !== "string" || source.length > 4_000_000) throw new Error("Invalid calendar attendees");
  const entries:unknown = JSON.parse(source);
  if (!Array.isArray(entries) || entries.length > 1000 || entries.some(person => !person || typeof person.email !== "string" ||
    (person.displayName !== undefined && typeof person.displayName !== "string"))) throw new Error("Invalid calendar attendees");
  const people = calendarAttendees(entries);
  if (JSON.stringify(people) !== JSON.stringify(entries)) throw new Error("Invalid calendar attendees");
  return people;
}
