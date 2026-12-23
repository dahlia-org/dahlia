import { expect, test } from "bun:test";
import { calendarAttendees, readAttendees } from "../src/contract/calendar-attendees";
import { Calendar } from "../src/main/calendar";
import { backupFixture } from "./fixtures/backup";
import { LibraryFixture } from "./fixtures/library";

const attendees = [{email:"alex@example.org",displayName:"Alex"},{email:"pat@example.net"}];
const event = {event:"weekly",series:"series",start:1000,end:5000,title:"Sync",participants:"Alex",url:"",attendees};

test("calendar creation seeds individual participants once without replacing manual edits",()=>{
  using fixture = new LibraryFixture();
  const {library} = fixture.store;
  const google = {...event,participants:"Lee, Alex, Pat",participantNames:["Lee, Alex","Pat"]};
  const id = library.link(google);
  expect(library.metadata(id).participants).toBe("Lee, Alex\nPat");
  expect(library.metadata(id).event?.participants).toBe(google.participants);
  library.organize({id,expectedParticipants:"Lee, Alex\nPat",participants:"Pat"});
  expect(()=>library.organize({id,expectedParticipants:"Lee, Alex\nPat",participants:""})).toThrow();
  expect(library.link(google)).toBe(id);
  library.unlink(id);
  library.link(google,id);
  expect(library.metadata(id).participants).toBe("Pat");
  const apple = library.link({...event,event:"mac",participants:"佐藤、鈴木"});
  expect(library.metadata(apple).participants).toBe("佐藤\n鈴木");
  library.organize({id,trashed:true});
  library.organize({id,trashed:false});
  const reopened = fixture.reopen();
  expect(reopened.library.metadata(id)).toMatchObject({trashed:false,participants:"Pat"});
  expect(reopened.library.metadata(apple).participants).toBe("佐藤\n鈴木");
});

test("invitees deduplicate by address and always exclude the owner and rooms",()=>{
  expect(calendarAttendees([{email:" Owner@example.org "},{email:"alex@example.org"},
    {email:"alex@EXAMPLE.org",displayName:" Alex "},{email:"pat@example.net"},
    {email:"OWNER@example.org",self:true},{email:"room@example.org",resource:true},{email:"room@example.org"},
    {displayName:"guest@example.org"},{email:"mailto:pat@example.net?cc=other@example.org"},
    {email:"invalid@"},{email:"@example.org"},{email:"bad..address@example.org"}])).toEqual(attendees);
  expect(readAttendees(JSON.stringify(attendees))).toEqual(attendees);
  for (const invalid of [null,{},[null],[...attendees,...attendees],[{email:"room@example.org",resource:true}]]) {
    expect(()=>readAttendees(JSON.stringify(invalid))).toThrow();
  }
});

test("invitees belong to the saved occurrence, not the current feed, meeting list or edited participant field",async()=>{
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const calendar = new Calendar(store,async()=>({entries:[event],missing:[]}),()=>{},()=>true);
  const api = calendar.requests(key=>store.requireMeeting(key));
  const slot = {id,event:event.event,start:event.start};
  store.library.link(event,id);
  store.library.organize({id,participants:"Present"});
  const metadata = store.library.metadata(id);
  expect(metadata.event?.invited).toBe(2);
  expect(JSON.stringify(metadata)).not.toContain("example.org");
  expect(await api.linkedAttendees(slot)).toEqual(attendees);
  expect(()=>api.linkedAttendees({...slot,start:2000})).toThrow();
  expect(()=>api.linkedAttendees({...slot,id:fixture.other})).toThrow();
  await api.unlinkEvent({id});
  expect(store.library.metadata(id).participants).toBe("Present");
  expect(()=>api.linkedAttendees(slot)).toThrow();
});

test("restore validates invitees atomically, preserves new snapshots and does not infer addresses for old ones",async()=>{
  using fixture = new LibraryFixture();
  const {store,id,root} = fixture;
  store.library.link(event,id);
  const generation = await store.backups.create();
  const snapshot = backupFixture(root,generation);
  store.library.unlink(id);
  const restoredId = ()=>store.library.search({series:event.series}).items[0]!.id;
  expect(await store.backups.restore(generation)).toBe(2);
  expect(store.library.attendees(restoredId(),event)).toEqual(attendees);
  store.library.unlink(restoredId());
  await snapshot.rewrite(`UPDATE calendar_links SET attendees='[{"email":"not-an-address"}]'`);
  await expect(store.backups.restore(generation)).rejects.toThrow();
  expect(store.library.search({}).items).toHaveLength(4);
  await snapshot.downgrade(9);
  expect(await store.backups.restore(generation)).toBe(2);
  expect(store.library.attendees(restoredId(),event)).toEqual([]);
  expect(store.library.metadata(restoredId()).event?.participants).toBe("Alex");
});
