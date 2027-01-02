import { createSignal, For, onCleanup, Show } from "solid-js";
import { Compass, Inbox, ArrowRight, CalendarDays, ChevronRight, Database, SlidersHorizontal, SquarePen } from "@lucide/solid";
import { inboxQuery, type Directory } from "./agents/inbox-query";
import type { Client, StorageBytes } from "../contract/api";
import type { PendingRecording } from "../contract/media";
import { failureMessage } from "./transcription";
import type { Project } from "../contract/library";
import { projectLabel } from "./language-core";
import { createLanguage, createTranslator } from "./language";
import { Upcoming } from "./calendar/Agenda";
import { ProjectMark } from "./projects/ProjectMark";
import { libraryQuery } from "./projects/library-query";
import { ArchivedEdits } from "./recovery/ArchivedEdits";
import { CheckAccess } from "./Recording";
import { requestSetting } from "./setting-request";
import { formatBytes, storageParts } from "./storage-size";
import { date } from "./time";
import { latestRequest } from "./workspace-changes";

type Calendar=Parameters<typeof Upcoming>[0];
type Links={
  guide?:()=>void;resume:boolean;
  schedule:()=>void;agenda:Calendar["agenda"];source?:Calendar["source"];event:Calendar["open"];
  api:Calendar["api"] & Pick<Client,"recents"|"storageBytes"|"restoreNoteCopy">;
  changes:EventTarget;create:()=>void;open:(id:string)=>void;projects:(id?:string)=>void;
};

function DashboardSummary(props:{api:Links["api"];counts:Directory["counts"];openInbox:()=>void}) {
  const t=createTranslator(),language=createLanguage();
  const {counts}=props;
  counts.watch();
  const [bytes,show]=createSignal<StorageBytes|null>();
  const [expanded,toggle]=createSignal(false);
  const request=latestRequest();
  onCleanup(()=>request.cancel());
  void request.run(()=>props.api.storageBytes({}),show,()=>show(null));
  const total=()=>{
    const parts=bytes();
    return parts ? formatBytes(Object.values(parts).reduce((sum,value)=>sum+value,0),language()) :
      t(parts===null ? "取得できません" : "読み込み中…");
  };
  return <div class="dashboard-summary">
    <button class="home-inbox" onClick={props.openInbox}><Inbox/><span>{t("Bot の受信箱")}
      <strong>{counts.error() ? t("取得できません") : !counts.data() ? t("読み込み中…") :
        counts.data()!.total ? t("未読 {0} 件",counts.data()!.total) : t("未読はありません")}</strong></span><ChevronRight/>
    </button>
    <button class="storage-summary" disabled={!bytes()} aria-expanded={expanded() ? "true" : "false"} onClick={()=>toggle(!expanded())}>
      <Database/><span>{t("ローカルストレージ使用量")}<strong>{total()}</strong>
        <Show when={bytes()}>{parts=><span class="storage-bar" aria-hidden="true">
          {storageParts.map(([key])=><i data-part={key} style={{"flex-grow":parts()[key]}}/>)}
        </span>}</Show>
      </span><ChevronRight/>
    </button>
    <Show when={expanded() && bytes()}>{parts=><dl class="storage-breakdown" aria-label={t("ストレージの内訳")}>
      {storageParts.map(([key,label])=><div>
        <dt><i data-part={key}/>{t(label)}</dt><dd>{formatBytes(parts()[key],language())}</dd>
      </div>)}
    </dl>}</Show>
  </div>;
}

function ProjectRows(props:{items:Project[];open:Links["projects"]}) {
  return <For each={props.items} keyed={row=>row.id}>{row=>
    <button class="row" onClick={()=>props.open(row().id)}>
      <ProjectMark appearance={row().appearance}/><bdi class="truncate">{projectLabel(row().name)}</bdi><ChevronRight/>
    </button>}
  </For>;
}

function recentMeetings(props:Pick<Links,"api"|"changes">) {
  return libraryQuery(props.changes,()=>props.api.recents({}));
}

type PendingProps={
  api:Pick<Client,"pendingRecordings">;changes:EventTarget;busy:boolean;
  openRecording:(item:PendingRecording)=>void;transcribe:(item:PendingRecording)=>void;
};

function PendingRecordings(props:PendingProps) {
  const t=createTranslator(),language=createLanguage();
  let offset=0;
  const page=inboxQuery(props.changes,async current=>{
    const result=await props.api.pendingRecordings({offset});
    if (offset && !result.items.length && current()) {
      offset=0;
      return props.api.pendingRecordings({offset});
    }
    return result;
  },event=>event.kind==="pending" || event.kind==="recordings" || event.kind==="meeting" || event.kind==="meetings");
  page.watch();
  function move(next:number) {offset=next;page.refresh();}
  return <Show when={!page.error()} fallback={<p role="alert">{page.error()} <button onClick={page.refresh}>{t("再試行")}</button></p>}>
    <Show when={page.data()?.items.length}>
      <section aria-label={t("未処理の録音")}>
        <h3>{t("未処理の録音")}</h3>
        <For each={page.data()?.items} keyed={item=>item.recording}>{item=>
          <div class="pending-recording">
            <button class="row" onClick={()=>props.openRecording(item())}>
              <bdi class="truncate">{item().title}</bdi>
              <small>{(language(),date(item().created))} · {item().failure ? (language(),failureMessage(item().failure!)) : t("未処理")}</small>
            </button>
            <button disabled={props.busy || page.loading()} onClick={()=>props.transcribe(item())}>
              {t(item().failure ? "再試行":"文字起こし")}
            </button>
          </div>}
        </For>
        <Show when={page.data()?.more || offset>0}><div class="paging">
          <button disabled={page.loading() || !offset} onClick={()=>move(Math.max(0,offset-10))}>{t("前へ")}</button>
          <button disabled={page.loading() || !page.data()?.more} onClick={()=>move(offset+10)}>{t("次へ")}</button>
        </div></Show>
      </section>
    </Show>
  </Show>;
}

export function Home(props:Links & PendingProps & {workspace:string;counts:Directory["counts"];openInbox:()=>void}) {
  const t=createTranslator();
  const recent=recentMeetings(props);
  const empty=()=>!recent.data()?.meetings.length && !recent.data()?.projects.length;
  return <section class="panel details library home" aria-label={t("ダッシュボード")}>
    <header><h2>{t("ダッシュボード")}</h2>
      <button class="primary" onClick={()=>props.create()}><SquarePen/>{t("新しいミーティング")}</button>
    </header>
    <Show when={!props.busy && recent.data() && (empty() || props.resume)}>
      <div class="actions dashboard-setup">
        <Show when={props.guide} fallback={
          <button class="quiet" onClick={event=>void requestSetting(props.changes,{page:"recording"},event.currentTarget)}>
            <SlidersHorizontal/>{t("録音と文字起こしの設定")}
          </button>}>
          <button class="quiet setup-entry" onClick={()=>props.guide?.()}><Compass/>{t(props.resume ? "初期設定を再開" : "初期設定ガイド")}</button>
        </Show>
        <Show when={empty()}><CheckAccess changes={props.changes}/></Show>
      </div>
    </Show>
    <PendingRecordings {...props}/>
    <ArchivedEdits api={props.api} workspace={props.workspace} openNote={props.open}/>
    <DashboardSummary api={props.api} counts={props.counts} openInbox={props.openInbox}/>
    <Show when={props.source}>{source=><Upcoming schedule={props.schedule} api={props.api} agenda={props.agenda} source={source()} open={props.event}/>}</Show>
    <LibraryRows recent={recent} items={recent.data()?.projects ?? []} open={props.open} projects={props.projects}/>
  </section>;
}

type LibraryLinks=Pick<Links,"open"|"projects"> & {items:Project[]};

export function WorkspaceOverview(props:LibraryLinks & Pick<Links,"api"|"changes">) {
  const t=createTranslator();
  const recent=recentMeetings(props);
  return <section class="panel details library workspace-overview" aria-label={t("ワークスペース")}>
    <header><h2>{t("ワークスペース")}</h2></header>
    <LibraryRows {...props} recent={recent} workspace/>
  </section>;
}

function LibraryRows(props:LibraryLinks & {recent:ReturnType<typeof recentMeetings>;workspace?:boolean}) {
  const t=createTranslator();
  const projects=()=><section><div class="actions"><h3>{t("プロジェクト")}</h3>
      <button class="quiet" onClick={()=>props.projects()}>{t("すべてのプロジェクト")}<ArrowRight/></button>
    </div>
      <Show when={props.items.length || !props.workspace} fallback={<button class="quiet" onClick={()=>props.projects()}>{t("プロジェクトを作成")}</button>}>
        <ProjectRows items={props.items} open={props.projects}/>
      </Show>
    </section>;
  return <>
    {props.workspace && projects()}
    <Show when={props.recent.error()}><p role="alert">{props.recent.error()} <button onClick={props.recent.refresh}>{t("再試行")}</button></p></Show>
    <section><h3>{t("最近更新したミーティング")}</h3>
      <Show when={props.recent.data()}>{rows=>
        <For each={rows().meetings} keyed={row=>row.id} fallback={<p class="notice">{t("まだ会議はありません。")}</p>}>{row=>
          <button class="row recent-meeting" onClick={()=>props.open(row().id)}>
            <CalendarDays/><bdi class="truncate">{row().title}</bdi><small>{date(row().created)}</small><ChevronRight/>
          </button>}
        </For>}
      </Show>
    </section>
    {!props.workspace && projects()}
  </>;
}
