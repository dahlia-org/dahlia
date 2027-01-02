import { storageId, type InputId, type ThreadId, type MeetingId } from "../contract/ids";
import { join } from "node:path";
import { bindSkillFolders } from "./skill-folders";
import type { Database } from "bun:sqlite";
import type { AgentModelEdits } from "../contract/agent-model";
import { agentAvatar, avatarFor } from "../contract/agent-avatar";
import { agentModel, saveAgentModels } from "./agent-model";
import type { ModelChoice, Thinking } from "../contract/provider";
import { readSchedule, type ScheduleRow } from "./schedule-row";
import { SkillStore, readSkills } from "./skills";
import { AgentHome, localSkills, skillDirectory } from "./agent-home";
import { AgentTurnStore, type GreetingDestination } from "./agent-turns";
import { installDefinition, installedDefinition, type PackageInstall } from "./agent-package/installed";
import { decodeDefinition, type Definition } from "./agent-package/definition";
import { removeAgent, type TrashHome } from "./agent-removal";
import { memoryWindow } from "./memory";
import { defaultDreamTime } from "../contract/assistant";
import { isDraftAddress } from "../contract/chat-draft";
import { chatKey, type ChatAddress } from "../contract/chat-queue";
import { validModelChoice } from "../contract/generation-models";
import { insertTemplateSchedule } from "./schedules";
import { canRecordIntake } from "../contract/agent-tools";
import { exportSources, pauseAgentIntake } from "./intake-sources";
import type { Agent, AgentIdentity, AssistantRequests, ChatCompaction, ChatRequest, ChatRetry, ChatTarget, Message } from "../contract/assistant";
import { ChatAttempts, type ChatAttempt } from "./chat-attempts";
import { ChatRestarts, type RestartBinding } from "./chat-restarts";
import { ChatWorkStore, finishWork, startWork } from "./chat-work";
import { ConversationSearch } from "./chat-search";
import { ThreadDirectory } from "./thread-directory";
import { conversationPage, referenceTurns, saveChatImages, saveCompaction, sessionContext, sessionHistory } from "./conversation-log";
import { continueThread, listThreads, placeThreads, readThread } from "./worker-threads";
import { readRestrictions, workerRestrictions } from "./worker-tools";

type AgentRow = Omit<Agent, "skills" | "workerDenied" | "smartRouting" | "avatar" | "color"> & {
  skills:string; manifest:string|null; workerDenied:string; smartRouting:number; avatar:string|null; color:string|null;
};
const agentManifest = `(SELECT definition FROM agent_packages WHERE agent=agents.id)`;
const agentFields = `id,name,soul,skills,memory,dreaming,dreamTime,paused,revision,workerDenied,smartRouting,avatar,color,
  ${agentManifest} AS manifest`;
type IdentityRow = Pick<AgentRow,"id"|"name"|"avatar"|"color"|"manifest">;

function readIdentity({id,name,avatar,color}:Omit<IdentityRow,"manifest">,definition?:Definition):Required<AgentIdentity> {
  const appearance=agentAvatar(avatar,color) ?? avatarFor({id:definition?.id ?? id,...definition?.identity});
  return {id,name,...appearance};
}

function validateMemory(memory:string) {
  const headings = memory.split("\n").filter(line=>/^#{1,2}\s/.test(line));
  if ([...memory].length>8000 || headings.join("\n")!=="# MEMORY.md\n## Facts\n## Preferences\n## Commitments") {
    throw new Error("メモリーは 4 つの見出しを残し、8,000 文字以内で入力してください。");
  }
}

// Malformed stored JSON degrades to defaults so one bad row cannot hide every agent.
function readManifest(manifest:string|null) {
  if (manifest===null) return;
  try { return decodeDefinition(new TextEncoder().encode(manifest)); } catch { return; }
}

function readAgent({manifest, workerDenied, ...row}: AgentRow, editing=false): Agent {
  const definition=readManifest(manifest);
  const agent:Agent = {...row, ...readIdentity(row,definition), workerDenied:manifest!==null && !definition ? null : readRestrictions(workerDenied),
    skills:readSkills(row.skills,editing),
    dreaming: !!row.dreaming, paused: !!row.paused, smartRouting:row.smartRouting===1};
  if (definition) agent.bundle = {skills:definition.skills, tools:definition.tools};
  return agent;
}

export class AssistantStore {
  readonly skills:SkillStore;
  readonly turns:AgentTurnStore;
  readonly directory:ThreadDirectory;
  readonly restarts:ChatRestarts;
  readonly work:ChatWorkStore;
  private attempts:ChatAttempts;
  private search:ConversationSearch;
  constructor(private db: Database, private workspace: string, private root:string, private userHome:string) {
    this.skills=new SkillStore(db,workspace);
    this.turns=new AgentTurnStore(db,workspace);
    this.attempts=new ChatAttempts(db);
    this.restarts=new ChatRestarts(db);
    this.work=new ChatWorkStore(db);
    this.search=new ConversationSearch(db,workspace);
    this.directory=new ThreadDirectory(db,workspace,this.search);
  }

  agents() {
    return this.db.query<AgentRow, [string]>(`SELECT ${agentFields} FROM agents WHERE workspace=? ORDER BY name`)
      .all(this.workspace).map(row=>readAgent(row));
  }

  agentRoster() {
    return this.db.query<IdentityRow & {paused:number}, [string]>(`SELECT id,name,avatar,color,paused,
      CASE WHEN avatar IS NULL OR color IS NULL THEN ${agentManifest} END AS manifest
      FROM agents WHERE workspace=? ORDER BY name`).all(this.workspace)
      .map(row=>({...readIdentity(row,readManifest(row.manifest)),paused:!!row.paused}));
  }

  agent(id:string,editing=false) {
    const agent = this.db.query<AgentRow, [string,string]>(`SELECT ${agentFields} FROM agents WHERE workspace=? AND id=?`)
      .get(this.workspace, id);
    if (!agent) throw new Error("Bot が見つかりません。");
    return readAgent(agent,editing);
  }

  home(id:string) { return new AgentHome(this.db,this.root,this.agent(id)); }

  viewReader(id:string):Pick<AgentHome,"catalog"|"file"> {
    return new AgentHome(this.db,this.root,this.agent(id),"read");
  }

  installPackage(id: string, input: PackageInstall) {
    return this.db.transaction(() => {
      installDefinition(this.db, input, draft => this.writeAgent(draft, {newID:id}));
      if (this.home(id).sync().length) throw new Error("Bot ホームを確認してください。");
      return id;
    })();
  }

  packageSource(id: string) {
    const agent = this.agent(id);
    const home = new AgentHome(this.db, this.root, agent);
    if (home.sync().length) throw new Error("ホームの変更を確認してから書き出してください。");
    const schedules = this.db.query<ScheduleRow, [string]>("SELECT * FROM schedules WHERE agent=? ORDER BY rowid").all(id).map(readSchedule);
    return {agent, home, schedules, ...exportSources(this.db,id), installed:installedDefinition(this.db, id)};
  }

  skillFolder(id:string) {
    return skillDirectory(this.db,this.userHome,this.agent(id),true).path!;
  }

  agentSkills(id:string) {
    const {items,skipped,folder}=localSkills(this.db,this.userHome,this.agent(id));
    return {folder,path:join(this.userHome,"Dahlia","agents",folder,"skills"),items:items.map(({name,description})=>({name,description})),skipped};
  }

  skillInstructions(agent?:Agent) {
    if (!agent) return "";
    const bundled=agent.bundle ? this.db.query<{instructions:string}, [string]>("SELECT instructions FROM agent_packages WHERE agent=?").get(agent.id)!.instructions : "";
    try {
      const {items}=localSkills(this.db,this.userHome,agent);
      return [bundled,...items.map(item=>item.body)].filter(Boolean).join("\n\n");
    } catch {
      // The Skills panel reports folder errors without blocking unrelated chats.
      return bundled;
    }
  }

  removeAgent(input: AssistantRequests["removeAgent"]["params"], trash?: TrashHome) {
    removeAgent(this.db, this.root, this.workspace, input, trash);
  }

  private project(id:string) {
    try { this.home(id).sync(); } catch { console.warn("Agent home update deferred"); }
  }

  saveModels(id:string, edits:AgentModelEdits) {
    this.db.transaction(()=>saveAgentModels(this.db,this.workspace,id,edits))();
    return id;
  }

  private checkedName(id:string,input:string,previous?:string) {
    const name=input.trim();
    if (!name) throw new Error("Bot の名前を確認してください。");
    if (name===previous) return name;
    if (name.length>80) throw new Error("名前は80文字以内で入力してください。");
    if (this.db.query<{"1":number}, [string,string,string]>("SELECT 1 FROM agents WHERE workspace=? AND name=? AND id<>?").get(this.workspace,name,id)) {
      throw new Error("同じ名前の Bot がいます。別の名前を入力してください。");
    }
    return name;
  }

  saveIdentity({id,name,avatar,color,revision}:AssistantRequests["saveAgentIdentity"]["params"]) {
    const appearance=agentAvatar(avatar,color);
    if (!appearance) throw new Error("アイコンと背景色を確認してください。");
    this.db.transaction(()=>{
      const previous=this.agent(id);
      const next=this.checkedName(id,name,previous.name);
      if (!this.db.run<[string,string|null,string|null,string,string,number]>(`UPDATE agents SET name=?,avatar=?,color=?,revision=revision+1
        WHERE workspace=? AND id=? AND revision=?`,[next,appearance.avatar,appearance.color,this.workspace,id,revision]).changes) {
        throw new Error("Bot の設定が変更されました。開き直してください。");
      }
      if (previous.name!==next) this.turns.renameCurrent(id,next);
    })();
    this.project(id);
    return id;
  }

  isWorker(agent:string,thread:string) {
    return !!this.db.query<{"1":number}, [string,string,InputId<"thread">]>(`SELECT 1 FROM agents a
      JOIN tasks t ON t.agent=a.id WHERE a.workspace=? AND a.id=? AND t.thread=?`).get(this.workspace,agent,thread);
  }

  saveAgent(input:AssistantRequests["saveAgent"]["params"],introduction?:GreetingDestination) {
    const saved=this.db.transaction(()=>{
      const schedules = input.initialSchedules ?? [];
      if (!Array.isArray(schedules) || schedules.length > 10 || (input.id && schedules.length)) {
        throw new Error("新規 Bot の予定を確認してください。");
      }
      const previous=input.id ? this.agent(input.id,true) : undefined;
      const id=this.writeAgent({...input,dreamTime:input.dreamTime ?? previous?.dreamTime},{previousName:previous?.name});
      if (previous?.dreaming && input.dreaming && input.dreamTime && previous.dreamTime!==input.dreamTime) {
        const start=new Date();
        start.setDate(start.getDate()-1);
        const [hour,minute]=(previous.dreamTime ?? defaultDreamTime).split(":").map(Number);
        this.db.run<[string,number]>("INSERT OR IGNORE INTO memory_checkpoints VALUES (?,?)",[id,start.setHours(hour!,minute!,0,0)]);
      }
      if (input.smartRouting!==undefined) {
        if (typeof input.smartRouting!=="boolean") throw new Error("モデルのスマートルーティングの設定を確認してください。");
        this.db.run<[number,string]>("UPDATE agents SET smartRouting=? WHERE id=?",[Number(input.smartRouting),id]);
      }
      saveAgentModels(this.db,this.workspace,id,input);
      if (input.workerDenied != null) {
        const denied = workerRestrictions(input.workerDenied);
        this.db.run<[string,string]>("UPDATE agents SET workerDenied=? WHERE id=?", [JSON.stringify(denied), id]);
        if (!canRecordIntake(this.agent(id).bundle?.tools,denied)) pauseAgentIntake(this.db,id,Date.now());
      }
      for (const schedule of schedules) insertTemplateSchedule(this.db, {...schedule, agent: id}, Date.now());
      if (!input.id && introduction) this.turns.reserveGreeting(id,introduction);
      if ((previous && previous.memory!==input.memory) || !input.dreaming) this.db.run<[string]>(`UPDATE messages SET pending_memory=0 WHERE pending_memory=1
        AND thread IN (SELECT id FROM threads WHERE agent=?)`,[id]);
      return id;
    })();
    this.project(saved);
    return saved;
  }

  private writeAgent({id,name,soul,skills,memory,dreaming,dreamTime=defaultDreamTime,paused,revision,avatar,color}:Agent,
    {newID,previousName}:{newID?:string;previousName?:string}) {
    this.skills.instructions(skills);
    const appearance = agentAvatar(avatar,color);
    if (!appearance && (avatar!==undefined || color!==undefined)) throw new Error("アイコンと背景色を確認してください。");
    const next=this.checkedName(id,name,previousName);
    if (typeof dreaming!=="boolean" || typeof dreamTime!=="string" || !/^([01]\d|2[0-3]):[0-5]\d$/.test(dreamTime))
      throw new Error("自動整理の設定を確認してください。");
    if (typeof soul!=="string" || typeof paused!=="boolean") {
      throw new Error("Bot の設定を確認してください。");
    }
    validateMemory(memory);
    const values = [next,soul,JSON.stringify(skills),memory,1,Number(dreaming),dreamTime,Number(paused)] as const;
    if (!id) {
      id = newID ?? crypto.randomUUID();
      this.db.run<[string,string,string,string,string,string,number,number,string,number]>(`INSERT INTO agents(id,workspace,name,soul,skills,memory,remember,dreaming,dreamTime,paused,language,revision)
        VALUES (?,?,?,?,?,?,?,?,?,?,'auto',1)`,[id,this.workspace,...values]);
      bindSkillFolders(this.db,[{agent:id,name:next}]);
    } else if (!this.db.run<[string,string,string,string,number,number,string,number,string,string,number]>(`UPDATE agents SET name=?,soul=?,skills=?,memory=?,remember=?,dreaming=?,dreamTime=?,paused=?,revision=revision+1
      WHERE workspace=? AND id=? AND revision=?`,[...values,this.workspace,id,revision]).changes) {
      throw new Error("Bot の設定が変更されました。開き直してください。");
    }
    if (previousName && previousName!==next) this.turns.renameCurrent(id,next);
    if (appearance) this.db.run<[string|null,string|null,string]>("UPDATE agents SET avatar=?,color=? WHERE id=?",[appearance.avatar,appearance.color,id]);
    return id;
  }

  memoryReview(now:number) {
    const next=memoryWindow(this.db,this.workspace,now);
    if (!next) return;
    const {cutoff,model}=next;
    const agent=this.agent(next.id);
    this.db.run<[number,string]>("UPDATE agents SET reviewed=? WHERE id=?",[cutoff,agent.id]);
    const validate=()=>{
      if (!next.valid() || this.agent(agent.id).revision!==agent.revision) throw new Error("会話の対象が変わりました。");
    };
    const commit=this.db.transaction((memory:string)=>{
      validate();
      if (memory!==agent.memory) {
        validateMemory(memory);
        this.db.run<[string,string,string]>("UPDATE agents SET memory=?,revision=revision+1 WHERE workspace=? AND id=?",
          [memory,this.workspace,agent.id]);
      }
      this.db.run<[string,number]>("INSERT OR REPLACE INTO memory_checkpoints VALUES (?,?)",[agent.id,cutoff]);
      this.db.run<[number,string]>(`UPDATE messages SET pending_memory=0 WHERE pending_memory=1 AND created<? AND thread IN
        (SELECT id FROM threads WHERE agent=?)`,[cutoff,agent.id]);
    });
    return {agent,model,dialogue:next.dialogue,validate,finish:(memory:string)=>{commit(memory);this.project(agent.id);}};
  }

  private target({id,scope}:ChatTarget):[string,string|null,string|null] {
    if (scope==="personal" && id==="") return [this.workspace,null,null];
    if (scope==="agent") return [this.workspace,null,this.agent(id).id];
    if (scope!==undefined || !id) throw new Error("会話の種類が不正です。");
    return [this.workspace,id,null];
  }

  searchChats(input:AssistantRequests["searchChats"]["params"],signal?:AbortSignal) {
    return this.search.search(input,input.target && this.target(input.target),signal);
  }

  chatLinks(threads:string[]) { return this.search.links(threads); }

  placeThreads(input:AssistantRequests["placeThreads"]["params"],blocked=new Set<string>()) {
    return placeThreads(this.db,this.target(input),input.threads,input.settled,blocked);
  }

  threadReference(thread:string,position?:number) {
    const owner=this.search.visible(thread);
    if (!owner) throw new Error("参照できない会話です。");
    return {title:owner.title,meeting:owner.meeting,agent:owner.agent,...referenceTurns(this.db,thread,position)};
  }

  directConversation(agent:string, thread:string) {
    return !!this.db.query<{"1":number}, [string,string,string]>(`SELECT 1 FROM threads c WHERE c.id=? AND c.workspace=? AND c.agent=? AND c.archived=0
      AND NOT EXISTS (SELECT 1 FROM tasks t WHERE t.thread=c.id)`).get(thread,this.workspace,agent);
  }

  requireChat(target:ChatTarget & {thread:InputId<"thread">;position?:number}) {
    const [workspace,meeting,agent]=this.target(target);
    if (!target.thread && target.position===undefined) return;
    const thread=target.thread ? storageId("thread",target.thread) : undefined;
    const owner=thread && this.db.query<{meeting:MeetingId|null; agent:string|null}, [ThreadId,string]>(
      "SELECT meeting,agent FROM threads WHERE id=? AND workspace=?").get(thread,workspace);
    if (!thread || !owner || owner.meeting!==meeting || owner.agent!==agent) throw new Error("会話が見つかりません。");
    if (target.position!==undefined && (!Number.isSafeInteger(target.position) || target.position<1 ||
        !this.db.query<{position:number}, [ThreadId,number]>("SELECT rowid AS position FROM messages WHERE thread=? AND rowid=? LIMIT 1")
          .get(thread,target.position))) {
      throw new Error("会話の読み込み位置が不正です。");
    }
  }

  thread(target:ChatTarget,id:string) {
    return readThread(this.db,this.target(target),id);
  }

  outboxState(target:ChatTarget & {thread:string}) {
    const selected=this.thread(target,target.thread);
    return {selected,failure:selected && this.attempts.failure(selected.id)};
  }

  threads(target:ChatTarget) {
    return listThreads(this.db,this.target(target));
  }

  conversations(target:ChatTarget,thread?:InputId<"thread">,before?:number) {
    return {threads:this.threads(target),...this.conversationDetail(target,thread,before)};
  }

  conversationDetail(target:ChatTarget,thread?:InputId<"thread">,before=Number.MAX_SAFE_INTEGER) {
    if (!Number.isSafeInteger(before) || before<1) throw new Error("会話の読み込み位置が不正です。");
    if (thread) this.requireChat({scope:target.scope,id:target.id,thread});
    const choice = thread ? this.threadModel(target,thread) : target.scope==="agent" ? this.botModel(target.id) : undefined;
    const page=conversationPage(this.db,thread,before);
    const failure=thread && before===Number.MAX_SAFE_INTEGER && page.last && page.messages.at(-1)?.role==="user"
      ? this.attempts.failure(thread,page.last) : undefined;
    const held=thread && before!==Number.MAX_SAFE_INTEGER ? this.attempts.failure(thread) : undefined;
    const canCompact=!!thread && !!this.db.query<{"1":number}, [InputId<"thread">]>(`SELECT 1 FROM messages WHERE thread=?1 AND role='assistant'
      AND rowid>=coalesce((SELECT rowid FROM messages WHERE thread=?1 AND fresh_session=1 ORDER BY rowid DESC LIMIT 1),0) LIMIT 1`).get(thread);
    const noticeWork=thread && target.scope==="agent" && before===Number.MAX_SAFE_INTEGER ? this.work.notices(thread) : undefined;
    return {...page,choice,failure,held,canCompact,noticeWork:noticeWork?.items.length ? noticeWork : undefined};
  }

  chatContext(target:ChatTarget,thread:InputId<"thread">,before=Number.MAX_SAFE_INTEGER) {
    this.chatPosition(target,thread);
    return sessionContext(this.db,thread,before);
  }

  prepareCompaction(target:ChatTarget,thread:InputId<"thread">) {
    const position=this.chatPosition(target,thread);
    this.requireIdleThread(thread);
    const context=sessionContext(this.db,thread,Number.MAX_SAFE_INTEGER);
    if (!position || context.history.at(-1)?.role!=="assistant") return;
    const finish=this.db.transaction((result:ChatCompaction)=>{
      this.chatPosition(target,thread);
      this.requireIdleThread(thread);
      saveCompaction(this.db,thread,position,result);
    });
    return {context,finish};
  }

  modelHistory(target:ChatTarget, thread:string, retry=Number.MAX_SAFE_INTEGER) {
    this.chatPosition(target,thread);
    return sessionHistory(this.db,thread,retry);
  }

  chatPosition(target:ChatTarget, thread:InputId<"thread">) {
    const row = this.db.query<{position:number|null}, [string,string,InputId<"meeting">|null,string|null]>(`
      SELECT (SELECT rowid FROM messages WHERE thread=c.id ORDER BY rowid DESC LIMIT 1) AS position
      FROM threads c WHERE c.id=? AND c.workspace=? AND c.meeting IS ? AND c.agent IS ? AND c.archived=0`).get(thread,...this.target(target));
    if (!row) throw new Error("会話を選択し直してください。");
    return row.position;
  }

  botModel(id:string) {
    return agentModel(this.db,this.workspace,id,"unattended") ?? undefined;
  }

  threadModel(target:ChatTarget, thread:string):ModelChoice | undefined {
    if (target.scope==="agent") return this.botModel(target.id);
    const row = this.db.query<{provider:string;model:string;thinking:Thinking|null}, [string,string,InputId<"meeting">|null,string|null]>(`
      SELECT m.provider,m.model,m.thinking FROM thread_models m JOIN threads c ON c.id=m.thread
      WHERE c.id=? AND c.workspace=? AND c.meeting IS ? AND c.agent IS ?`).get(thread,...this.target(target));
    if (row) return {...row, thinking:row.thinking ?? undefined};
  }

  private rememberChatModel({provider,model,thinking}:ModelChoice) {
    this.db.run<[string,string,string,string|null]>("INSERT OR REPLACE INTO recent_chat_models VALUES(?,?,?,?)",[this.workspace,provider,model,thinking ?? null]);
  }

  modelDrafts({scope,id}:ChatTarget) {
    // Only addresses that draftModel can look up again are listed.
    return this.db.query<{address:string; thread:unknown}, [string,string,string]>(`SELECT address,json_extract(address,'$[2]') AS thread
      FROM draft_models WHERE workspace=? AND CASE WHEN json_valid(address) THEN json_extract(address,'$[0]')=? AND json_extract(address,'$[1]')=? END`)
      .all(this.workspace,scope ?? "meeting",id).flatMap(({address,thread})=>
        typeof thread==="string" && isDraftAddress(thread) && address===chatKey({scope,id,thread}) ? [thread] : []);
  }

  draftModel(address:ChatAddress):ModelChoice|undefined {
    if (!isDraftAddress(address.thread)) return;
    const row=this.db.query<{provider:string;model:string;thinking:Thinking|null}, [string,string]>("SELECT provider,model,thinking FROM draft_models WHERE workspace=? AND address=?").get(this.workspace,chatKey(address));
    if (row) return {...row,thinking:row.thinking ?? undefined};
  }

  saveChatModel(address:ChatAddress,choice:ModelChoice|null) {
    if (choice!==null && !validModelChoice(choice)) throw new Error("モデルと推論強度を確認してください。");
    this.db.transaction(()=>{
      if (isDraftAddress(address.thread)) {
        this.requireChat({...address,thread:""});
        const key=chatKey(address);
        if (choice===null) this.db.run<[string,string]>("DELETE FROM draft_models WHERE workspace=? AND address=?",[this.workspace,key]);
        else this.db.run<[string,string,string,string,string|null]>("INSERT OR REPLACE INTO draft_models VALUES(?,?,?,?,?)",
          [this.workspace,key,choice.provider,choice.model,choice.thinking ?? null]);
      } else {
        this.chatPosition(address,address.thread);
        this.writeThreadModel(address.thread,choice);
      }
      if (choice) this.rememberChatModel(choice);
    })();
  }

  beforeExternalTool(question:ChatAttempt) {
    this.db.transaction(()=>{
      this.attempts.requireRunning(question);
      this.restarts.disarm(question);
      this.db.run<[InputId<"thread">,string]>("UPDATE chat_attempts SET retryable=0 WHERE thread=? AND attempt=?",[question.thread,question.attempt]);
    })();
  }

  private writeThreadModel(thread:string,choice:ModelChoice|null) {
    if (choice===null) this.db.run<[InputId<"thread">]>("DELETE FROM thread_models WHERE thread=?",[thread]);
    else this.db.run<[string,string,string,string|null]>("INSERT OR REPLACE INTO thread_models VALUES(?,?,?,?)",[thread,choice.provider,choice.model,choice.thinking ?? null]);
  }

  chatImage(input:AssistantRequests["chatImage"]["params"]) {
    const row = this.db.query<{jpeg:Uint8Array}, [string,string,InputId<"meeting">|null,string|null,string,number]>(`
      SELECT i.jpeg FROM chat_images i JOIN messages m ON i.image_group=m.image_group JOIN threads c ON c.id=m.thread
      WHERE c.id=? AND c.workspace=? AND c.meeting IS ? AND c.agent IS ? AND i.image_group=? AND i.ordinal=?`)
      .get(input.thread,...this.target(input),input.group,input.index);
    if (!row) throw new Error("添付画像が見つかりません。");
    return row.jpeg;
  }

  acceptQuestion(input:ChatRequest, {revision,choice,retry,images,manual,restart,draft}:{
    revision?:number;choice?:ModelChoice|null;retry?:ChatRetry;images?:Uint8Array[];manual?:boolean;restart?:RestartBinding;draft?:string;
  }) {
    return this.db.transaction(()=>{
      if (retry) this.retryQuestion(input,input.thread ?? "",retry);
      const thread = retry && input.thread ? input.thread : this.append(input,input.thread,"user",input.prompt,revision);
      if (retry) continueThread(this.db,thread);
      const {position} = this.lastQuestion(input,thread);
      if (input.freshSession && !retry) this.db.run<[InputId<"thread">,number]>("UPDATE messages SET fresh_session=1 WHERE thread=? AND rowid=?",[thread,position]);
      if (images?.length) saveChatImages(this.db,thread,position,images);
      if (input.scope!=="agent" && choice!==undefined) this.writeThreadModel(thread,choice);
      if (manual && input.scope!=="agent" && choice) this.rememberChatModel(choice);
      if (!input.thread && draft!==undefined && isDraftAddress(draft)) this.saveChatModel({...input,thread:draft},null);
      const retryable=!!manual && !input.references?.length && !input.searchMeetings && !input.followTranscript && !input.external && !images;
      const question=this.attempts.start(thread,retryable);
      startWork(this.db,question,position);
      if (restart) this.restarts.record(question,position,restart,input.prompt,images);
      return question;
    })();
  }

  retryQuestion(target:ChatTarget,thread:string,retry:ChatRetry) {
    const question=this.lastQuestion(target,thread);
    this.attempts.requireRetry(thread,question.position,retry);
    return question;
  }

  acceptInstruction(input:ChatRequest, question:ChatAttempt, images?:Uint8Array[]) {
    this.db.transaction(()=>{
      const {thread,attempt}=question;
      this.attempts.requireRunning(question);
      const now=Date.now();
      const privateInput=!images && !input.references?.length;
      if (input.thread!==thread || !this.db.run<[number,number,string,string,InputId<"meeting">|null,string|null]>(`UPDATE threads SET updated=?,private_dialogue=private_dialogue AND ?
        WHERE id=? AND archived=0 AND workspace=? AND meeting IS ? AND agent IS ?`,
        [now,Number(privateInput),thread,...this.target(input)]).changes) throw new Error("会話を選択し直してください。");
      if (!privateInput) this.db.run<[InputId<"thread">]>("UPDATE messages SET pending_memory=0 WHERE thread=? AND pending_memory=1",[thread]);
      const saved=this.db.run<[string,string,number]>("INSERT INTO messages(thread,role,body,created,steer) VALUES (?,'user',?,?,1)",[thread,input.prompt,now]);
      if (images) saveChatImages(this.db,thread,Number(saved.lastInsertRowid),images);
      if (input.references?.length) this.restarts.disarm(question);
      else this.restarts.confirmed(question,Number(saved.lastInsertRowid),input.prompt,images);
      this.db.run<[InputId<"thread">,string]>("UPDATE chat_attempts SET retryable=0 WHERE thread=? AND attempt=?",[thread,attempt]);
    })();
  }

  finishQuestion(target:ChatTarget,question:ChatAttempt,body:string,revision?:number) {
    return this.db.transaction(()=>{
      this.attempts.complete(question);
      const thread=this.append(target,question.thread,"assistant",body,revision);
      finishWork(this.db,question,"answered");
      this.db.run<[InputId<"thread">]>("UPDATE messages SET unread_reply=NULL WHERE thread=? AND unread_reply IS NOT NULL",[thread]);
      this.db.run<[string|null,InputId<"thread">]>(`UPDATE messages SET unread_reply=? WHERE rowid=(SELECT max(rowid) FROM messages WHERE thread=?)`,
        [question.attempt,thread]);
      this.db.run<[InputId<"thread">|null,string]>(`UPDATE thread_runs SET reply_position=(SELECT max(rowid) FROM messages WHERE thread=?1)
        WHERE parent=?1 AND attempt=?2 AND reply_position IS NULL`,[thread,question.attempt]);
      this.db.run<[InputId<"thread">|null,string]>(`UPDATE delegated_tasks SET anchor=(SELECT max(rowid) FROM messages WHERE thread=?1)
        WHERE parent=?1 AND attempt=?2`,[thread,question.attempt]);
      return thread;
    })();
  }

  markChatRead(input:AssistantRequests["markChatRead"]["params"]) {
    const {id,scope,thread,attempt}=input;
    this.requireChat({id,scope,thread});
    return !!this.db.run<[InputId<"thread">,string]>("UPDATE messages SET unread_reply=NULL WHERE thread=? AND unread_reply=?",[thread,attempt]).changes;
  }

  failQuestion(question:ChatAttempt,cancelled:boolean,usedActions:boolean) {
    this.db.transaction(()=>{
      this.attempts.fail(question,cancelled,usedActions);
      finishWork(this.db,question,cancelled ? "cancelled" : "failed");
    })();
  }

  private lastQuestion(target:ChatTarget, thread:string) {
    const question = this.db.query<{position:number; role:string; body:string}, [string,string,InputId<"meeting">|null,string|null]>(`
      SELECT m.rowid AS position,m.role,m.body FROM threads c JOIN messages m ON m.thread=c.id
      WHERE c.id=? AND c.workspace=? AND c.meeting IS ? AND c.agent IS ? AND c.archived=0
      ORDER BY m.rowid DESC LIMIT 1`).get(thread,...this.target(target));
    if (question?.role !== "user") throw new Error("再試行する質問が見つかりません。");
    if (target.scope === "agent") this.requireIdleThread(thread);
    return question;
  }

  append(target:ChatTarget, thread:InputId<"thread">|undefined, role:Message["role"], body:string, source?:number | {task: string}) {
    const dialogueRevision = typeof source === "number" ? source : undefined;
    const task = typeof source === "object" ? source.task : undefined;
    return this.db.transaction(() => {
      const now = Date.now();
      const fields = this.target(target);
      if (fields[2] && !task && role==="user") this.db.run<[string]>("DELETE FROM agent_greetings WHERE agent=?",[fields[2]]);
      if (fields[2] && thread && !task && role === "user") {
        this.requireIdleThread(thread);
        continueThread(this.db, thread);
      }
      const dialogue=!!fields[2] && dialogueRevision!==undefined;
      if (fields[1] && !this.db.query<{"1":number}, [string,string]>("SELECT 1 FROM meetings WHERE workspace=? AND id=?").get(this.workspace,fields[1])) {
        throw new Error("会議が見つかりません。");
      }
      if (!thread) {
        thread = crypto.randomUUID();
        this.db.run<[string,string,string|null,string|null,string,number,number]>(`INSERT INTO threads(id,workspace,meeting,agent,title,updated,private_dialogue) VALUES (?,?,?,?,?,?,?)`,
          [thread,...fields,body.slice(0,80),now,Number(dialogue)]);
      }
      if (!this.db.run<[number,string,string,InputId<"meeting">|null,string|null]>(`UPDATE threads SET updated=?,settled=0,restored=0 WHERE id=? AND archived=0 AND workspace=?
        AND meeting IS ? AND agent IS ?`,[now,thread,...fields]).changes) {
        throw new Error("会話を選択し直してください。");
      }
      if (!dialogue && fields[2]) {
        this.db.run<[string]>("UPDATE threads SET private_dialogue=0 WHERE id=?",[thread]);
        this.db.run<[InputId<"thread">]>("UPDATE messages SET pending_memory=0 WHERE thread=? AND pending_memory=1",[thread]);
      }
      const previous=this.attempts.supersede(thread);
      if (previous) finishWork(this.db,previous,"interrupted");
      const eligible=role==="assistant" && dialogue;
      this.db.run<[string,string,string,number,string|null,string,number|null]>(`INSERT INTO messages(thread,role,body,created,task,pending_memory) VALUES (?,?,?,?,?,EXISTS(
        SELECT 1 FROM threads t JOIN agents a ON a.id=t.agent WHERE t.id=? AND t.private_dialogue=1
          AND a.dreaming=1 AND a.revision=?))`,
        [thread,role,body,now,task ?? null,thread,eligible ? dialogueRevision : null]);
      return thread;
    })();
  }

  private requireIdleThread(thread: string) {
    if (this.db.query<{"1":number}, [InputId<"thread">]>("SELECT 1 FROM tasks WHERE thread=? AND status IN ('pending','running')").get(thread)) {
      throw new Error("タスクの終了を待つか、受信箱から中止してください。");
    }
  }

  update({thread,title,archived,...target}:AssistantRequests["updateThread"]["params"]) {
    if (archived && target.scope === "agent") this.requireIdleThread(thread);
    if (title !== undefined && !title.trim()) throw new Error("会話名を入力してください。");
    if (!this.db.run<[string|null,number,number|null,string,string,InputId<"meeting">|null,string|null]>(`UPDATE threads SET title=coalesce(?,title),agent_title=agent_title AND ?,archived=coalesce(?,archived)
      WHERE id=? AND workspace=? AND meeting IS ? AND agent IS ?`,
      [title?.trim() ?? null,Number(title===undefined),archived === undefined ? null : Number(archived),thread,...this.target(target)]).changes) {
      throw new Error("会話が見つかりません。");
    }
  }
}
