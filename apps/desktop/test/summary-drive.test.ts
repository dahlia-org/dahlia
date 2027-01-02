import { expect, test } from "bun:test";
import { driveHtml, summaryMedia, summaryDrive } from "../src/platform/summary-drive";
import { summaryExportRequests, uploadDrive, summaryDriveJobs, driveShutdown, type SummaryFileServices } from "../src/main/summary-export";
import { LibraryFixture, testImage } from "./fixtures/library";

function setup(fixture:LibraryFixture,extra="",renderMermaid?:(source:string)=>Promise<string|null>) {
  const {id,store,other}=fixture;
  const shot=store.addShot(id,testImage("jpeg",9),1);
  store.editImage(id,shot,0,{left:0,top:0,right:0.5,bottom:1},testImage("webp",1),"");
  const hidden=store.addShot(id,testImage("jpeg",2),2);
  store.documents.annotate({id,shot:hidden,hidden:true,caption:"hidden"});
  const foreign=store.addShot(other,testImage("jpeg",3),3);
  const image=(id:string)=>`![資料](dahlia://images/${id})`;
  const body=`# 初版\n\n${image(shot)} ${image(hidden)} ${image(foreign)}\n\n![A & B <img src=x>](https://example.invalid/bad) <img src="file:///bad"> [x](javascript:alert)${extra}`;
  const key={id,kind:"summary"} as const;
  const revision=store.documents.save({...key,body,base:null}).current!;
  const current=store.documents.save({...key,body:"最新版",base:revision}).current!;
  const target={id,current,revision};
  const uploads:string[]=[];
  const writes:unknown[]=[];
  const state={email:"demo@example.invalid",verify:true,change:()=>{},afterRead:()=>{},afterAdd:()=>{},transcript:""};
  const services:SummaryFileServices={store,renderMermaid,chooseDirectory:async()=>[],showItemInFolder:()=>{},openInObsidian:async()=>false,
    png:async data=>{
      expect(data).toEqual(testImage("webp",1));
      state.change();
      return testImage("png",4);
    },
    drive:()=>summaryDrive(async()=>({token:"private-token",project:"quota-project"}),async(url,init)=>{
      expect(new Headers(init.headers).get("X-Goog-User-Project")).toBe("quota-project");
      expect(init.redirect).toBe("error");
      expect(new Headers(init.headers).get("Authorization")).toBe("Bearer private-token");
      if (url.startsWith("https://www.googleapis.com/drive/v3/about?")) return Response.json({user:{emailAddress:state.email}});
      if (url.startsWith("https://docs.googleapis.com/v1/documents/new?includeTabsContent=true")) {
        state.afterRead();
        const inlineObjects=Object.fromEntries(Array.from(uploads[0]!.matchAll(/<img /g),(_,i)=>
          [i,{inlineObjectProperties:{embeddedObject:state.verify ? {imageProperties:{}} : {}}}]));
        const content=state.transcript.split("\n").map(line=>({paragraph:{elements:[{textRun:{content:line+"\n"}}]}}));
        return Response.json({revisionId:"v1",tabs:[
          {tabProperties:{tabId:"first",title:writes.length ? "要約" : "Tab 1"},documentTab:{inlineObjects}},
          ...writes.length ? [{tabProperties:{tabId:"second",title:"文字起こし"},documentTab:{body:{content}}}] : [],
        ]});
      }
      if (url==="https://docs.googleapis.com/v1/documents/new:batchUpdate" && init.method==="POST") {
        writes.push(JSON.parse(String(init.body)));
        if (writes.length===1) state.afterAdd();
        return Response.json({writeControl:{requiredRevisionId:"v2"},replies:[{},{addDocumentTab:{tabProperties:{tabId:"second"}}}]});
      }
      expect(url).toBe("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id");
      expect(init.method).toBe("POST");
      const boundary=new Headers(init.headers).get("Content-Type")!.split("boundary=")[1];
      expect(String(init.body)).toEndWith(`--${boundary}--\r\n`);
      uploads.push(String(init.body));
      return Response.json({id:"new"});
    }),
  };
  const api={...summaryExportRequests(services),uploadSummaryDrive:(input:Parameters<typeof uploadDrive>[1])=>uploadDrive(services,input)};
  return {target,shot,uploads,writes,state,api,services};
}

test("Drive sends only the reviewed version and visible crop as a Google Doc and verifies its image",async()=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads}=setup(fixture);
  const preview=await api.previewSummaryDrive(target);
  expect(preview).toMatchObject({email:"demo@example.invalid",title:"朝会",images:1});
  expect(JSON.stringify(preview)).not.toContain("private-token");
  expect(uploads).toHaveLength(0);
  expect(await api.uploadSummaryDrive({...target,...preview})).toEqual({href:"https://docs.google.com/document/d/new/edit",verified:true});
  expect(uploads).toHaveLength(1);
  const sent=uploads[0]!;
  expect(sent).toContain('{"name":"朝会","mimeType":"application/vnd.google-apps.document"}');
  expect(sent).toContain("<h1>初版</h1>");
  expect(sent).toContain("A &amp; B &lt;img src=x&gt;");
  expect(sent).toContain(`src="data:image/png;base64,${Buffer.from(testImage("png",4)).toString("base64")}"`);
  expect(sent.match(/<img /g)).toHaveLength(1);
  for (const secret of ["private-token","dahlia:","https://example.invalid","javascript:","予算","最新版"]) expect(sent).not.toContain(secret);
});

test("Drive excludes definition-only summaries but accepts literal code after image deletion",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {api,uploads,shot,services}=setup(fixture);
  const key={id,kind:"summary"} as const;
  const body=`![][a]\n\n[a]: dahlia://images/${shot}\n\n<!-- note -->`;
  const revision=store.documents.save({...key,base:store.documents.current(key),body}).current!;
  const current=store.documents.save({...key,base:revision,body:body+"\n\n```md\n[a]: <>\n```"}).current!;
  const preview=await api.previewSummaryDrive({id,current,revision});
  expect(preview.images).toBe(1);
  store.documents.annotate({id,shot,hidden:true,caption:""});
  await expect(api.previewSummaryDrive({id,current,revision})).rejects.toThrow("保存済み");
  await expect(uploadDrive(services,{id,current,revision,...preview})).rejects.toThrow("保存済み");
  store.documents.deleteShots({id,shots:[{id:shot,version:1}]});
  const target={id,current:store.documents.current(key)!};
  await expect(api.previewSummaryDrive({...target,revision})).rejects.toThrow("保存済み");
  expect(await api.previewSummaryDrive({...target,revision:current})).toMatchObject({images:0});
  expect(uploads).toHaveLength(0);
});

test("Drive preview counts visible occurrences even when they use the same file",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {target,api,shot,uploads}=setup(fixture);
  const image=`![図](dahlia://images/${shot})`;
  const current=store.documents.save({id,kind:"summary",base:target.current,body:image+" "+image+" `"+image+"`"}).current!;
  const preview=await api.previewSummaryDrive({id,current});
  expect(preview.images).toBe(2);
  await api.uploadSummaryDrive({id,current,...preview});
  expect(uploads[0]!.match(/<img /g)).toHaveLength(2);
});

test.each(["account","during preparation","hidden","crop","trash"])("Drive stops if %s changes after review",async change=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {target,api,uploads,shot,state}=setup(fixture);
  const preview=await api.previewSummaryDrive(target);
  if (change==="account") state.email="other@example.invalid";
  if (change==="during preparation") state.change=()=>{state.email="next@example.invalid";};
  if (change==="hidden") state.change=()=>store.documents.annotate({id,shot,hidden:true,caption:""});
  if (change==="crop") state.change=()=>store.editImage(id,shot,1,null,null,"");
  if (change==="trash") store.library.organize({id,trashed:true});
  await expect(api.uploadSummaryDrive({...target,...preview})).rejects.toThrow();
  expect(uploads).toHaveLength(0);
});

test("a missing imported image keeps the created document link and reports incomplete verification",async()=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads,state}=setup(fixture);
  state.verify=false;
  const preview=await api.previewSummaryDrive(target);
  expect(await api.uploadSummaryDrive({...target,...preview})).toEqual({href:"https://docs.google.com/document/d/new/edit",verified:false});
  expect(uploads).toHaveLength(1);
});

function addTranscript({id,store}:LibraryFixture) {
  const {recording}=store.beginRecording(id);
  store.recordings.started(recording,1000);
  const save=(text:string)=>store.recordings.saveTranscript(recording,[{source:"mic",startMs:1000,endMs:2000,text}]);
  save("初稿");
  save("資料 **A** 🚀");
  store.recordings.finish(recording,"finished");
  const {recording:second}=store.beginRecording(id);
  store.recordings.started(second,61000);
  store.recordings.saveTranscript(second,[{source:"system",startMs:5000,endMs:7000,text:"確認しました。"}]);
  store.recordings.finish(second,"finished");
  return ()=>save("変更後");
}

test("Drive adds current transcripts from all recordings in one tab and checks the full result",async()=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads,writes,state}=setup(fixture);
  addTranscript(fixture);
  const preview=await api.previewSummaryDrive(target);
  expect(preview.transcriptDigest).toBeTruthy();
  expect(JSON.stringify(preview)).not.toContain("資料");
  state.transcript="00:00:01 マイク 資料 **A** 🚀\n00:01:05 Mac 確認しました。";
  expect(await api.uploadSummaryDrive({...target,...preview})).toMatchObject({verified:true,transcriptVerified:true});
  expect(uploads).toHaveLength(1);
  expect(uploads[0]).not.toContain("資料 **A**");
  expect(writes).toEqual([
    {writeControl:{requiredRevisionId:"v1"},requests:[
      {updateDocumentTabProperties:{tabProperties:{tabId:"first",title:"要約"},fields:"title"}},
      {addDocumentTab:{tabProperties:{title:"文字起こし",index:1}}},
    ]},
    {writeControl:{requiredRevisionId:"v2"},requests:[{insertText:{location:{tabId:"second",index:1},text:state.transcript}}]},
  ]);
});

test("opting out uploads only the summary even when a transcript is available",async()=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads,writes}=setup(fixture);
  addTranscript(fixture);
  const preview=await api.previewSummaryDrive(target);
  await api.uploadSummaryDrive({...target,...preview,transcriptDigest:undefined});
  expect(uploads).toHaveLength(1);
  expect(uploads[0]).not.toContain("確認しました");
  expect(writes).toHaveLength(0);
});

test("Drive stops before creating a file if the transcript changes during image conversion",async()=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads,state}=setup(fixture);
  state.change=addTranscript(fixture);
  const preview=await api.previewSummaryDrive(target);
  await expect(api.uploadSummaryDrive({...target,...preview})).rejects.toThrow("文字起こしが変わりました");
  expect(uploads).toHaveLength(0);
});

test.each(["changed","truncated"])("Drive keeps the document link if the transcript is %s after creation",async issue=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads,writes,state}=setup(fixture);
  const change=addTranscript(fixture);
  if (issue==="changed") state.afterAdd=change;
  state.transcript="00:00:01 マイク 資料 **A** 🚀";
  const preview=await api.previewSummaryDrive(target);
  expect(await api.uploadSummaryDrive({...target,...preview})).toEqual({
    href:"https://docs.google.com/document/d/new/edit",verified:true,transcriptVerified:false,
  });
  expect(uploads).toHaveLength(1);
  expect(writes).toHaveLength(issue==="changed" ? 1 : 2);
});

test("Drive replaces only Mermaid blocks in place and counts the diagrams alongside screenshots",async()=>{
  using fixture=new LibraryFixture();
  const blocks=["", "", "    indented code", "", "````markdown", "```mermaid", "example", "```", "````",
    "", "> ~~~Mermaid", "> flowchart LR", "> A-->B", "> ~~~", "", "間の段落", "",
    "```mermaid", "sequenceDiagram", "  A->>B: 確認", "```", "", "```js", "normal()", "```"];
  const rendered:string[]=[];
  const {target,api,uploads}=setup(fixture,blocks.join("\n"),async source=>{
    rendered.push(source);
    return Buffer.from(testImage("png",rendered.length)).toString("base64");
  });
  const preview=await api.previewSummaryDrive(target);
  expect(preview).toMatchObject({images:1,mermaidBlocks:2});
  expect(await api.uploadSummaryDrive({...target,...preview})).toMatchObject({verified:true});
  expect(rendered).toEqual(["flowchart LR\nA-->B","sequenceDiagram\n  A->>B: 確認"]);
  const sent=uploads[0]!;
  expect(sent.match(/<img /g)).toHaveLength(3);
  expect(sent).toMatch(/indented code.*example.*<blockquote>.*<img alt="Mermaid".*間の段落.*<img alt="Mermaid".*normal\(\)/s);
  expect(sent).not.toContain("flowchart LR");
  expect(sent).not.toContain("sequenceDiagram");
});

test("invalid diagram output prevents Drive creation without losing the source",async()=>{
  using fixture=new LibraryFixture();
  const {target,api,uploads}=setup(fixture,"\n\n```mermaid\ninvalid\n```",async()=>'bad" src="https://example.invalid');
  const preview=await api.previewSummaryDrive(target);
  await expect(api.uploadSummaryDrive({...target,...preview})).rejects.toThrow("Mermaid");
  expect(uploads).toHaveLength(0);
  expect(fixture.store.summaryExports.markdown(target).body).toContain("invalid");
});

test("invalid Mermaid stays escaped in place between PNG diagrams without affecting verification",async()=>{
  using fixture=new LibraryFixture();
  const extra=["","", "~~~mermaid","flowchart LR","A-->B","~~~", "", "```mermaid",
    "flowchart TD","  A[未完了 <img src=x> & B","```", "", "~~~mermaid","sequenceDiagram","A->>B: 確認","~~~"].join("\n");
  const {target,api,uploads}=setup(fixture,extra,async source=>source.includes("未完了") ? null :
    Buffer.from(testImage("png",1)).toString("base64"));
  const preview=await api.previewSummaryDrive(target);
  expect(preview).toMatchObject({images:1,mermaidBlocks:3});
  expect(await api.uploadSummaryDrive({...target,...preview})).toMatchObject({verified:true});
  const html=uploads[0]!;
  expect(html.match(/<img /g)).toHaveLength(3);
  expect(html).toContain('<pre><code class="language-mermaid"><span');
  expect(html).toContain("font-family:'Courier New'");
  expect(html).toContain('flowchart TD\n  A[未完了 &lt;img src=x&gt; &amp; B\n</span></code></pre>');
  expect(html).toMatch(/<img alt="Mermaid".*未完了.*<img alt="Mermaid"/s);
});

test("a Mermaid rendering limit leaves code while adjacent diagrams still export",async()=>{
  using fixture=new LibraryFixture();
  const extra=["","","~~~mermaid","too many edges","~~~","","~~~mermaid","flowchart LR","A-->B","~~~"].join("\n");
  const {target,api,uploads}=setup(fixture,extra,async source=>{
    if (source.includes("too many")) throw new Error("LIMIT");
    return Buffer.from(testImage("png",1)).toString("base64");
  });
  await api.uploadSummaryDrive({...target,...await api.previewSummaryDrive(target)});
  expect(uploads[0]).toMatch(/<pre><code class="language-mermaid">.*too many edges.*<img alt="Mermaid"/s);
});

test("OCR completion during image preparation preserves the reviewed Drive export",async()=>{
  using fixture=new LibraryFixture();
  const {target,shot,api,state,uploads}=setup(fixture);
  const preview=await api.previewSummaryDrive(target);
  state.change=()=>fixture.store.editImage(fixture.id,shot,1,{left:0,top:0,right:0.5,bottom:1},testImage("webp",1),"OCR");
  await api.uploadSummaryDrive({...target,...preview});
  expect(uploads).toHaveLength(1);
});

test("shutdown aborts an in-flight Drive request and prevents subsequent requests",async()=>{
  const controller=new AbortController();
  let requests=0;
  const drive=await summaryDrive(async()=>({token:"fixture",project:""}),async(url,init)=>{
    requests++;
    if (url.includes("/about?")) return Response.json({user:{emailAddress:"fixture@example.invalid"}});
    return new Promise((_resolve,reject)=>init.signal!.addEventListener("abort",()=>reject(new Error("shutdown"))));
  },controller.signal);
  const pending=drive.upload("test","body",0);
  controller.abort();
  await expect(pending).rejects.toThrow();
  await expect(drive.upload("test","body",0)).rejects.toThrow();
  expect(requests).toBe(2);
});

test("GFM footnote images and Mermaid blocks follow rendered order without external requests",async()=>{
  const id=crypto.randomUUID();
  const markdown=["注[^a]","",`[^a]: ![図](dahlia://images/${id})`,"","    ~~~mermaid","    flowchart LR","    A-->B","    ~~~","","~~~ts","plain","~~~"].join("\n");
  const image="data:image/jpeg;base64,"+Buffer.from(testImage("jpeg")).toString("base64");
  const {html,images}=await driveHtml(markdown,new Map([[id,image]]),async()=>Buffer.from(testImage("png",1)).toString("base64"));
  expect(images).toBe(2);
  expect(html).toContain(image);
  expect(html).toMatch(/plain.*<img [^>]*alt="図".*<img [^>]*alt="Mermaid"/s);
  expect(html).not.toContain("dahlia://");
});

test("GFM export accepts only selected image bytes and HTTP links, even in footnotes",async()=>{
  const text='A[^n]\n\n[^n]: ![x](data:image/png;base64,AAAA) ![y](https://bad.invalid/img) [bad](javascript:alert) [ok](https://good.invalid/)';
  const {html,images}=await driveHtml(text,new Map());
  expect(images).toBe(0);
  expect(html).not.toMatch(/javascript:|bad\.invalid|data:image|<img/);
  expect(html).toContain('href="https://good.invalid/"');
});

test("only footnotes reachable from displayed GFM cells authorize screenshot bytes",async()=>{
  const id=crypto.randomUUID();
  const image="![資料](dahlia://images/"+id+")";
  const sources=new Map([[id,"data:image/jpeg;base64,AA=="]]);
  for (const prefix of ["[^a]: unused[^b]","|x|\n|---|\n|y|[^b]|"]) {
    const body=prefix+"\n\n[^b]: "+image;
    expect(summaryMedia(body).occurrences.size).toBe(0);
    expect((await driveHtml(body,sources)).images).toBe(0);
  }
  const body="see[^a]\n\n[^a]: see[^b]\n\n[^b]: "+image;
  expect(summaryMedia(body).occurrences).toEqual(new Map([[id,1]]));
  expect((await driveHtml(body,sources)).images).toBe(1);
});

test("Drive rechecks each crop before reading even if it would be restored before posting",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const a=store.addShot(id,testImage("webp",1),3);
  const b=store.addShot(id,testImage("jpeg",2),2);
  const c=store.addShot(id,testImage("webp",3),1);
  const crop={left:0,top:0,right:.5,bottom:1};
  store.editImage(id,b,0,crop,testImage("jpeg",4),"");
  const body=[a,b,c].map(shot=>"![image](dahlia://images/"+shot+")").join("\n\n");
  const current=store.documents.save({id,kind:"summary",base:null,body}).current!;
  let conversions=0,uploads=0;
  const services:SummaryFileServices={store,chooseDirectory:async()=>[],showItemInFolder(){},openInObsidian:async()=>false,
    png:async()=>{
      if (!conversions++) store.editImage(id,b,1,null,null,"");
      else store.editImage(id,b,2,crop,testImage("jpeg",4),"");
      return testImage("png");
    },
    drive:async()=>({email:"demo@example.invalid",upload:async()=>{uploads++;throw Error();}})};
  const preview=await summaryExportRequests(services).previewSummaryDrive({id,current});
  await expect(uploadDrive(services,{id,current,...preview})).rejects.toThrow("画像が変更");
  expect(conversions).toBe(1);
  expect(uploads).toBe(0);
});

test("manual exports keep the approved version through head changes before upload and before the transcript tab",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {target,services,state,writes,uploads}=setup(fixture);
  addTranscript(fixture);
  state.transcript="00:00:01 マイク 資料 **A** 🚀\n00:01:05 Mac 確認しました。";
  const finished=Promise.withResolvers<void>();
  const jobs=summaryDriveJobs(services,()=>{if (!jobs.busy) finished.resolve();});
  const api=summaryExportRequests({...services,manualDrive:jobs.manual});
  const current=store.documents.save({id,kind:"summary",base:target.current,body:"承認済み"}).current!;
  const preview=await api.previewSummaryDrive({id,current});
  const accepted=api.uploadSummaryDrive({id,current,...preview});
  const next=store.documents.save({id,kind:"summary",base:current,body:"別の本文"}).current!;
  state.afterRead=()=>{
    state.afterRead=()=>{};
    store.documents.save({id,kind:"summary",base:next,restoreFrom:current,body:"承認済み"});
  };
  await accepted;
  await finished.promise;
  expect(uploads).toHaveLength(1);
  expect(uploads[0]).toContain("承認済み");
  expect(uploads[0]).not.toContain("別の本文");
  expect(writes).toHaveLength(2);
  expect(jobs.state(id)?.[current]?.result?.transcriptVerified).toBeTrue();
});

test("manual upload outlives the caller and duplicate saves rejoin the same version",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const current=store.documents.save({id,kind:"summary",base:null,body:"議事録"}).current!;
  const target={id,current};
  const {version}=store.summaryExports.resolve(target);
  const gate=Promise.withResolvers<void>();
  const finished=Promise.withResolvers<void>();
  let uploads=0;
  const jobs=summaryDriveJobs({store,png:async data=>data},()=>{if (!jobs.busy) finished.resolve();});
  const activity=driveShutdown(jobs,async()=>false,()=>{},new AbortController());
  const api=summaryExportRequests({store,manualDrive:jobs.manual,png:async data=>data,chooseDirectory:async()=>[],showItemInFolder(){},openInObsidian:async()=>false,
    drive:async()=>({email:"demo@example.invalid",upload:async()=>{
      uploads++;
      if (uploads>1) throw new Error("offline");
      await gate.promise;
      return {href:"https://docs.google.com/document/d/one/edit",verified:true};
    }})});
  const request={...target,...await api.previewSummaryDrive(target)};
  await api.uploadSummaryDrive(request);
  expect(activity.busy).toBeTrue();
  expect(jobs.state(id)?.[version]?.pending).toBeTrue();
  await api.uploadSummaryDrive({...request,runId:crypto.randomUUID()});
  await Bun.sleep(0);
  expect(uploads).toBe(1);
  gate.resolve();
  await finished.promise;
  await api.uploadSummaryDrive(request);
  expect(activity.busy).toBeFalse();
  expect(uploads).toBe(1);
  expect(jobs.state(id)?.[version]).toMatchObject({pending:false,result:{verified:true,href:"https://docs.google.com/document/d/one/edit"}});
  await api.uploadSummaryDrive({...target,...await api.previewSummaryDrive(target)});
  expect(jobs.state(id)?.[version]?.href).toBe("https://docs.google.com/document/d/one/edit");
  await Bun.sleep(0);
  expect(jobs.state(id)?.[version]).toMatchObject({pending:false,error:"offline"});
  expect(jobs.state(id)?.[version]?.href).toBe("https://docs.google.com/document/d/one/edit");
});

test.each(["consent","adc","adc after tab"])("Docs rechecks %s before each mutation",async change=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {target,state,writes,uploads,services}=setup(fixture);
  addTranscript(fixture);
  const email=state.email;
  const set=(summaryDriveEmail:string)=>store.preferences.save({...store.preferences.read(),summaryDriveEmail});
  set(email);
  if (change==="consent") state.afterRead=()=>{set("");set(email);};
  else if (change==="adc") state.afterRead=()=>{state.email="other@example.invalid";};
  else state.afterAdd=()=>{state.email="other@example.invalid";};
  const current=store.documents.save({id,kind:"summary",base:target.current,restoreFrom:target.revision,
    body:store.documents.read({id,kind:"summary",revision:target.revision}).body}).current!;
  const drive=summaryDriveJobs(services,()=>{});
  await drive.start(id,current,email,"test",store.preferences.summaryDriveRevision);
  expect(uploads).toHaveLength(1);
  expect(writes).toHaveLength(change==="adc after tab" ? 1 : 0);
  expect(drive.state(id)?.[target.revision]?.result).toMatchObject({href:"https://docs.google.com/document/d/new/edit",transcriptVerified:false});
});

test("encoded Mermaid language is counted using the rendered block",async()=>{
  using fixture=new LibraryFixture();
  const {api,target}=setup(fixture,"\n\n~~~merm&#97;id\nflowchart LR\nA-->B\n~~~");
  expect((await api.previewSummaryDrive(target)).mermaidBlocks).toBe(1);
});

test("Drive keeps GFM formatting and escapes text without activating raw HTML or non-web links",async()=>{
  const markdown=[
    "|説明|状態|","|:---|---:|","|~~旧~~|**新**|","",
    "- [x] www.example.org","- [ ] [連絡](mailto:a@example.org)","",
    '[**内部**](#local) <b>本文</b> ![A & "B"](https://example.org/x)',
    "",'<img src="https://example.org/raw">',"",
    "~~~Mermaid","A-->B & C","~~~",
  ].join("\n");
  const diagrams:string[]=[];
  const {html,images}=await driveHtml(markdown,new Map(),async source=>{
    diagrams.push(source);
    return null;
  });
  expect(diagrams).toEqual(["A-->B & C"]);
  expect(images).toBe(0);
  expect(html).toContain('<td style="text-align:left"><del>旧</del></td>');
  expect(html).toContain('<td style="text-align:right"><strong>新</strong></td>');
  expect(html.match(/<input [^>]*disabled[^>]*>/g)).toHaveLength(2);
  expect(html.match(/<input [^>]*checked[^>]*>/g)).toHaveLength(1);
  expect(html.match(/href="[^"]*"/g)).toEqual(['href="http://www.example.org"']);
  expect(html).toContain("<strong>内部</strong> 本文 A &amp; &quot;B&quot;");
  expect(html).not.toMatch(/<img|<b>|mailto:/);
  expect(html).toContain("A--&gt;B &amp; C\n</span>");
});
