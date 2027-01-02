import { createMemo, createSignal, For, Show, untrack } from "solid-js";
import { Folder, FolderPlus, MessagesSquare, Pencil, Plus, Star, Tags, Trash2, Undo2, Users, X } from "@lucide/solid";
import type { Client } from "../contract/api";
import type { Project } from "../contract/library";
import type { MeetingSnapshot } from "../contract/workspace";
import { checkedLabels, tagKey, type SavedLabels } from "../contract/meeting-labels";
import { EditorDialog } from "./EditorDialog";
import { projectLabel, requestError } from "./language-core";
import { createTranslator } from "./language";
import { ProjectEditor } from "./projects/ProjectEditor";
import { ProjectMark } from "./projects/ProjectMark";
import { Participants } from "./calendar/EventBody";
import "./meeting-info.css";
import "./meeting-labels.css";

type Fields=Omit<Parameters<Client["organize"]>[0],"id">;
type Editor={save:(fields:Fields)=>Promise<void>;close:()=>void;notify:(message:string)=>void};

function TagList(props:{tags:string[];remove?:(tag:string)=>void}) {
  const t=createTranslator();
  return <Show when={props.tags.length}><ul class="meeting-tags" aria-label={t("タグ")}>
    <For each={props.tags}>{tag=><li><span>{tag}</span>{props.remove &&
      <button type="button" aria-label={t("タグ「{0}」を削除",tag)} onClick={()=>props.remove?.(tag)}><X/></button>}
    </li>}</For>
  </ul></Show>;
}

function LabelEditor(props:Editor & {labels?:SavedLabels}) {
  const t=createTranslator();
  const initial=untrack(()=>props.labels);
  const [description,describe]=createSignal(initial?.description ?? "");
  const [tags,setTags]=createSignal(initial?.tags ?? []);
  const [entry,type]=createSignal("");
  const dirty=()=>description()!==(initial?.description ?? "") || !!entry().trim() || JSON.stringify(tags())!==JSON.stringify(initial?.tags ?? []);
  const stale=()=>initial?.revision!==props.labels?.revision;
  const warning=createMemo(()=>!entry().trim() ? "" : tags().some(tag=>tagKey(tag)===tagKey(entry())) ?
    t("このタグは追加済みです。") : tags().length>=100 ? t("タグは100件までです。") : "");
  let input!:HTMLInputElement;
  function add() {
    if (!entry().trim() || warning()) return;
    setTags([...tags(),entry().trim()]);type("");input.focus();
  }
  async function save() {
    const values=checkedLabels(description(),entry().trim() ? [...tags(),entry()] : tags());
    await props.save({labels:{...values,expected:initial?.revision ?? null}});
    props.close();props.notify(t("説明とタグを保存しました"));
  }
  return <EditorDialog title={t("説明とタグを編集")} submit={t("変更を保存")} dirty={dirty()} save={save}
    close={props.close} disabled={!dirty() || stale() || !!warning()} focus="description">
    <label data-setting="description" class="label-description">{t("会議の説明")}<small>{description().length} / 240</small>
      <input name="description" maxlength={240} value={description()} placeholder={t("会議の目的や決まったこと")}
        onInput={event=>describe(event.currentTarget.value)}/>
    </label>
    <div class="tag-field">
      <label for="meeting-tag">{t("タグ")}</label>
      <TagList tags={tags()} remove={removed=>{setTags(tags().filter(tag=>tag!==removed));input.focus();}}/>
      <div class="tag-input">
        <input ref={input} id="meeting-tag" maxlength={120} value={entry()} onInput={event=>type(event.currentTarget.value)}
          placeholder={t("入力して Enter で追加")} aria-invalid={warning() ? "true":"false"} aria-describedby={warning() ? "tag-warning":undefined}
          onKeyDown={event=>{
            if (event.key!=="Enter" || event.isComposing || event.keyCode===229) return;
            event.preventDefault();add();
          }}/>
        <button type="button" disabled={!entry().trim() || !!warning()} onClick={add}><Plus/>{t("追加")}</button>
      </div>
      {warning() && <small id="tag-warning" role="alert">{warning()}</small>}
    </div>
    <Show when={stale()} fallback={<small>{t("説明とタグは会議検索に使われ、許可した AI ツールからも参照できます。")}</small>}>
      <div class="label-conflict" role="alert">{t("別の操作で更新されました。下書きをコピーしてから、最新の内容を開いてください。")}
        <button type="button" onClick={props.close}>{t("下書きを破棄して最新の内容を表示")}</button>
      </div>
    </Show>
  </EditorDialog>;
}

const names=(value:string)=>value.split(/\r?\n|、/).map(name=>name.trim()).filter(Boolean);

function ParticipantEditor(props:Editor & {value:string}) {
  const t=createTranslator();
  const initial=untrack(()=>props.value);
  const people=names(initial);
  const [rows,update]=createSignal((people.length ? people : [""]).map((name,key)=>({key,name})));
  let nextKey=Math.max(1,people.length),fields!:HTMLDivElement;
  const value=createMemo(()=>rows().map(row=>row.name.trim()).filter(Boolean).join("\n"));
  const dirty=()=>value()!==people.join("\n");
  const stale=()=>initial!==props.value;
  function add() {
    update([...rows(),{key:nextKey++,name:""}]);
    queueMicrotask(()=>fields.querySelectorAll("input")[rows().length-1]?.focus());
  }
  function remove(index:number) {
    const inputs=fields.querySelectorAll("input");
    (inputs[index+1] ?? inputs[index-1] ?? fields.querySelector<HTMLButtonElement>(".add-participant"))?.focus();
    update(rows().filter((_,i)=>i!==index));
  }
  async function save() {
    await props.save({participants:value(),expectedParticipants:initial});
    props.close();props.notify(t("参加者を保存しました"));
  }
  return <EditorDialog title={t("参加者を編集")} submit={t("参加者を保存")} dirty={dirty()} close={props.close}
    save={save} disabled={!dirty() || stale()} focus="participants">
    <div class="participant-fields" ref={fields} data-setting="participants">
      <For each={rows()} keyed={row=>row.key}>{(row,index)=><div>
        <input name="participants" aria-label={t("参加者 {0}",index()+1)} placeholder={t("名前またはメールアドレス")}
          value={row().name} onInput={event=>{
            const name=event.currentTarget.value;
            update(rows().map(item=>item.key===row().key ? {...item,name}:item));
          }} onKeyDown={event=>{
            if (event.key!=="Enter" || event.isComposing || event.keyCode===229) return;
            event.preventDefault();
            const next=fields.querySelectorAll("input")[index()+1];
            if (next) next.focus();else if (row().name.trim()) add();
          }}/>
        <button type="button" class="quiet" aria-label={t("参加者 {0} を削除",index()+1)} onClick={()=>remove(index())}><X/></button>
      </div>}</For>
      <button type="button" class="quiet add-participant" onClick={add}><Plus/>{t("参加者を追加")}</button>
    </div>
    {stale() && <p role="alert">{t("別の操作で更新されました。下書きをコピーしてから、最新の内容を開いてください。")}</p>}
  </EditorDialog>;
}

type Props={
  api:Pick<Client,"organize"> & Parameters<typeof ProjectEditor>[0]["api"];
  id:string;detail:MeetingSnapshot;projects:Project[];recording:boolean;
  chat:()=>void;notify:Editor["notify"];saved:(id:string)=>void;flush:()=>Promise<boolean>;
};

export function MeetingInfo(props:Props) {
  const t=createTranslator();
  const metadata=()=>props.detail.metadata;
  const labels=()=>metadata()?.labels;
  const empty=()=>!labels()?.description && !labels()?.tags.length;
  const participants=()=>metadata()?.participants ?? props.detail.draftEvent?.participants ?? "";
  const people=createMemo(()=>names(participants()));
  const linked=()=>metadata()?.event ?? props.detail.draftEvent;
  const projectId=()=>metadata() ? metadata()?.projectId ?? null : props.detail.meeting?.initialProject ?? null;
  const [editing,edit]=createSignal<"labels"|"participants">();
  const [project,choose]=createSignal<{project?:Project}>();
  const [busy,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  async function save(fields:Fields) {
    const id=props.id;
    const draft=!metadata();
    await props.api.organize({id,...fields});
    if (draft) props.saved(id);
  }
  async function update(fields:Fields) {
    if (busy()) return;
    lock(true);fail("");
    try {
      if (fields.trashed && !await props.flush()) return;
      await save(fields);
    } catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  function move(event:MouseEvent,id:string|null) {
    event.preventDefault();
    if (projectId()!==id) void update({expectedProjectId:projectId(),projectId:id});
  }
  return <section class="details meeting-info" data-unsaved={busy() || undefined}>
    <div class="actions info-shortcuts">
      <button onClick={()=>props.chat()} disabled={!metadata() || metadata()?.trashed}><MessagesSquare/>{t("会議チャット")}</button>
      <button disabled={busy()} aria-pressed={metadata()?.favorite ? "true":"false"} onClick={()=>void update({favorite:!metadata()?.favorite})}>
        <Star fill={metadata()?.favorite ? "currentColor":"none"}/>{t(metadata()?.favorite ? "お気に入りから外す":"お気に入りに追加")}
      </button>
    </div>
    {error() && <p role="alert">{error()}</p>}
    <Show when={metadata() && !(empty() && metadata()?.trashed)}>
      <section class="meeting-labels" aria-label={t("説明とタグ")}>
        <div class="label-heading"><h3><Tags/>{t("説明とタグ")}</h3>
          <Show when={!metadata()?.trashed}><button class="quiet" aria-label={t("説明とタグを編集")} onClick={()=>edit("labels")}>
            {empty() ? <Plus/> : <Pencil/>}{t(empty() ? "追加":"編集")}
          </button></Show>
        </div>
        {empty() && <p class="label-hint">{t("目的やキーワードを添えて、あとから会議を見つけやすくします。")}</p>}
        {labels()?.description && <p>{labels()?.description}</p>}
        <TagList tags={labels()?.tags ?? []}/>
      </section>
    </Show>
    <section class="meeting-participants">
      <div class="label-heading">
        <h3><Users/>{t("参加者")}{!!people().length && <small>{people().length}</small>}</h3>
        <button class="quiet" aria-label={t(people().length ? "参加者を編集":"参加者を追加")} onClick={()=>edit("participants")}>
          {people().length ? <Pencil/> : <Plus/>}{t(people().length ? "編集":"追加")}
        </button>
      </div>
      <Show when={people().length} fallback={<p>{t("参加者はまだ登録されていません。")}</p>}>
        <Show when={linked()} fallback={<ul><For each={people()}>{name=>
          <li><span aria-hidden="true">{Array.from(name)[0]}</span><bdi>{name}</bdi></li>}</For></ul>}>
          <Participants names={people().join("、")} icon={false}/>
        </Show>
      </Show>
    </section>
    <section class="info-projects">
      <div class="label-heading"><h3><Folder/>{t("プロジェクト")}</h3>
        <button class="quiet" onClick={()=>choose({})}><FolderPlus/>{t("新規プロジェクト")}</button>
      </div>
      <div class="actions project-membership">
        <label><input type="radio" name="project" disabled={busy()} checked={projectId()===null}
          onClick={event=>move(event,null)}/>{t("未分類")}</label>
      </div>
      <For each={props.projects} keyed={item=>item.id}>{item=><div class="actions project-membership">
        <label><input type="radio" name="project" disabled={busy()} checked={projectId()===item().id}
          onClick={event=>move(event,item().id)}/><ProjectMark appearance={item().appearance}/><bdi>{projectLabel(item().name)}</bdi></label>
        <button class="quiet" onClick={()=>choose({project:item()})}>{t("編集")}</button>
      </div>}</For>
    </section>
    <footer>
      <button class={metadata()?.trashed ? "restore-meeting":"trash-meeting"} disabled={busy() || props.recording || !metadata()}
        onClick={()=>void update({trashed:!metadata()?.trashed})}>
        {metadata()?.trashed ? <Undo2/> : <Trash2/>}{t(metadata()?.trashed ? "元に戻す":"ゴミ箱に移動")}
      </button>
    </footer>
    <Show when={editing()==="labels"}><LabelEditor save={save} labels={labels()} close={()=>edit(undefined)} notify={props.notify}/></Show>
    <Show when={editing()==="participants"}><ParticipantEditor save={save} value={participants()} close={()=>edit(undefined)} notify={props.notify}/></Show>
    <Show when={project()} keyed>{target=><ProjectEditor api={props.api} project={target.project} close={()=>choose(undefined)} done={()=>choose(undefined)}/>}</Show>
  </section>;
}
