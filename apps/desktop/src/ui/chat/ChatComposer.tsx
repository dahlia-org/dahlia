import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import type { SkillDraft } from "../../contract/agents";
import { CommandMenu, createCommands, QuestionField } from "./QuestionField";
import { SkillEditor } from "../SkillEditor";
import { CircleAlert, ImagePlus, MessagesSquare, NotebookText, Plus, Trash2, X } from "@lucide/solid";
import { Confirm } from "../ConfirmButton";
import { Popover } from "../../../lib/components/ui/popover";
import { AccessOptions, createChatAccess, Grants, type AccessAPI } from "./ChatAccess";
import "./composer-add.css";
import { chatImageLimits, chatCommand, type Conversation } from "../../contract/assistant";
import type { DraftEditor } from "./create-draft-directory";
import { hasMaterials, isDraftAddress, storedAddress, type Attachment, type ChatDraft, type DraftChange, type DraftRecovery, type DraftText } from "../../contract/chat-draft";
import { canSteer, followUpMode, queueStatus, type OutboxCommand, chatKey, type ChatAddress, type OutboxView } from "../../contract/chat-queue";
import type { ChatWindowEntry, ChatClient } from "../../contract/chat-window";
import { sameModel } from "../../contract/generation-models";
import { ChatModel } from "./ChatModel";
import type { ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { destinationLabel, intensity, resolveDestination } from "../reasoning";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { chatModelChoice, chatSelection, reasoningSteps } from "./chat-model-options";
import { readDraftText, writeDraftText } from "./draft-text";
import { ImagePreview, ReferenceChip } from "./ChatAttachments";
import { ReferencePicker } from "./ReferencePicker";
import { watchCommandKey } from "./command-key";
import { ToolConfirmation } from "../ToolConfirmation";
import { AutoReviewDialog } from "../AutoReviewDialog";
import { ApprovalPicker } from "./ApprovalPicker";
import { NewChat, ProjectScope } from "./NewChat";
import { workerActive } from "../../contract/tasks";
import { WaitingList } from "./WaitingList";
import { imageProblem, uploadImages } from "./image-batch";

type Props = {
  api:AccessAPI & Pick<ChatClient,"autoReviewConfig"|"saveAutoReview"|"saveAgentModels"|"cancelGreeting"|"mySkills"|"pluginCommands"|"pluginText"|"learn"|"saveSkill"|"chatDraft"|"changeChatDraft"|"models"|"chatOutbox"|"changeOutbox"|"search"|"searchChats"|"previewReference"|"outboxImage"|"sendChat"|"interrupt"|"reviewTool"|"retryChat"|"setChatApproval">;
  preview:(draft:DraftEditor)=>void;offer:(action?: (prompt:string)=>void)=>void;newChat:boolean;history:boolean;changes:EventTarget;address:ChatAddress;draftAddress:ChatAddress;prefix:string;entry:ChatWindowEntry;current:boolean;data:Conversation;
  select:(thread:string)=>void;busy:(value:boolean)=>void;configure:()=>void;reload:()=>void;
};

const empty={prompt:"",fresh:false};

export function ChatComposer(props:Props) {
  const t=createTranslator();
  const {api,draftAddress}=props;
  const {id,scope}=draftAddress;
  const thread=createMemo(()=>storedAddress(props.address).thread);
  const key=props.prefix+":"+draftAddress.thread;
  const [reviewOpen,reviewSettings]=createSignal(false);
  const [picking,pick]=createSignal(false);
  const [draft,materials]=createSignal<ChatDraft>();
  const [outbox,setOutbox]=createSignal<OutboxView>();
  const [catalog,models]=createSignal<ModelOption[]>();
  const [error,fail]=createSignal("");
  const [pending,setPending]=createSignal(false);
  let field!:HTMLTextAreaElement,file!:HTMLInputElement;
  let focusDraft=draftAddress.thread.startsWith("draft:");
  const [temporary,warn]=createSignal(false);
  const [recovering,syncing]=createSignal(false);
  const [unreadable,setUnreadable]=createSignal(false);
  const [unsaved,markUnsaved]=createSignal(false);
  const [text,display]=createSignal<DraftText>(empty);
  const [composing,compose]=createSignal(false);
  if (isDraftAddress(draftAddress.thread)) {
    createEffect(()=>draft() && {...text(),attached:hasMaterials(draft()),temporary:temporary()},value=>{
      if (value) props.preview(value);
    });
  }
  const report=(reason:unknown)=>fail(requestError(reason));
  let active=true,posting=false,restored=false,recovery=false;
  let batch:string|undefined;
  let latest:DraftText=empty;
  const attachments=latestRequest(),queue=latestRequest(),options=latestRequest();
  function restoreText(fallback?:DraftRecovery) {
    let saved=empty;
    try {saved=readDraftText(localStorage,key);setUnreadable(!!fallback?.protectOriginal);}
    catch {setUnreadable(true);}
    latest=fallback ? {prompt:fallback.prompt,fresh:fallback.fresh} : saved;
    display(latest);
  }
  function read() {
    return attachments.run(()=>api.chatDraft(draftAddress),value=>{
      if (!restored) {
        restoreText(value.recovery);
        recovery=!!value.recovery;
        warn(recovery);
        restored=true;
      }
      materials(value);
    },reason=>{materials(undefined);pick(false);report(reason);});
  }
  function list(address=props.address) {
    if (storedAddress(address).thread) void queue.run(()=>api.chatOutbox(address),setOutbox,reason=>{setOutbox(undefined);report(reason);});
  }
  function catalogRead() {
    void options.run(()=>api.models({}),models,reason=>{models([]);report(reason);});
  }
  function refresh() {read();list();catalogRead();}
  read();catalogRead();
  createEffect(()=>props.address,address=>{list(address);});
  onCleanup(observeWorkspace(props.changes,event=>{
    if (event.kind==="preferences") catalogRead();
    if ((event.kind==="chatDraft" || event.kind==="outbox") && chatKey({...event.target,thread:event.thread})===chatKey(event.kind==="chatDraft" ? draftAddress : props.address)) {
      if (event.kind==="chatDraft") read();
      else list();
    }
  }));
  onCleanup(()=>{active=false;attachments.cancel();queue.cancel();options.cancel();});
  async function change(change:DraftChange) {
    try {await api.changeChatDraft({...draftAddress,change});return true;}
    catch (reason) {if (active) report(reason);return false;}
  }
  let queued:DraftRecovery|null|undefined;
  let writing=false;
  async function persistRecovery() {
    if (writing) return;
    writing=true;
    syncing(true);
    while (queued!==undefined) {
      const text=queued;
      queued=undefined;
      try {
        await api.changeChatDraft({...draftAddress,change:{action:"recovery",text}});
        if (queued===undefined) recovery=text!==null;
      } catch {
        if (active && queued===undefined) markUnsaved(true);
      }
    }
    writing=false;
    if (active) syncing(false);
  }
  function edit(next:DraftText,replace=false) {
    if (access.organizing() && (!next.prompt.trim() || next.prompt.trimStart().startsWith("/"))) access.grant(false);
    latest=next;
    display(next);
    let failed=unreadable() && !replace;
    if (!failed) {
      try {writeDraftText(localStorage,key,next);if (replace) setUnreadable(false);} catch {failed=true;}
    }
    markUnsaved(false);
    if (failed || recovery) {
      recovery=true;
      queued=!failed ? null : unreadable() ? {...next,protectOriginal:true} : next;
      void persistRecovery();
    }
    warn(failed && (!unreadable() || !!next.prompt || next.fresh));
  }
  const selection=createMemo(()=>chatSelection(props.data,thread(),scope==="agent" ? undefined : draft()?.choice,catalog()));
  const model=()=>selection().selectedModel;
  const sendModel=createMemo(()=>{
    const choice=model();
    return choice && resolveDestination(choice,catalog()) ? choice : undefined;
  });
  const selected=()=>catalog()?.find(item=>sameModel(item,model()));
  const row=createMemo(()=>props.data.threads.find(item=>item.id===thread()));
  const waiting=()=>!!outbox()?.queue.items.length;
  const responding=()=>!!thread() && props.data.activeThread===thread() && props.data.running;
  const [learned,propose]=createSignal<SkillDraft>();
  const proposal=()=>learned() ?? outbox()?.proposal;
  createEffect(()=>pending() || recovering() || unsaved() || !!proposal(),value=>{props.busy(value);});
  const action=()=>chatCommand(text().prompt);
  const intent=()=>action()==="clear" ? "clear" : sendModel() ? "send" : "setup";
  const textOnly=()=>action()==="compact" || action()==="learn";
  const commands=createCommands(api,props.changes,fail);
  const canCompact=()=>!!thread() && !!props.data.canCompact && !text().fresh;
  const access=createChatAccess({api,changes:props.changes,entry:()=>props.entry,worker:()=>!!props.data.workerLimit || !!row()?.worker,enabled:()=>!action()});
  const working=()=>{const worker=row()?.worker;return !!worker && workerActive(worker);};
  const restricted=()=>textOnly() || access.organizing();
  const incompatible=()=>restricted() && (text().fresh || hasMaterials(draft())) || action()==="compact" && (!props.data.canCompact || !thread());
  const locked=()=>pending() || !draft() || !!thread() && !outbox() || !!proposal() || !props.data.approval;
  const cannotPick=()=>locked() || !!row()?.archived || props.data.running && !responding() || !!chatCommand(text().prompt) || access.organizing() || (draft()?.references.length ?? 0)>=5;
  const interactionBlocked=()=>composing() || picking() || locked() || !props.current || !!props.data.review || !!row()?.archived || !!thread() && !row();
  const blocked=()=>interactionBlocked() || access.selection().blocked || !!props.data.atCapacity || working() ||
    props.data.running && !responding() || !!draft()?.preparing || !!draft()?.error;
  const submitDisabled=()=>intent()==="setup" ? interactionBlocked() : blocked() || intent()==="send" && incompatible();
  if (scope==="agent") createEffect(()=>!blocked() && !text().prompt,available=>{
    props.offer(available ? prompt=>{
      if (blocked() || latest.prompt) return;
      edit({...latest,prompt});field.focus();
    } : undefined);
  });
  createEffect(locked,disabled=>{
    if (focusDraft && !disabled) {
      focusDraft=false;
      if (!document.querySelector("dialog[open]")) field.focus();
    }
  });
  function destination(choice:ModelChoice) {
    const agent=props.entry.agent;
    return {...choice,agentRevision:agent?.revision,accountRevision:props.data.accountRevision,
      memoryRevision:agent ? props.data.memoryRevision : undefined};
  }
  async function run(action:()=>Promise<void>) {
    if (posting || !active) return false;
    posting=true;
    setPending(true);
    fail("");
    try {await action();return true;}
    catch (reason) {if (active) report(reason);return false;}
    finally {
      posting=false;
      if (active) {setPending(false);props.reload();}
    }
  }
  const modelDisabled=()=>locked() || !props.current || working() || props.data.running || waiting() || !!row()?.archived;
  function saveModel(choice:ModelChoice|null) {
    if (modelDisabled()) return;
    void run(async()=>{
      if (scope==="agent") await api.saveAgentModels({id,unattended:{expected:props.data.choice ?? null,choice}});
      else if (await change({action:"model",choice}) && active) await read();
    });
  }
  function references(items:Attachment[]) {
    if (locked() || posting) return;
    void run(async()=>{
      if (await change({action:"references",references:items}) && active) await read();
      if (active) pick(false);
    });
  }
  const [preview,show]=createSignal<number>();
  const [command,reverse]=createSignal(false);
  createEffect(responding,enabled=>enabled ? watchCommandKey(reverse) : undefined);
  function steer(opposite:boolean) {
    const queue=outbox()?.queue;
    if (!responding() || !queue) return;
    const status=queueStatus(queue,props.data);
    const available=status.steeringAvailable && canSteer({id,scope,...access.permissions(),prompt:text().prompt,freshSession:text().fresh || undefined});
    if (followUpMode(props.data.followUp ?? "queue",opposite,available)==="steer") return status.steerAttempt;
  }
  async function updateQueue(command:OutboxCommand) {
    try {await api.changeOutbox({...props.address,command});}
    catch (reason) {if (active) {report(reason);list();}}
  }
  function commandChosen(name:string) {
    access.reset();
    const rest=latest.prompt.replace(/^\s*\/\S*(?:\s|$)/,"");
    edit(name==="/clear" ? {prompt:rest,fresh:true} : {...latest,prompt:name+" "+rest});
    field.focus();
  }
  async function submit(opposite=false) {
    const value=draft(),choice=sendModel(),input=latest,thread=storedAddress(props.address).thread;
    if (!value || submitDisabled() || posting) return;
    const command=chatCommand(input.prompt);
    if (command==="clear") return commandChosen("/clear");
    if (!choice) return props.configure();
    if (!input.prompt.trim() && !hasMaterials(value)) return;
    const {images,references}=value;
    const prompt=input.prompt.trim() ? input.prompt : images.length ? t("添付画像について教えてください。") : t("参照した内容の要点を教えてください。");
    const expected=destination(choice);
    const question={id,scope,prompt,choice,expected,...access.permissions(),freshSession:input.fresh || undefined,
      images:images.length ? {provider:choice.provider,model:choice.model,jpegs:images} : undefined,
      references:references.length ? references.map(({source,preview})=>({...source,digest:preview.digest})) : undefined} as const;
    await run(async()=>{
      let result=thread;
      if (command==="learn" && !thread) {
        const proposal=await api.learn({id,scope,prompt:prompt.trimStart(),expected,choice});
        if (active) propose(proposal);
        return;
      }
      if (thread && (responding() || waiting() || command)) {
        const item={id:crypto.randomUUID(),request:{...question,thread}};
        await api.changeOutbox({...props.address,command:{action:"add",item,attempt:steer(opposite)}});
      } else {
        result=await api.sendChat(thread ? {...question,thread} : {...question,draft:draftAddress.thread,initialApproval:props.data.approval});
      }
      if (!active) return;
      access.reset();
      if (latest===input) edit(empty);
      if (!command && (hasMaterials(value) || value.choice!==undefined)) {
        if (await change({action:"clear"}) && active && result===thread) await read();
      }
      if (active && result!==thread) props.select(result);
    });
  }
  const [stopping,stop]=createSignal(false);
  const learning=()=>!thread() && props.data.running && props.data.activeThread==="";
  function interrupt() {
    const runId=props.data.runId;
    if (!runId || stopping()) return;
    if (learning()) {
      stop(true);
      void api.interrupt({id,scope,thread:thread(),runId}).catch(report).finally(()=>stop(false));
      return;
    }
    if (!responding()) return;
    void run(async()=>{
      if (waiting()) await api.changeOutbox({...props.address,command:{action:"pause"}});
      await api.interrupt({...props.address,runId});
    });
  }
  function cancel() {
    const id=batch ?? draft()?.preparing;
    batch=undefined;
    if (id) void change({action:"cancel",batch:id});
  }
  function add(files:FileList) {
    if (!files.length || batch || restricted() || locked() || draft()?.preparing) return;
    const incoming=Array.from(files);
    const problem=imageProblem(incoming,draft()?.images.length ?? 0);
    if (problem) return fail(problem);
    const token=crypto.randomUUID();
    batch=token;
    void run(async()=>{
      try {await uploadImages(incoming,token,()=>batch===token,change,cancel);}
      catch {if (batch===token) {cancel();fail(t("画像を読み込めませんでした。ファイルを確認してください。"));}}
      finally {if (batch===token) batch=undefined;}
    });
  }
  return <>
    <Show when={scope==="agent" && thread() && props.data.greetingStatus==="pending"}>
      <div class="chat-running" role="status">{t("最初のメッセージは待機中です。先に話しかけると取り消します。")}
        <button disabled={pending() || !props.current} onClick={()=>run(()=>api.cancelGreeting({id,thread:thread()}))}>{t("予約を取り消す")}</button>
      </div>
    </Show>
    <Show when={props.data.greetingStatus==="changed" || props.data.greetingStatus==="failed"}>
      <p role="status" class="chat-disclosure">{t(props.data.greetingStatus==="changed" ?
        "設定または会話が変わったため、最初のメッセージは依頼しませんでした。" :
        "最初のメッセージを取得できませんでした。ここから直接話しかけられます。")}</p>
    </Show>
    <Show when={props.newChat && !proposal() && !props.data.review}>
      <NewChat personal={scope==="personal"} calendar={props.data.calendarEnabled} setup={!sendModel()}
        available={!blocked() && !access.selection().value && !access.permissions().searchMeetings && !text().prompt && !text().fresh && !hasMaterials(draft())}
        choose={(prompt,action)=>{
          if (action==="organize") access.grant("recentProjects");
          edit({prompt,fresh:false});
          if (action==="review" && scope==="personal") pick(true);
          else field.focus();
        }}/>
    </Show>
    <Show when={unreadable()}><div class="draft-read-error" role="alert">
      {t("下書きを読み込めません。送信前に内容とセッションを確認してください。")}
      <Show when={!temporary()}><button disabled={locked()} onClick={()=>restoreText()}>{t("再試行")}</button></Show>
      <Confirm label={t("保存した下書きを置き換える")} disabled={locked() || recovering()}
        message={t("読み込めなかった下書きを現在の入力内容で置き換えますか？")}
        run={()=>edit(latest,true)}/>
    </div></Show>
    <Show when={unsaved()}><p role="alert">{t("下書きを保存できません。画面を切り替える前にコピーしてください。")}
      <button onClick={()=>edit(latest)}>{t("再試行")}</button></p></Show>
    <Show when={error()}><p role="alert">{error()}<button onClick={()=>{fail("");refresh();}}>{t("再試行")}</button></p></Show>
    <Show when={props.data.review?.id} keyed>{review=>
      <ToolConfirmation request={props.data.review!} catalog={catalog()} disabled={!thread() || !props.current || pending()}
        noticeModel={props.data.agentTurn==="notice" ? props.data.agentTurnModel : undefined}
        stop={responding() && props.data.runId && outbox() ? interrupt : undefined}
        decide={allow=>run(()=>api.reviewTool({...props.address,review,allow}))}/>
    }</Show>
    <Show when={props.data.atCapacity && !row()?.archived}>
      <div class="chat-running" role="status">{t("ほかの会話の回答を待ってから送信してください。")}</div>
    </Show>
    <Show when={outbox()?.unchanged}>
      <div class="chat-running" role="status">{t("圧縮できる新しい会話はありません。")}
        <button aria-label={t("閉じる")} onClick={()=>updateQueue({action:"dismiss"})}><X/></button>
      </div>
    </Show>
    <Show when={props.current && props.history && outbox() && queueStatus(outbox()!.queue,props.data).blocked}>
      <div class="chat-failure" role="alert">{t("直近の質問に回答できなかったため、送信を保留しています。")}</div>
    </Show>
    <Show when={props.current && !props.history && props.data.failure} keyed>{failure=>
      <div class="chat-failure" data-status={failure.status} role="alert"><CircleAlert/>
        <div>{failure.status==="interrupted" ? t("回答の生成中にアプリが終了しました。自動で再送はしていません。")
          : failure.status==="cancelled" ? t("回答の生成を中止しました。")
          : failure.detail ? requestError(failure.detail) : t("回答を取得できませんでした。")}
          <small>{failure.retry || row()?.archived ? t("質問は履歴に保存されています。")
            : t("実行結果と添付・許可を確認し、必要なら新しい質問として送ってください。")}</small>
        </div>
        <Show when={!row()?.archived && failure.retry} keyed>{retry=>
          <button disabled={blocked() || props.data.running || !sendModel()} onClick={()=>{
            const choice=sendModel();
            if (choice) void run(async()=>{await api.retryChat({...props.address,...retry,choice,expected:destination(choice)});});
          }}>{scope ? t("再試行") : t("会議の内容と再送")}</button>
        }</Show>
      </div>
    }</Show>
    <Show when={waiting()}><WaitingList queue={outbox()!.queue} data={props.data} address={props.address}
      change={updateQueue} catalog={catalog()} api={api}/></Show>
    <Show when={!props.data.review && proposal()}>{item=>
      <SkillEditor api={api} initial={item()} done={saved=>{
        if (learned()) {propose(undefined);if (saved) edit(empty);}
        else void updateQueue({action:"finishProposal"});
      }}/>}
    </Show>
    <form class="composer solid-composer" inert={!!props.data.review || !!proposal()} hidden={!!props.data.review || !!proposal()} data-unsaved={locked() || recovering() || unsaved() || !!error() || hasMaterials(draft()) || waiting() || props.data.running || undefined}
      onSubmit={event=>{event.preventDefault();void submit();}}
      onPaste={event=>{if (event.clipboardData?.files.length) {event.preventDefault();add(event.clipboardData.files);}}}
      onDragOver={event=>event.preventDefault()} onDrop={event=>{event.preventDefault();if (event.dataTransfer) add(event.dataTransfer.files);}}>
      <Show when={draft()?.choice!==undefined && props.data.choice && model() && !sameModel(props.data.choice,model())}>
        <div class="model-switch" role="status">
          <bdi>{destinationLabel(props.data.choice!,catalog())}</bdi> → <strong><bdi>{destinationLabel(model()!,catalog())}</bdi></strong>
        </div>
      </Show>
      <Show when={text().fresh}><div class="fresh-session" role="status">
        {textOnly() ? t("このコマンドを使うにはセッションの切り替えを取り消してください。") : t("次の質問から新しいセッションを開始します。これまでの発言は送りません。")}
        <button type="button" disabled={locked()} aria-label={t("新しいセッションを取り消す")} onClick={()=>edit({...latest,fresh:false})}>×</button>
      </div></Show>
      <Show when={temporary()}><span role="status">{t("一時保存の下書き")}</span></Show>
      <Show when={draft()?.preparing}><button type="button" onClick={cancel}>{t("キャンセル")}</button></Show>
      <Show when={draft()?.error}><p role="alert">{draft()?.error==="size" ? t("下書きの画像が合計25 MiBを超えます。不要な添付を外してください。") : t("画像を読み込めませんでした。ファイルを確認してください。")}
        <button type="button" onClick={()=>change({action:"dismiss"})}>{t("閉じる")}</button></p></Show>
      <Show when={draft()?.images.length}><div class="chat-attachments">
        <For each={draft()?.images}>{(image,index)=><span>
          <button type="button" aria-haspopup="dialog" aria-label={t("添付画像 {0}",index()+1)}
            onClick={()=>show(index())}><img alt="" width="48" src={"data:image/jpeg;base64,"+image}/></button>
          <button type="button" disabled={locked() || !!draft()?.preparing} aria-label={t("画像 {0} を外す",index()+1)}
            onClick={()=>{const position=index();void run(async()=>{if (await change({action:"remove",index:position}) && active) await read();});}}>×</button>
        </span>}</For>
        <Show when={textOnly()} fallback={<Show when={model()}>{choice=>
          <small>{t("{0} に今回だけ画像を送り、この会話に保存します。",destinationLabel(choice(),catalog()))}</small>}</Show>}>
          <p role="alert">{t("このコマンドを使うには画像を外してください。")}</p>
        </Show>
        <Show when={preview()!==undefined}><ImagePreview start={preview()!} count={draft()!.images.length}
          load={async index=>draft()!.images[index]} close={()=>show(undefined)}/></Show>
      </div></Show>
      <Show when={draft()?.references.length}><div class="reference-chips">
        <For each={draft()?.references}>{reference=><ReferenceChip {...reference} disabled={locked()}
          remove={()=>references(draft()!.references.filter(item=>item!==reference))}/>}</For>
        <small>{textOnly() ? t("このコマンドを使うには参照を外してください。") : t("選択したタイトル・日時・本文は今回だけ送信します。回答は履歴に残ります。")}</small>
      </div></Show>
      <Show when={access.organizing()} fallback={<Grants access={access} disabled={locked()} focus={()=>field.focus()}/>}>
        <ProjectScope disabled={locked()} cancel={()=>{access.grant(false);field.focus();}}/>
      </Show>
      <QuestionField api={api} reset={access.reset} commands={commands} input={input=>{field=input;}} meeting={!scope} prompt={text().prompt}
        disabled={locked() || !!row()?.archived} canCompact={canCompact()} compose={compose}
        edit={prompt=>{if (prompt!==latest.prompt) edit({...latest,prompt});}} command={commandChosen} send={submit}/>
      <Show when={action()==="learn"}>
        <Show when={model()} fallback={<small>{t("チャット入力欄でモデルを選択してください。")}</small>}>{choice=>
          <small>{t("/learn の送信先：{0}",destinationLabel(choice(),catalog()))}</small>}</Show>
        <small>{t("入力と現在のセッションの直近40件までを送ります。スキルは確認後に保存されます。")}</small></Show>
      <Show when={action()==="compact"}><small role="status">{props.data.canCompact ? t("前の要約とその後の発言を最大40件送ります。元の履歴は残り、次の質問から要約を使います。") : t("回答のある会話で使えます。")}</small></Show>
      <div class="composer-actions">
        <input type="file" hidden ref={file} multiple accept="image/png,image/jpeg,image/webp,image/gif,image/tiff" aria-label={t("画像を添付")}
          disabled={locked() || restricted()} onChange={()=>{if (file.files) add(file.files);file.value="";}}/>
        <Show when={!access.organizing()}><Popover label={t("追加")} class="chat-options" triggerClass="quiet composer-add" onOpenChange={commands.openMenu} trigger={<Plus aria-hidden="true"/>} disabled={locked()}>
          {close=><>
            <Show when={!textOnly()}>
              <button class="quiet chat-attach" type="button" disabled={locked() || !!draft()?.preparing || (draft()?.images.length ?? 0)>=chatImageLimits.count}
                onClick={()=>{close();file.click();}}><ImagePlus/>{t("画像を添付")}</button>
              <button type="button" class="quiet reference-trigger" aria-haspopup="dialog" disabled={cannotPick()} onClick={()=>{close();pick(true);}}>
                <Show when={scope} fallback={<><MessagesSquare/>{t("チャットを参照")}</>}><NotebookText/>{t("ミーティングやチャットを参照")}</Show>
              </button>
            </Show>
            <Show when={!thread() && scope!=="agent" && draft()?.choice && !text().prompt && !text().fresh && !hasMaterials(draft()) && !unreadable()}>
              <button type="button" class="quiet" disabled={modelDisabled()} onClick={()=>{close();saveModel(null);}}>
                <Trash2/>{t("下書きを破棄")}</button>
            </Show>
            <CommandMenu commands={commands} close={close} disabled={locked() || !!row()?.archived} command={commandChosen} canCompact={canCompact()}/>
            <Show when={!action()}><AccessOptions access={access} disabled={locked() || !props.current || !!row()?.archived || working()}/></Show>
          </>}
        </Popover></Show>
        <Show when={!restricted() && !props.data.agentTurn && !props.data.workerLimit && !row()?.worker && !row()?.settled && !row()?.archived && props.data.approval}>
          {mode=><ApprovalPicker share={scope==="agent"} mode={mode()} openReview={()=>reviewSettings(true)} disabled={locked() || !props.current}
            change={value=>{
              const previous=mode();
              void run(()=>api.setChatApproval({...props.address,mode:value,previous}));
            }}/>}
        </Show>
        <ChatModel label={t(scope==="agent" ? "Bot のモデル" : "この会話のモデル")}
          hint={scope==="agent" ? t("この Bot のチャットと自動実行に反映されます。取り込みには全 Bot 共通のモデルを使います。") : undefined}
          catalog={catalog()} current={model()} custom={scope!=="agent" && !!selection().choice} disabled={modelDisabled()}
          choose={item=>saveModel(item && chatModelChoice(item,model()))}/>
        <Show when={reasoningSteps(selected()).length}>
          <select aria-label={t("推論強度")} disabled={modelDisabled()} onChange={event=>{
            const thinking=reasoningSteps(selected()).find(level=>level===event.currentTarget.value);
            const choice=model();
            if (choice) saveModel({...choice,thinking});
          }}>
            <For each={reasoningSteps(selected())}>{level=><option value={level ?? ""} selected={level===model()?.thinking}>{level ? t(intensity[level]) : t("デフォルト")}</option>}</For>
          </select>
        </Show>
        <Show when={(responding() || learning()) && props.data.runId && (learning() || locked() || !text().prompt.trim() && !hasMaterials(draft()))}
          fallback={<button class="primary composer-send" disabled={submitDisabled()} type="submit"
            data-mode={responding() || waiting() ? steer(command()) ? "steer" : "queue" : undefined}
            onClick={event=>{event.preventDefault();void submit(event.metaKey);}}>
            {intent()==="clear" ? t("新しいセッション") : intent()==="setup" ? t("AI を設定") : action()==="learn" && !thread() ? t("手順の提案を依頼") : action()==="compact" ? t("会話を圧縮") : steer(command()) ? t("追加指示") : responding() || waiting() ? t("待機列に追加") : scope ? t("質問を送信") : t("会議の内容と質問を送信")}
          </button>}>
          <button type="button" class="primary composer-send" disabled={learning() ? stopping() : pending() || !outbox()} onClick={interrupt}>{t("中止")}</button>
        </Show>
      </div>
    </form>
    <Show when={reviewOpen()}><AutoReviewDialog api={api} close={()=>reviewSettings(false)}/></Show>
    <Show when={picking()}><ReferencePicker api={api} thread={thread()} meetings={!!scope} items={draft()?.references ?? []}
      disabled={cannotPick()} close={()=>pick(false)} attach={item=>references([...draft()!.references,item])}/></Show>
  </>;
}
