import { attends } from "../src/contract/calendar-signals";
import { expect, test } from "bun:test";
import { GoogleAccount, googleKeychain, googleLocation, type GoogleClient } from "../src/platform/google";
import { googleCalendars, googleEvents } from "../src/platform/calendar";

test("development Google grants cannot replace another worktree or the packaged account",()=>{
  expect(googleLocation()).toEqual({service:"Dahlia Bun Google",name:"account"});
  expect(googleLocation("0123456789abcdef")).not.toEqual(googleLocation());
  expect(googleLocation("0123456789abcdef")).not.toEqual(googleLocation("fedcba9876543210"));
});

test.each([undefined,"0123456789abcdef"])("Google sign-in, grant isolation and disconnect for profile %s",async profile=>{
  let stored:string|null=null, subject="first", partial=false, refreshes=0, revoked=false;
  const vault={...googleKeychain(profile),get:async()=>stored,set:async(value:string)=>{stored=value;},remove:async()=>{stored=null;return true;}};
  let params:URLSearchParams;
  let reply:Promise<number>;
  const open=(url:string)=>{
    params=new URL(url).searchParams;
    const callback=params.get("redirect_uri");
    reply=fetch(`${callback}?state=wrong&code=unused`).then(async bad=>{
      expect(bad.status).toBe(400);
      return (await fetch(`${callback}?state=${params.get("state")}&code=authorized`)).status;
    });
    return true;
  };
  const account=new GoogleAccount("client","secret",vault,async(url,init)=>{
    expect(init.redirect).toBe("error");
    const body=init.body as URLSearchParams;
    if (url.pathname==="/token") {
      if (body.get("grant_type")==="refresh_token") {
        refreshes++;
        return Response.json({access_token:"renewed",expires_in:3600});
      }
      expect(body.get("code")).toBe("authorized");
      expect(new Bun.CryptoHasher("sha256").update(body.get("code_verifier")!).digest("base64url")).toBe(params.get("code_challenge")!);
      return Response.json({access_token:"temporary",refresh_token:"refresh",expires_in:30,scope:partial?"email":params.get("scope")});
    }
    if (url.pathname==="/v1/userinfo") return Response.json({sub:subject,email:"person@example.org"});
    if (url.pathname==="/revoke") { revoked=body.get("token")==="refresh";return new Response(); }
    expect(new Headers(init.headers).get("authorization")).toBe("Bearer renewed");
    return Response.json({});
  });
  let calendarChanges=0;
  const changed=()=>{calendarChanges++;};
  const calendar=await account.connect("calendar",open,changed);
  expect(calendarChanges).toBe(1);
  expect(await reply!).toBe(200);
  expect(params!.get("scope")).not.toContain("drive");
  expect(calendar).toMatchObject({calendar:true,drive:false});
  await expect(account.access("drive")).rejects.toThrow();
  partial=true;
  await expect(account.connect("drive",open)).rejects.toThrow();
  partial=false;subject="other";
  await expect(account.connect("drive",open)).rejects.toThrow("同じ");
  expect(await account.status()).toEqual(calendar);
  subject="first";
  expect(await account.connect("drive",open,changed)).toMatchObject({calendar:true,drive:true});
  expect(calendarChanges).toBe(1);
  expect(params!.get("scope")).toContain("drive.file");
  expect(params!.get("scope")).not.toContain("drive.readonly");
  const client=await account.access("drive");
  await expect(client.request("https://example.org/drive/v3/files")).rejects.toThrow();
  await expect(client.request("/calendar/v3/events")).rejects.toThrow();
  await Promise.all([client.request("/drive/v3/files"),client.request("/drive/v3/files")]);
  expect(refreshes).toBe(1);
  await expect(account.connect("drive",()=>{account.cancel();return true;})).rejects.toThrow("中止");
  await account.disconnect(()=>expect(stored).toBeNull());
  expect(revoked).toBe(profile === undefined);
  await expect(client.request("/drive/v3/files")).rejects.toThrow();
});

test("Google Calendar pages timed events, separates calendars and groups only related occurrences",async()=>{
  const now=Date.now(),start={dateTime:new Date(now+30_000).toISOString()},end={dateTime:new Date(now+3600_000).toISOString()};
  const first={id:"first",recurringEventId:"weekly",summary:"定例",start,end,location:"javascript:void(0)",
    htmlLink:"https://www.google.com/calendar/event?eid=fixture",
    organizer:{email:"host@example.org",displayName:"Host"},
    attendees:[{displayName:"田中",email:"Tanaka@example.org"},{email:"invited@example.org",responseStatus:"declined"},
      {displayName:"別館 2",resource:true,email:"room@example.org"},{displayName:"別館 3",resource:true,responseStatus:"declined"}]};
  const client:GoogleClient={namespace:"account",request:async path=>{
    if (path.includes("calendarList")) return Response.json({items:[{primary:true,id:"me"},{id:"team",summary:"Team"}]});
    expect(new URL(path,"https://localhost").searchParams.get("fields")).toContain("organizer(self,email,displayName)");
    if (path.includes("pageToken=more")) return Response.json({items:[{...first,id:"second",hangoutLink:"https://example.org/meeting"}]});
    return Response.json({nextPageToken:"more",items:[first,{...first,status:"cancelled"},{...first,start:{date:"2026-12-21"}},
      {...first,id:"declined",attendees:[{self:true,responseStatus:"declined",email:"HOST@example.org"},{displayName:"会議室",resource:true}]}]});
  }};
  expect((await googleCalendars(client)).map(item=>item.id)).toEqual(["primary","team"]);
  const items=await googleEvents(client,"team",now);
  expect(items).toHaveLength(3);
  expect(items[0]).toMatchObject({participants:"田中",participantNames:["田中"],rooms:["別館 2"],url:"",response:"unconfirmed",hasGuests:true,calendarPage:first.htmlLink});
  expect(items[0].attendees).toEqual([{email:"host@example.org",displayName:"Host"},{email:"invited@example.org"},{email:"tanaka@example.org",displayName:"田中"}]);
  expect(items[1].attendees).toEqual([]);
  expect(items[1]).toMatchObject({response:"declined",participants:"",rooms:["会議室"],hasGuests:false});
  expect(items[2].url).toBe("https://example.org/meeting");
  expect(items[2].calendarPage).toBe(first.htmlLink);
  expect(items[0].series).toBe(items[2].series);
  expect(items[0].event).not.toBe(items[2].event);
  expect(items[0].event).not.toBe((await googleEvents(client,"primary",now))[0].event);
});

test("an explicit range reaches Google and cancellation prevents fetching subsequent pages", async()=>{
  const from = Date.UTC(2028,0,1), to = from+14*86400_000;
  const event={id:"invite",start:{dateTime:new Date(to-5000).toISOString()},end:{dateTime:new Date(to+5000).toISOString()},
    transparency:"transparent",attendees:[{self:true,responseStatus:"tentative"}]};
  let calls=0;
  const abort = new AbortController();
  const client:GoogleClient={namespace:"fixture",request:async path=>{
    const params=new URL(path,"https://localhost").searchParams;
    expect(params.get("timeMin")).toBe(new Date(from).toISOString());
    expect(params.get("timeMax")).toBe(new Date(to).toISOString());
    expect(params.get("fields")).toContain("transparency");
    expect(params.get("fields")).toContain("htmlLink");
    expect(params.get("fields")).toContain("resource");
    if (++calls===2) abort.abort();
    return Response.json({items:[event],nextPageToken:calls>1 ? "another" : undefined});
  }};
  expect(await googleEvents(client,"team",from,to)).toMatchObject([{free:true,response:"tentative",participation:"invitee"}]);
  await expect(googleEvents(client,"team",from,to,abort.signal)).rejects.toThrow();
  expect(calls).toBe(2);
});

test("Google all-day dates are local and invitation links prefer video over escaped description text", async () => {
  const now = new Date(2026, 11, 21, 11).getTime();
  const event = {id:"day", start:{date:"2026-12-21"}, end:{date:"2026-12-22"}, eventType:"outOfOffice",
    organizer:{self:true}, attendees:[{displayName:"guest"}],
    description:'<a href="https://team.zoom.us/j/1?x=3&amp;y=7">会議</a><br>資料', location:"Room A"};
  const client: GoogleClient = {namespace:"test", request: async () => Response.json({items:[event,
    {...event, id:"conference", conferenceData:{entryPoints:[{entryPointType:"video", uri:"https://user:pass@example.com/"},
      {entryPointType:"video", uri:"https://meet.google.com/abc"}]}},
    {...event, id:"other", description:"https://zoom.us.other.example.org/ https://slack.com/docs"},
  ]})};
  const [day, video, other] = await googleEvents(client, "team", now);
  expect(day).toMatchObject({allDay:true, away:true, hasGuests:true, response:"accepted", location:"Room A", description:"会議\n資料",
    start:new Date(2026, 11, 21).getTime(), end:new Date(2026, 11, 22).getTime(), url:"https://team.zoom.us/j/1?x=3&y=7"});
  expect(video.url).toBe("https://meet.google.com/abc");
  expect(other.url).toBe("");
});

test("calendar participant filters include emails beyond the saved invitation limit",async()=>{
  const now=Date.now();
  const attendees=Array.from({length:1000},(_,i)=>({email:"a"+i+"@example.com",displayName:"Guest"}));
  attendees.push({email:"z@blocked.com",displayName:"External"});
  const items=[{id:"team",attendees:[...attendees,{self:true,email:"me@own.com",displayName:"Me"}],start:{dateTime:new Date(now+60000).toISOString()},end:{dateTime:new Date(now+120000).toISOString()}}];
  const [entry]=await googleEvents({namespace:"work",request:async()=>Response.json({items})},"primary",now);
  expect(entry!.attendees).toHaveLength(1000);
  expect(JSON.stringify(entry)).not.toContain("@blocked.com");
  expect(JSON.stringify(entry)).not.toContain("me@own.com");
  expect(attends(entry!,{acceptedOnly:false,conditions:[{field:"participant",operator:"excludes",value:"me@own.com"}]})).toBe(false);
  for (const operator of ["contains","excludes"] as const) {
    expect(attends(entry!,{acceptedOnly:false,conditions:[{field:"participant",operator,value:"@blocked.com"}]})).toBe(operator==="contains");
  }
});

test("Google invitations need an explicit unanswered status for the current participant",async()=>{
  const now=Date.now();
  const items=[{self:true,responseStatus:"needsAction"},{self:true},{self:false,responseStatus:"needsAction"}].map((person,id)=>({
    id:String(id),attendees:[person],start:{dateTime:new Date(now+60000).toISOString()},end:{dateTime:new Date(now+120000).toISOString()},
  }));
  const entries=await googleEvents({namespace:"work",request:async()=>Response.json({items})},"primary",now);
  expect(entries.filter(item=>item.participation==="invitee" && item.response==="unconfirmed")).toEqual([entries[0]!]);
});
