import { createEffect, createMemo, createSignal, createStore, For, reconcile, Show, untrack } from "solid-js";
import { ChevronDown, AudioLines, CheckSquare, Ellipsis, Image, ListChecks, ScanText, Search, Square, SquarePen, X, Zap } from "@lucide/solid";
import type { ChatHit, ChatSearch } from "../../contract/assistant";
import { Upcoming } from "../calendar/Agenda";
import { AgentSidebar } from "../agents/AgentSidebar";
import { ChatResults, createChatResults } from "./ChatResults";
import type { Client } from "../../contract/api";
import type { LibraryResults, Project, SearchHit } from "../../contract/library";
import { FilterChips, SearchFilters } from "./SearchFilters";
import { exactTags, hasFilters, qualifiers, resolveQualifiers } from "./search-qualifiers";
import { searchTerms } from "../../contract/search";
import { ProjectSidebar } from "../projects/ProjectSidebar";
import { SidebarThreads } from "../chat/SidebarThreads";
import { SidebarTabs } from "../SidebarTabs";
import type { SidebarTab } from "../navigation";
import { highlight } from "../Highlight";
import { projectLabel, requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import { searchFields } from "../search-fields";
import { selectItem, type Selection } from "../list-selection";
import { SelectionBar } from "../meetings/SelectionBar";
import type { Review } from "../meetings/MeetingReview";
import type { RecordingJob } from "../../contract/media";
import { meetingSections } from "../meetings/sections";
import { SidebarDivider } from "../SidebarDivider";
import { clock, date, elapsed, groupLabel, type GroupKey, phases } from "../time";
import "./dialog.css";
import { subscribeLibraryPage } from "./library-page";
import { availableScopes, currentScope, pageFor, recoverPages, type SearchFilter, type Scope } from "./sidebar-scopes";

type Calendar=Parameters<typeof Upcoming>[0];
type Props=Parameters<typeof SidebarThreads>[0] & Pick<Parameters<typeof AgentSidebar>[0],"directory"|"inbox"|"showInbox"|"showAutomations"> & {
  api:Calendar["api"] & Pick<Client,"readLibraryPage"|"releaseLibraryPage"|"searchTags"|"searchChats"|"project"|"removeProject">;visible:boolean;
  editAgent:Parameters<typeof AgentSidebar>[0]["edit"];openAgent:(id:string)=>void;agent?:string;
  openProject:(id:string)=>void;selectedProject?:string;
  sidebarTab:SidebarTab;selectTab:(tab:SidebarTab)=>void;searchOpen:boolean;closeSearch:()=>void;
  agenda:Calendar["agenda"];watchAgenda:(active:boolean)=>void;calendar?:boolean;source?:Calendar["source"];event:Calendar["open"];
  schedule:()=>void;quick:()=>void;busy:boolean;dock:()=>import("@solidjs/web").JSX.Element;create:()=>void;openChat:(hit:ChatHit)=>void;review:(value:Review)=>void;job?:RecordingJob;series?:string;projects:Project[];selected?:string;shot?:string;open:(id:string,shot?:string,tab?:string,query?:string)=>void;
};
const labels={chats:"チャット",meetings:"会議",images:"画像",projects:"プロジェクト"} as const;

export function LibraryBrowser(props:Props) {
  function dismiss() {
    // Navigation checks for open dialogs synchronously, before the next Solid update.
    document.querySelector<HTMLDialogElement>("dialog.search-dialog[open]")?.close();
    props.closeSearch();
  }
  return <>
    <LibraryPanel {...props}/>
    <LibraryPanel {...props} modal visible={props.searchOpen}
      open={(...args)=>{dismiss();props.open(...args);}}
      openProject={id=>{dismiss();props.openProject(id);}}
      openChat={hit=>{dismiss();props.openChat(hit);}}/>
  </>;
}

function LibraryPanel(props:Props & {modal?:boolean}) {
  const {api,changes,modal}=props;
  const resultsId=modal ? "search-results" : "meeting-results";
  const t=createTranslator();
  const language=createLanguage();
  const shortDate=createMemo(()=>new Intl.DateTimeFormat(language(),{month:"numeric",day:"numeric"}));
  const meetingDate=createMemo(()=>new Intl.DateTimeFormat(language(),{dateStyle:"medium",timeStyle:"short"}));
  const [filter,setFilter]=createSignal<SearchFilter>({});
  const [loaded,ready]=createSignal<{requested:SearchFilter;displayed:SearchFilter}>();
  const displayed=()=>loaded()?.requested===filter() ? loaded()?.displayed : undefined;
  const pageFilter=()=>displayed() ?? filter();
  const tab=()=>modal ? "meetings" : props.sidebarTab;
  const searching=createMemo(()=>!!filter().query?.trim() || hasFilters(filter()));
  const meetings=createMemo(()=>tab()==="meetings" || searching());
  function switchTab(next:SidebarTab) {
    if (searching()) update({},true);
    select(undefined);cancel();props.selectTab(next);
  }
  const [selection,select]=createSignal<Selection>();
  const upcoming=createMemo(()=>!modal && props.visible && !selection() && !searching() && tab()==="meetings" && !pageFilter().offset);
  if (!modal) createEffect(upcoming,active=>{props.watchAgenda(active);});
  const [preferred,choose]=createSignal<Scope>();
  const [page,patch]=createStore<LibraryResults>({items:[],more:false});
  const [error,fail]=createSignal("");
  const [retrying,setRetrying]=createSignal(false);
  const results=()=>displayed() ? page : undefined;
  const invalid=createMemo(()=>{
    const {query,from,until}=filter();
    if (from!=null && until!=null && from>=until) return t("終了日は開始日以降にしてください。");
    try {searchTerms(query ?? "");} catch {return t("検索語は16個以内にしてください。");}
  });
  const scopes=createMemo(()=>availableScopes(filter(),!!selection() || !!invalid()));
  // The main process keeps one subscription per slot. Yield inline searches to the dialog.
  const active=()=>props.visible && (modal || !filter().query?.trim() || !props.searchOpen);
  const chatFilter=createMemo<ChatSearch|undefined>(previous=>{
    if (!active() || !scopes().includes("chats")) return;
    const {project,projects,from,until}=filter();
    const query=filter().query!.trim();
    // Paging meetings, images or projects must not restart the independent chat search.
    if (previous?.query===query && previous.project===project && previous.projects===projects &&
        previous.from===from && previous.until===until) return previous;
    return {surface:"sidebar",query,project,projects,from,until};
  });
  const chats=createChatResults(api,changes,chatFilter);
  const scope=createMemo(()=>currentScope(scopes(),preferred(),results(),!!chats.items()?.length));
  const retryPending=()=>scope()!=="chats" && retrying();
  const waiting=()=>scope()==="chats" ? chats.pending() : retrying() || !error() && (!results() ||
    scope()==="meetings" && !page.items.length && chats.pending());
  function count(item:Scope) {
    if (item==="chats") return chats.error() ? "!" : chats.pending() ? "…" : String(chats.items()?.length ?? 0)+(chats.more() ? "+" : "");
    const {offset,page}=pageFor(item,pageFilter(),results())!;
    return error() ? "!" : page ? String(offset+page.items.length)+(page.more ? "+" : "") : "…";
  }
  const paging=createMemo(()=>pageFor(scope(),pageFilter(),results()));
  let list:HTMLElement|undefined;
  let retryButton:HTMLButtonElement|undefined;
  createEffect(()=>[tab(),scope(),filter()],()=>{if (list) list.scrollTop=0;});
  const [collapsed,fold]=createSignal(new Set<GroupKey>());
  const sections=createMemo(()=>{
    const group=!modal && !searching();
    return meetingSections(results()?.items ?? [],group ? collapsed() : undefined);
  });
  const ids=createMemo(()=>sections().flatMap(section=>section.collapsed ? [] : section.items.map(item=>item.id)));
  // A meeting that leaves the page must not rejoin a bulk action when it returns.
  createEffect(ids,page=>{
    select(current=>{
      if (!current || !page.length) return undefined;
      const ids=current.ids.filter(id=>page.includes(id));
      const anchor=current.anchor && page.includes(current.anchor) ? current.anchor : undefined;
      return ids.length===current.ids.length && anchor===current.anchor ? current : {ids,anchor};
    });
  });
  function toggleSection(key:GroupKey) {
    const next=new Set(collapsed());
    if (!next.delete(key)) next.add(key);
    fold(next);
  }
  const marked=createMemo(()=>new Set(ids().filter(id=>selection()?.ids.includes(id))));
  function review(mode:Review["mode"],id?:string) {
    const rows=id && !marked().has(id) ? [id] : [...marked()];
    if (rows.length) props.review({mode,ids:rows,opener:modal ? input : undefined,done:()=>select(undefined)});
  }
  function actions(id:string) {review(filter().trash ? "restore" : "projects",id);}
  function pick(item:SearchHit,event:MouseEvent) {
    const next=selectItem(ids(),selection(),props.selected,item.id,event);
    if (next) select(next);
    else {
      const tab=item.matched && searchFields[item.matched].tab;
      props.open(item.id,item.shot,item.matched==="title" ? undefined : tab,
        item.matched==="transcript" ? item.matchText : undefined);
    }
  }
  let input!:HTMLInputElement;
  const focus=()=>input.focus();
  const rows=()=>Array.from(list?.querySelectorAll<HTMLButtonElement>("button.row:not(.quiet,.pinned-project):not(:disabled)") ?? []);
  function navigationButtons(chat:boolean) {
    const buttons=chat ? Array.from(list?.querySelectorAll<HTMLButtonElement>(".chat-results button.row") ?? []) : rows();
    if (retryButton?.isConnected) buttons.push(retryButton);
    return buttons;
  }
  let composing=false;
  const [submission,confirm]=createSignal<{filter:SearchFilter}>();
  const [opening,openFirst]=createSignal<SearchFilter>();
  const [tagError,tagFailed]=createSignal("");
  function cancel() {confirm(undefined);openFirst(undefined);}
  createEffect(()=>[active() && filter(),submission()] as const,([value,submitted])=>{
    tagFailed("");
    if (!value || composing) return;
    const tokens=qualifiers(value.query ?? "",value===submitted?.filter);
    if (!tokens.length && !submitted) return;
    const exact=exactTags(tokens);
    let active=true;
    const resolve=(tags:string[])=>{
      if (!active || composing) return;
      const patch=resolveQualifiers(value,tokens,props.projects,tags);
      if (patch) update(patch);
      else if (value===submitted?.filter) openFirst(value);
    };
    if (!exact.length) untrack(()=>resolve([]));
    else void api.searchTags({exact,trash:value.trash}).then(({items})=>resolve(items),reason=>{
      if (active) tagFailed(requestError(reason));
    });
    return ()=>{active=false;};
  });
  createEffect(()=>opening()===filter() && !waiting() && ((scope()==="chats" ? chats.error() : error()) ? "failed" : "ready"),done=>{
    if (!done) return;
    cancel();
    if (done==="ready" && document.activeElement===input) untrack(()=>rows()[0]?.click());
  });
  function keys(event:KeyboardEvent) {
    if (event.defaultPrevented || composing || event.isComposing || event.keyCode===229) return;
    const target=event.target as HTMLElement;
    if (!meetings()) return;
    if (target.closest(".search-scopes")) {
      if (event.key==="Escape") {event.preventDefault();focus();return;}
      if (event.key==="ArrowRight" || event.key==="ArrowLeft") {
        event.preventDefault();
        const buttons=Array.from(target.closest(".search-scopes")!.querySelectorAll("button"));
        const index=buttons.findIndex(button=>button.contains(target));
        const next=(index+(event.key==="ArrowRight" ? 1 : -1)+buttons.length)%buttons.length;
        choose(scopes()[next]);buttons[next]?.focus();return;
      }
    }
    if (target===input && !event.metaKey && !event.altKey && !event.shiftKey && !event.ctrlKey) {
      if (event.key==="Escape") cancel();
      if (event.key==="Enter" && !event.repeat) {event.preventDefault();confirm({filter:filter()});return;}
    }
    if (event.metaKey && !event.altKey && !event.ctrlKey && !event.shiftKey && !event.repeat &&
        /^[1-9]$/.test(event.key) && target.closest("#search, .search-scopes, #search-results, #meeting-results")) {
      event.preventDefault();cancel();
      rows()[Number(event.key)-1]?.click();
      return;
    }
    if (event.key==="Escape" && (selection() || target===retryButton || target.closest(".row"))) {
      event.preventDefault();select(undefined);focus();
    }
    if (event.metaKey && event.key.toLowerCase()==="a" && ids().length && target.closest(".meeting-row,.list-heading")) {
      event.preventDefault();select({ids:ids(),anchor:ids()[0]});
    }
    if (event.key!=="ArrowDown" && event.key!=="ArrowUp") return;
    const buttons=navigationButtons(scope()==="chats");
    const index=buttons.findIndex(button=>button===target);
    if (index<0 && target.id!=="search") return;
    const next=index+(event.key==="ArrowDown" ? 1 : -1);
    if (next< -1 || next>=buttons.length) return;
    event.preventDefault();
    if (next===-1) focus();
    else buttons[next]?.focus();
  }
  function update(patch:SearchFilter,clear=false) {
    cancel();select(undefined);
    const next={...clear ? {} : filter(),...patch,offset:0,projectOffset:0,imageOffset:0};
    const scope=preferred();
    if (clear || !next.query?.trim() || !scope || !availableScopes(next,false).includes(scope)) choose(undefined);
    setFilter(next);
  }
  function move(direction:number) {
    const current=paging();
    if (!current) return;
    const {key,offset,size}=current;
    cancel();select(undefined);choose(scope());
    setFilter({...pageFilter(),[key]:Math.max(0,offset+direction*size)});
  }
  let subscription:ReturnType<typeof subscribeLibraryPage>|undefined;
  function retryLibrary() {
    if (!subscription || retrying()) return;
    setRetrying(true);
    subscription.refresh();
  }
  createEffect(()=>[active() && meetings() && filter(),invalid()] as const,([value,problem])=>{
    fail("");setRetrying(false);
    if (!value) {
      const last=untrack(displayed);
      if (last) setFilter(last);
      ready(undefined);select(undefined);cancel();composing=false;return;
    }
    if (problem) {fail(problem);return;}
    const subscribe=(request:SearchFilter,fallback?:LibraryResults)=>{
      const display=(data:LibraryResults)=>{
        // One meeting can occupy multiple rows in the image results.
        patch(reconcile(data,row=>row.shot ?? row.id));
        ready({requested:value,displayed:request});
        fallback=undefined;
      };
      subscription=subscribeLibraryPage(api,changes,modal || value.query?.trim() ? "search" : "directory",request,data=>{
        const next=recoverPages(request,data);
        if (next!==request) {
          if (next.offset!==request.offset) select(undefined);
          subscription?.close();
          subscribe(next,data);
          return;
        }
        display(data);fail("");setRetrying(false);
      },reason=>{
        // The last delta already confirmed which pages emptied, even if the replacement read failed.
        if (fallback) display(fallback);
        fail(requestError(reason) || t("検索に失敗しました。"));setRetrying(false);
      });
    };
    const timer=setTimeout(()=>subscribe(value),value.query && !value.offset && !value.imageOffset && !value.projectOffset ? 180 : 0);
    return ()=>{clearTimeout(timer);subscription?.close();subscription=undefined;};
  });
  function content() {
    let lastChat:HTMLElement|undefined;
    let resumeAfter:HTMLElement|undefined;
    function nextChats(event:MouseEvent) {
      const action=chats.next();
      if (!action || document.activeElement!==event.currentTarget) return;
      const target=action==="more" ? rows().at(-1) : lastChat;
      if (!target?.isConnected) return focus();
      target.focus({preventScroll:true});
      if (action==="more") resumeAfter=target;
    }
    createEffect(()=>{
      const target=document.activeElement;
      if (scope()!=="chats") {
        const page=results();
        if (target && target===retryButton) return {target,index:0,library:true};
        if (!page || !(target instanceof HTMLElement) || !list?.contains(target) || !target.matches("button.row")) return;
        return {target,index:rows().findIndex(button=>button===target),library:true};
      }
      if (!chatFilter()) return;
      const pending=chats.pending();
      if (target && target===retryButton) return {target,index:-1};
      if (pending || !(target instanceof HTMLElement) || !list?.contains(target) || !target.matches(".chat-results .row")) return;
      // A new hit can push the last conversation onto the next page.
      const index=target.nextElementSibling?.matches(".quiet") ? -1 : navigationButtons(true).findIndex(button=>button===target);
      return {target,index};
    },previous=>{
      if (!previous || previous.target.isConnected || document.activeElement!==document.body) return;
      const buttons=navigationButtons(!previous.library);
      const next=buttons.at(previous.index) ?? buttons.at(-1);
      if (next) next.focus();
      else focus();
    });
    createEffect(chats.pending,pending=>{
      if (pending || !resumeAfter) return;
      const previous=resumeAfter;
      resumeAfter=undefined;
      // A slow page must not take focus back from a user who moved on.
      const next=previous.nextElementSibling;
      if (document.activeElement===previous && next instanceof HTMLElement && next.matches("button.row:not(.quiet)")) next.focus();
    });
    return <>
    <section class="filters">
      <Show when={!modal}>
      <SidebarTabs tab={tab()} choose={switchTab}/>
      <Show when={tab()==="meetings"}><div class="new-meeting"><button class="new" aria-keyshortcuts="Meta+N" aria-description={t("新しいミーティング (⌘N)")} onClick={()=>props.create()}>
        <SquarePen/>{t("新しいミーティング")}
      </button>
      <button class="quick-record" disabled={props.busy || !!props.job} aria-label={t("新しいミーティングで録音を始める")}
        aria-keyshortcuts="Meta+Shift+R" onClick={props.quick}><Zap/></button></div></Show>
      </Show>
      <Show when={modal || !props.searchOpen}>
      <div class="search-field"><Search/><input ref={input} id="search" type="search" aria-label={t("全文検索")} placeholder={t("すべてを検索")}
        aria-controls={resultsId} maxlength={256} spellcheck={false} autocomplete="off"
        aria-description={t("project:名前、tag:タグ、after:日付、before:日付 で絞り込み。⌘1〜9 で結果を開きます。")}
        value={filter().query ?? ""} onBlur={event=>{
          cancel();
          if (composing) {composing=false;event.currentTarget.value=filter().query ?? "";}
        }}
        onCompositionStart={()=>{cancel();composing=true;}}
        onCompositionEnd={event=>{composing=false;update({query:event.currentTarget.value});}}
        onInput={event=>{if (!event.isComposing && !composing) update({query:event.currentTarget.value});}}/>
        <SearchFilters api={api} changes={changes} filter={filter()} projects={props.projects} series={props.series} update={update} focus={focus}/>
      </div>
      <Show when={tagError()}><p role="alert">{tagError()}</p></Show>
      <FilterChips filter={filter()} projects={props.projects} update={update} focus={focus}/>
      <Show when={scopes().length>1}><div class="search-scopes" role="group" aria-label={t("検索対象")}>
        <For each={scopes()}>{item=><button data-scope={item} aria-controls={resultsId} aria-pressed={scope()===item ? "true" : "false"} onClick={()=>choose(item)}><bdi>{t(labels[item])}</bdi><span>{count(item)}</span></button>}</For>
      </div></Show>
      </Show>
    </section>
    <nav id={resultsId} ref={list} role={modal ? undefined : "tabpanel"}
      onFocusIn={event=>{
        if (event.target instanceof HTMLElement && event.target.matches(".chat-results .row:not(.quiet)")) lastChat=event.target;
      }}
      aria-label={modal ? t(labels[scope()]) : undefined} aria-labelledby={modal ? undefined : "sidebar-"+tab()} aria-busy={meetings() && waiting() ? "true" : "false"}>
      <Show when={!searching() && tab()==="chat"}>
        <AgentSidebar showAutomations={props.showAutomations} directory={props.directory} inbox={props.inbox} showInbox={props.showInbox} edit={props.editAgent} open={props.openAgent} selected={props.agent}/>
        <SidebarThreads active={props.active} api={api} changes={changes} workspace={props.workspace} threads={props.threads} openThread={props.openThread}/>
      </Show>
      <Show when={upcoming() && props.calendar!==undefined}><div class="sidebar-schedule">
        <Show when={props.calendar && props.source} fallback={<div class="agenda">
          <div class="agenda-heading">{t("今後の予定")}</div>
          <button class="quiet" onClick={()=>void props.agenda.settings()}>{t("カレンダー設定を開く")}</button>
        </div>}>{source=>
          <Upcoming compact api={api} agenda={props.agenda} source={source()} open={props.event} schedule={props.schedule}/>}
        </Show>
      </div></Show>
      <Show when={upcoming() || !searching() && tab()==="projects"}>
        <ProjectSidebar api={api} projects={props.projects} open={props.openProject} selected={props.selectedProject} pinnedOnly={tab()==="meetings"}/>
      </Show>
      <Show when={meetings()}>
      <Show when={paging()} fallback={<ChatResults results={chats} selected={props.active?.thread} open={props.openChat} more={nextChats}/>}>{paging=><>
        <Show when={invalid()}><p role="alert">{invalid()}</p></Show>
        <Show when={results()} fallback={!error() && <p class="notice" role="status">{t("検索中…")}</p>}>
          <Show when={paging().offset || paging().page?.more}><div class="paging">
            <button disabled={!paging().offset} onClick={()=>move(-1)}>{t("前へ")}</button>
            <Show when={paging().page?.items.length}>{length=><span>{paging().offset+1}–{paging().offset+length()}</span>}</Show>
            <button disabled={!paging().page?.more} onClick={()=>move(1)}>{t("次へ")}</button>
          </div></Show>
          <Show when={scope()==="meetings"}>
            <div class="list-heading">{t(searching() ? "検索結果" : "最近の項目")}
              <Show when={!selection() && ids().length}>
                <button class="icon" aria-label={t("会議を選択")} onClick={()=>select({ids:[]})}><ListChecks/></button>
              </Show>
            </div>
            <For each={sections()} keyed={section=>section.key}>{section=>
              <section class="meeting-section">
                <Show when={section().key!==null}><h3>
                  <button aria-expanded={section().collapsed ? "false":"true"} disabled={!!selection()} onClick={()=>toggleSection(section().key!)}>
                    {groupLabel(section().key!)}<ChevronDown aria-hidden="true"/>{section().collapsed && <span>{section().items.length}</span>}
                  </button>
                </h3></Show>
                <For each={section().collapsed ? [] : section().items} keyed={row=>row.id}>{(item,index)=>{
                  const shortcut=()=>modal && !selection() && index()<9 ? index()+1 : undefined;
                  const checked=()=>marked().has(item().id);
                  const phase=()=>props.job?.meeting===item().id ? props.job.phase : undefined;
                  return <div class="meeting-row" onContextMenu={event=>{event.preventDefault();actions(item().id);}}>
                    <button class="row" aria-keyshortcuts={shortcut() ? "Meta+"+shortcut() : undefined} aria-current={!selection() && props.selected===item().id ? "true" : "false"}
                      aria-pressed={selection() ? checked() ? "true" : "false" : undefined}
                      aria-description={item().title+"　"+meetingDate().format(item().created)} onClick={event=>pick(item(),event)}>
                      <Show when={selection()}>{checked() ? <CheckSquare/> : <Square/>}</Show>
                      <Show when={phase()==="recording"}><AudioLines class="red"/></Show>
                      <span class="meeting-label">
                        <span class="truncate">{highlight(item().title,item().matched==="title" ? item().matchText : undefined)}</span>
                        <Show when={item().matched} keyed>{field=><span class="match-preview">
                          <span>{t(searchFields[field].label)}</span>
                          <Show when={field!=="title" && item().excerpt}>{excerpt=><span class="truncate">{highlight(excerpt(),item().matchText)}</span>}</Show>
                        </span>}</Show>
                      </span>
                      <small class={phase()==="recording" ? "red" : ""}>{phase() ? t(phases[phase()!]) : section().key==="今日" || section().key==="昨日" ? clock(item().created) : shortDate().format(item().created)}</small>
                      <Show when={shortcut()}>{number=><kbd aria-hidden="true">⌘{number()}</kbd>}</Show>
                    </button>
                    <Show when={!selection()}>
                      <button class="icon meeting-more" aria-description={t("会議の操作")} aria-label={t("「{0}」の操作",item().title)} aria-haspopup="dialog"
                        onClick={()=>actions(item().id)}><Ellipsis/></button>
                    </Show>
                  </div>;
                }}</For>
              </section>}
            </For>
          </Show>
          <Show when={scope()==="images"}><div class="image-results">
            <For each={page.images?.items} keyed={row=>row.shot}>{item=>
              <button class="row" aria-current={props.shot===item().shot ? "true" : "false"} onClick={()=>props.open(item().id,item().shot)}>
                <span class="image-origin">{item().source==="ocr" ? <ScanText/> : <Image/>}{t(item().source==="ocr" ? "認識した文字" : "画像の説明")}
                  <time>{item().offsetMs==null ? date(item().captured) : elapsed(item().offsetMs!)}</time></span>
                <span class="image-excerpt">{highlight(item().excerpt,item().matchText)}</span><bdi class="truncate">{item().title}</bdi>
              </button>}
            </For>
          </div></Show>
          <Show when={scope()==="projects"}>
            <For each={page.projects?.items} keyed={row=>row.id}>{item=>
              <button class="row" aria-description={projectLabel(item().name)} aria-current={props.selectedProject===item().id ? "true" : "false"}
                onClick={()=>props.openProject(item().id)}>{highlight(projectLabel(item().name),item().matchText)}</button>
            }</For>
          </Show>
          <Show when={!error() && !paging().page?.items.length}><p class="notice" role="status">
            {t(!searching() ? "録音やメモを始めると、ここに会議が並びます。" :
              scope()==="images" ? "一致する画像はありません。" :
              scope()==="projects" ? "一致するプロジェクトはありません。" : "条件に合う会議がありません")}
          </p></Show>
        </Show>
      </>}</Show>
      </Show>
    </nav>
    <Show when={scope()==="chats" ? chats.error() : meetings() && !invalid() && error()}>{message=>
      <div class="error-banner" role="alert">
        <span>{(scope()==="chats" ? chats.items() : paging()?.page?.items)?.length ? t("前回の検索結果を表示しています。")+" " : ""}{message()}</span>
        <button ref={retryButton} aria-disabled={retryPending() ? "true" : undefined}
          onClick={event=>scope()==="chats" ? nextChats(event) : retryLibrary()}>
          {t(retryPending() ? "検索中…" : "再試行")}
        </button>
      </div>}
    </Show>
    <Show when={selection()}><SelectionBar page={ids()} ids={[...marked()]} trash={!!filter().trash} select={select} review={review}/></Show>
    </>;
  }
  if (modal) {
    let dialog!:HTMLDialogElement;
    createEffect(()=>props.visible,open=>{
      if (!open) return;
      dialog.showModal();input.focus();input.select();
      return ()=>dialog.close();
    });
    return <Show when={props.visible}><dialog class="search-dialog" ref={dialog} aria-label={t("全文検索")}
      onCancel={event=>{if (event.target===dialog) {event.preventDefault();props.closeSearch();}}}
      onClick={event=>{if (event.target===dialog) props.closeSearch();}}
      onKeyDown={event=>{
        keys(event);
        if (event.defaultPrevented || event.isComposing || composing || event.keyCode===229) return;
        if (event.key==="Escape" && event.target===input) {event.preventDefault();props.closeSearch();}
      }}>
      <div class="search-panel">
        {content()}
        <button class="icon search-close" aria-label={t("閉じる")} onClick={props.closeSearch}><X/></button>
      </div>
    </dialog></Show>;
  }
  return <Show when={props.visible}><aside onKeyDown={keys}>
    <SidebarDivider/>
    <div class="toolbar electrobun-webkit-app-region-drag"/>
    {content()}
    {props.dock()}
  </aside></Show>;
}
