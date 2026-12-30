import { expect, test } from "bun:test";
import { backupFixture } from "./fixtures/backup";
import type { SummarySource } from "../src/contract/library";
import { summaryByteLimit, readSummaryDocument, type SummaryDocument } from "../src/contract/summary-document";
import { localMCP } from "../src/main/local-mcp";
import { exportText } from "../src/main/library";
import { summaryFromMarkdown, summaryMarkdown } from "../src/storage/summary-markdown";
import { LibraryFixture } from "./fixtures/library";

const uuid = () => crypto.randomUUID();
const source: SummarySource = {provider:"fixture", model:"local", detail:"standard", language:"ja", revisions:[]};

function start({id, store}: LibraryFixture, body = "## 記録\n\n初版") {
  const key = {id, kind:"summary"} as const;
  const page = store.documents.save({...key, base:null, body}, "AI", source);
  const read = store.summaryDocuments.read(id);
  return {key, page, document:read.structured_summary!, token:read.summary_version!};
}

function complete(shot: string): SummaryDocument {
  const content = {text:"原文", transcript_ref:"00:12:01"};
  return {schema_version:3, title:"合意事項", description:"今期の計画", tags:["ＡＢＣ", "abc", "予算案"],
    sections:[{id:uuid(), heading:"第1部", blocks:[
      {id:uuid(), type:"heading", level:3, content}, {id:uuid(), type:"paragraph", content},
      {id:uuid(), type:"quote", content}, {id:uuid(), type:"bulleted_list", items:[content]},
      {id:uuid(), type:"numbered_list", items:[content]}, {id:uuid(), type:"checklist", items:[{...content, checked:true}]},
      {id:uuid(), type:"code", language:"sql", content:{text:"select '```'"}},
      {id:uuid(), type:"table", headers:[content], rows:[[{text:"a|b"}]]},
      {id:uuid(), type:"image", screenshot_id:shot, content},
    ]}], action_items:[{title:"確認", assignee:"担当"}],
    metadata:{generatedBy:"local_codex", inputTypes:["transcript"], request:{model:"original"}, response:{usage:{total_tokens:8}}}};
}

test.each(["## 節\n\n### 見出し\n\n- [x] 完了\n- [ ] 未定\n\n1. 先\n2. 後\n\n> 説明\n\n- ひとつ\n- ふたつ",
  "```md\n## not a section\n\n正文\n```", "\r\n旧版\r\n", "\n冒頭\n\n\n末尾\n", "本文 [Transcript 10:32:10]"])(
  "Markdown reads are stable and a no-op does not create a version: %s", body => {
    using fixture = new LibraryFixture();
    const {key, page, document, token} = start(fixture, body);
    expect(summaryMarkdown(document)).toBe(body);
    const store = fixture.reopen();
    expect(store.summaryDocuments.read(key.id)).toEqual({structured_summary:document, summary_version:token});
    expect(store.summaryDocuments.correct(key.id, token, document)).toMatchObject({changed:false, summary_version:token});
    expect(store.documents.read(key)).toEqual(page);
  });

test("MCP corrections preserve every block and provenance, require write access, and notify only once", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const {key, token} = start(fixture);
  const changes: string[] = [];
  store.preferences.save({...store.preferences.read(), mcp:"write"});
  const respond = localMCP(store, meeting => changes.push(meeting));
  const call = async (name:string, args:object, write=true) => JSON.parse((await respond(JSON.stringify({
    jsonrpc:"2.0", id:1, method:"tools/call", params:{name, arguments:args}}), write))!);
  const read = async () => (await call("get_meetings", {meeting_ids:[id, other], summary_format:"structured"})).result.structuredContent;
  const before = await read();
  expect(before.meetings[0].summary_version).toBe(token);
  expect(before.meetings[0].summary).toBeUndefined();
  expect(before.meetings[1].structured_summary).toBeUndefined();
  const document = complete(store.addShot(id, new Uint8Array([7]), 1200));
  const args = {meeting_id:id, expected_summary_version:token, structured_summary:document};
  const update = "update_meeting_summary";
  expect((await call(update, args, false)).error).toBeDefined();
  for (const extra of [{body:"mixed"}, {base:null}, {expected_summary_version:1}, {meeting_id:other}, {structured_summary:null}]) {
    expect((await call(update, {...args, ...extra})).result.isError).toBeTrue();
  }
  const result = (await call(update, args)).result.structuredContent;
  expect(result).toMatchObject({changed:true, meeting_id:id, title:document.title, description:document.description});
  expect(result.summary_version).not.toBe(token);
  expect((await read()).meetings[0]).toMatchObject({structured_summary:document, summary_version:result.summary_version,
    meeting:{name:document.title, tags:["ＡＢＣ", "予算案"], description:"今期の計画"}});
  expect((await call(update, args)).result.isError).toBeTrue();
  expect((await call(update, {...args, expected_summary_version:result.summary_version})).result.structuredContent.changed).toBeFalse();
  expect(changes).toEqual([id]);
  expect(store.library.search({query:"予算案"}).items[0]?.matched).toBe("labels");
  const page = store.documents.read(key);
  expect(page.source).toEqual(source);
  expect(page.history).toHaveLength(2);
  for (const part of ["### 原文", "[Transcript 00:12:01]", "- [x] 原文", "````sql", "a\\|b", "[Screenshot 1]", "確認 (担当)"]) {
    expect(page.body).toContain(part);
  }
  for (const simple of [true, false]) for (const query of ["予算案", "今期の計画"]) {
    const search = (await call("query_meetings", {simple, query})).result;
    expect(JSON.parse(search.content[0].text).meetings.map((row:{id:string}) => row.id)).toEqual([id]);
  }
  store.library.organize({id, trashed:true});
  expect((await read()).errors).toEqual([{index:0, id, code:"not_found"}]);
  expect((await call(update, {...args, expected_summary_version:result.summary_version})).result.isError).toBeTrue();
});

test("invalid structures and unavailable images cannot partially update a meeting", () => {
  using fixture = new LibraryFixture();
  const {id, other, store} = fixture;
  const {key, page, token, document} = start(fixture);
  const section = document.sections[0]!;
  const block = section.blocks[0]!;
  const shot = store.addShot(id, new Uint8Array([1]), 1000);
  store.documents.annotate({id, shot, hidden:true, caption:""});
  for (const extra of [{unrecognized:true}, {schema_version:2}, {tags:[" "]}, {description:"文".repeat(241)},
    {sections:[section, {...section, id:section.id.toUpperCase()}]}, {sections:[{...section, blocks:[block, block]}]},
    ...[{id:"x"}, {type:"other"}, {content:{text:"", transcript_ref:"00:60:00"}}, {content:{text:"あ".repeat(90_000)}}]
      .map(fields => ({sections:[{...section, blocks:[{...block, ...fields}]}]}))]) {
    expect(() => readSummaryDocument({...document, ...extra})).toThrow();
  }
  for (const next of [complete(shot), complete(store.addShot(other, new Uint8Array([1]), 1100)),
    {...document, title:"書換", description:"説明", sections:[]}]) {
    expect(() => store.summaryDocuments.correct(id, token, next)).toThrow();
  }
  expect(store.library.metadata(id).labels).toBeUndefined();
  expect(store.documents.read(key)).toEqual(page);
  expect(store.published.findMeeting(id)?.title).toBe("朝会");
});

test("only manual Markdown exports add meeting descriptions and tags to the meeting body", () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  start(fixture, "記録済みの要約");
  store.library.organize({id, labels:{description:"会議の説明", tags:["案件分類", "進捗会"], expected:null}});
  const request = {id, format:"markdown"} as const;
  expect(exportText(store, request)).toContain("会議の説明\n\n## タグ\n\n案件分類、進捗会");
  for (const purpose of ["context", "summary"] as const) {
    const body = exportText(store, request, purpose);
    expect(body).not.toContain("会議の説明");
    expect(body).not.toContain("案件分類");
    expect(body.includes("記録済みの要約")).toBe(purpose === "context");
  }
});

test("metadata edits and promoting a previous version invalidate old corrections without overwriting manual tags", () => {
  using fixture = new LibraryFixture();
  const {id, store} = fixture;
  const {key, page, document, token} = start(fixture);
  const summaries = store.summaryDocuments;
  store.edit({id, title:"手動", note:"予算"});
  expect(() => summaries.correct(id, token, document)).toThrow();
  const structured = {...document, title:"再訂正", description:"前", tags:["対象"]};
  const first = summaries.correct(id, summaries.read(id).summary_version!, structured);
  const labels = {description:"手動の説明", tags:["維持"], expected:store.library.metadata(id).labels!.revision};
  store.library.organize({id, labels});
  expect(() => store.library.organize({id, labels})).toThrow();
  expect(() => summaries.correct(id, first.summary_version, structured)).toThrow();
  const latest = summaries.correct(id, summaries.read(id).summary_version!, {...structured, action_items:[{title:"確認", assignee:""}]});
  const current = store.documents.read(key);
  const old = store.documents.save({...key, base:current.current, restoreFrom:page.currentVersion, body:page.body});
  const restored = store.documents.save({...key, base:old.current, restoreFrom:current.currentVersion, body:current.body});
  expect(restored.history).toEqual(current.history);
  expect(restored.source).toEqual(source);
  expect(summaries.read(id).structured_summary?.action_items).toEqual([{title:"確認", assignee:""}]);
  expect(store.published.findMeeting(id)).toMatchObject({title:"再訂正", description:"手動の説明", tags:["維持"]});
  expect(() => summaries.correct(id, latest.summary_version, document)).toThrow();
});

test("deleting screenshots keeps summary text, historical versions and backups readable",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {key,token}=start(fixture);
  const shot=store.addShot(id,Uint8Array.of(1),1000);
  const document=complete(shot);
  store.summaryDocuments.correct(id,token,document);
  const previous=store.documents.read(key);
  store.summaryDocuments.correct(id,store.summaryDocuments.read(id).summary_version!,{...document,title:"次の版"});
  const current=store.documents.read(key);
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const updated=store.documents.read(key);
  expect(updated.current).not.toBe(current.current);
  expect(updated.history).toEqual(current.history);
  expect(updated.body).toBe(current.body.replace("[Screenshot 1] ",""));
  expect(store.documents.read({...key,revision:previous.currentVersion}).body).toBe(updated.body);
  expect(store.summaryDocuments.read(id).structured_summary!.sections[0]!.blocks.at(-1)).toMatchObject({
    type:"paragraph",content:{text:"原文",transcript_ref:"00:12:01"},
  });
  expect(await store.backups.restore(await store.backups.create())).toBe(2);
});

test("backup remaps summary screenshots, keeps hidden references private and reads format 8", async () => {
  using fixture = new LibraryFixture();
  const {id, store, root} = fixture;
  const {key, token} = start(fixture);
  const shot = store.addShot(id, new Uint8Array([1]), 1000);
  const document = complete(shot);
  store.summaryDocuments.correct(id, token, document);
  const original = store.documents.read(key);
  store.documents.annotate({id, shot, hidden:true, caption:""});
  const generation = await store.backups.create();
  expect(await store.backups.restore(generation)).toBe(2);
  const restored = store.library.search({query:document.title}).items.find(item => item.id !== id)!.id;
  const copy = store.details(restored).shots[0]!.id;
  expect(copy).not.toBe(shot);
  expect(() => store.summaryDocuments.read(restored)).toThrow();
  store.documents.annotate({id:restored, shot:copy, hidden:false, caption:""});
  expect(store.summaryDocuments.read(restored).structured_summary!.sections[0]!.blocks.at(-1)).toMatchObject({screenshot_id:copy});
  expect(store.documents.read({...key, id:restored}).body).toBe(original.body);
  expect(store.library.metadata(restored).labels!.revision).not.toBe(store.library.metadata(id).labels!.revision);
  expect(store.published.findMeeting(restored)).toMatchObject({description:document.description, tags:["ＡＢＣ", "予算案"]});
  const {rewrite,downgrade} = backupFixture(root,generation);
  await rewrite("UPDATE summary_documents SET payload=json_set(payload,'$.sections[0].blocks[8].screenshot_id','missing')");
  await expect(store.backups.restore(generation)).rejects.toThrow();
  await rewrite("UPDATE summary_documents SET payload=json_set(payload,'$.sections[0].heading','mismatch')");
  await expect(store.backups.restore(generation)).rejects.toThrow();
  await rewrite("UPDATE meeting_labels SET tags='[null]'");
  await expect(store.backups.restore(generation)).rejects.toThrow();
  expect(store.library.search({}).items).toHaveLength(4);
  await downgrade(8);
  expect(await store.backups.restore(generation)).toBe(2);
  expect(store.library.search({}).items).toHaveLength(6);
});

test("restoring Markdown references inside structured text preserves identical fenced examples",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {token}=start(fixture);
  const shot=store.addShot(id,Uint8Array.of(1),1000);
  const document=complete(shot);
  const example=`![図](dahlia://images/${shot})`;
  document.sections[0]!.blocks.push({id:uuid(),type:"paragraph",content:{text:example}},
    {id:uuid(),type:"code",language:"md",content:{text:example}});
  store.summaryDocuments.correct(id,token,document);
  await store.backups.restore(await store.backups.create());
  const restored=store.library.search({query:document.title}).items.find(item=>item.id!==id)!.id;
  const copy=store.shots(restored)[0]!.id;
  const page=store.documents.read({id:restored,kind:"summary"});
  expect(page.body).toContain(`![図](dahlia://images/${copy})`);
  expect(page.body).toContain("```md\n"+example+"\n```");
  expect(store.summaryDocuments.forDisplay(page).imageMarkdown).toContain(`![Screenshot 1](dahlia://images/${copy})`);
});

test("deletion detaches Markdown images in history and structured text without editing examples",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const shot=store.addShot(id,Uint8Array.of(1),1000);
  const embed=`![画面](dahlia://images/${shot})`;
  const definition=`[画像]: <dahlia://images/${shot}>`;
  const sample="```md\n"+embed+"\n```";
  const {key,page,token}=start(fixture,`${embed} ![図][画像]\n\n${definition}\n\n${sample}`);
  const document=complete(shot);
  document.sections[0]!.blocks.push({id:uuid(),type:"paragraph",content:{text:embed+" ![図][画像]"}},
    {id:uuid(),type:"paragraph",content:{text:definition}},{id:uuid(),type:"code",language:"md",content:{text:embed}});
  store.summaryDocuments.correct(id,token,document);
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const current=store.documents.read(key);
  for (const {body} of [current,store.documents.read({...key,revision:page.currentVersion})]) {
    expect(body).toContain("画面 図");
    expect(body).toContain(sample);
    expect(body.replace(sample,"")).not.toContain(shot);
  }
  expect(summaryMarkdown(store.summaryDocuments.read(id).structured_summary!)).toBe(current.body);
  expect(await store.backups.restore(await store.backups.create())).toBe(2);
});

test("structured deletion respects heading, quote, table and list Markdown context",()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {key,token}=start(fixture);
  const shot=store.addShot(id,Uint8Array.of(1),1000);
  const embed=`![図](dahlia://images/${shot})`;
  const document=complete(shot);
  const section=document.sections[0]!;
  section.heading="    "+embed;
  section.blocks=[
    {id:uuid(),type:"heading",level:3,content:{text:"    "+embed}},
    {id:uuid(),type:"quote",content:{text:"一行目\n"+embed}},
    {id:uuid(),type:"table",headers:[{text:"資料"}],rows:[[{text:"A|B\n    "+embed}]]},
    {id:uuid(),type:"paragraph",content:{text:"    "+embed}},
    {id:uuid(),type:"checklist",items:[{text:embed,checked:true}]},
  ];
  store.summaryDocuments.correct(id,token,document);
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const updated=store.summaryDocuments.read(id).structured_summary!;
  expect(updated.sections[0]!.heading).toBe("    図");
  const body=store.documents.read(key).body;
  expect(body).toContain("###     図");
  expect(body).toContain("> 一行目\n> 図");
  expect(body).toContain("A\\|B<br>    図");
  expect(body).toContain("- [x] 図");
  expect(body).toContain("\n\n    "+embed);
  expect(body.split(shot)).toHaveLength(2);
  expect(summaryMarkdown(updated)).toBe(body);
});

test("structured table preserves the cell after a detached image containing a pipe",()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {key,token}=start(fixture);
  const shot=store.addShot(id,Uint8Array.of(1),1000);
  const document=complete(shot);
  document.sections[0]!.blocks=[{id:uuid(),type:"table",headers:[{text:"画像"},{text:"説明"}],
    rows:[[{text:`![A|B](dahlia://images/${shot})`},{text:"残す"}]]}];
  store.summaryDocuments.correct(id,token,document);
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const updated=store.summaryDocuments.read(id).structured_summary!;
  expect(updated.sections[0]!.blocks[0]).toMatchObject({rows:[[{text:"A|B"},{text:"残す"}]]});
  const body=store.documents.read(key).body;
  expect(body).toContain("| A\\|B | 残す |");
  expect(Bun.markdown.html(body)).toContain("<td>残す</td>");
});

test("caption definitions follow the display paragraph on restore and deletion, but examples stay literal",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {key,token}=start(fixture);
  const first=store.addShot(id,Uint8Array.of(1),1000);
  const second=store.addShot(id,Uint8Array.of(2),2000);
  const document=complete(first);
  const example="```md\n![例](dahlia://images/"+second+")\n```";
  document.sections[0]!.blocks=[
    {id:uuid(),type:"image",screenshot_id:first,content:{text:"[pic]: dahlia://images/"+second}},
    {id:uuid(),type:"paragraph",content:{text:"資料 ![図][pic]"}},
    {id:uuid(),type:"image",screenshot_id:first,content:{text:example}},
  ];
  store.summaryDocuments.correct(id,token,document);
  await store.backups.restore(await store.backups.create());
  const restored=store.library.search({query:document.title}).items.find(item=>item.id!==id)!.id;
  const copy=store.shots(restored).find(shot=>shot.created===2000)!.id;
  const page=store.documents.read({...key,id:restored});
  expect(page.body).toContain("[pic]: dahlia://images/"+copy);
  expect(page.body).toContain(example);
  expect(summaryMarkdown(store.summaryDocuments.read(restored).structured_summary!)).toBe(page.body);
  store.documents.deleteShots({id,shots:[{id:second,version:0}]});
  const current=store.documents.read(key);
  expect(current.body).toContain("資料 図");
  expect(current.body).toContain(example);
  expect(current.body.replace(example,"")).not.toContain(second);
  expect(summaryMarkdown(store.summaryDocuments.read(id).structured_summary!)).toBe(current.body);
});

test.each([".","|"])("detaching repeated %s near the payload limit leaves a readable version",async char=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {token,document,key}=start(fixture);
  const shot=store.addShot(id,Uint8Array.of(1),1);
  const alt=char.repeat(140);
  const content={text:"!["+alt+"](dahlia://images/"+shot+") "};
  document.sections[0]!.blocks=[{type:"paragraph",id:uuid(),content}];
  content.text+="x".repeat(summaryByteLimit-4-Buffer.byteLength(JSON.stringify(document)));
  store.summaryDocuments.correct(id,token,document);
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const page=store.documents.read(key);
  expect(page.body).toContain(alt);
  expect(page.body).not.toContain(shot);
  expect(summaryMarkdown(store.summaryDocuments.read(id).structured_summary!)).toBe(page.body);
  expect(await store.backups.restore(await store.backups.create())).toBe(2);
});

test("escaped Markdown destinations remap and detach in structured text and plain history",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const shot=store.addShot(id,Uint8Array.of(1),1);
  const text="\uFEFF💡 5![直接](dahlia\\://images/"+shot+")\n\n> ![図][pic] [共有][pic]\n>\n> [pic]:\n> <dahlia&#58;//images/"+shot+'> "題"';
  const {token,document,page,key}=start(fixture,text);
  document.sections[0]!.blocks=[{id:uuid(),type:"paragraph",content:{text}}];
  document.title="復元テスト";
  store.summaryDocuments.correct(id,token,document);
  await store.backups.restore(await store.backups.create());
  const restored=store.library.search({query:document.title}).items.find(item=>item.id!==id)!.id;
  const copy=store.shots(restored)[0]!.id;
  const restoredBody=store.documents.read({...key,id:restored}).body;
  expect(restoredBody.split(copy)).toHaveLength(3);
  expect(restoredBody).not.toContain(shot);
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  for (const revision of [undefined,page.currentVersion]) {
    const body=store.documents.read({...key,revision}).body;
    expect(body).not.toContain(shot);
    expect(body).toContain('\uFEFF💡 5直接\n\n> 図 [共有][pic]\n>\n> [pic]:\n> <> "題"');
  }
});

test.each([".","","|"])("deleting an image with alt \"%s\" preserves Local MCP access to near-limit plain Markdown",char=>{
  const alt=char.repeat(240);
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const shot=store.addShot(id,Uint8Array.of(1),1);
  const prefix="a\n!["+alt+"](dahlia://images/"+shot+")\nb";
  const size=Buffer.byteLength(JSON.stringify(summaryFromMarkdown(uuid(),store.meetingTitle(id)!,prefix)));
  const {key}=start(fixture,prefix+"x".repeat(summaryByteLimit-size-4));
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const updated=store.summaryDocuments.read(id);
  expect(summaryMarkdown(updated.structured_summary!)).toBe(store.documents.read(key).body);
  expect(store.documents.read(key).body).toContain(alt);
  expect(store.documents.read(key).body).not.toContain(shot);
  expect(store.summaryDocuments.correct(id,updated.summary_version!,updated.structured_summary)).toMatchObject({changed:false});
});
