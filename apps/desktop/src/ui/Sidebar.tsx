import { translate } from "./language";
import { useRef, useState, useEffect, type RefObject } from "react";
import { CalendarDays, ListChecks, SquarePen, Zap } from "lucide-react";
import { AgentSidebar } from "./agents/AgentSidebar";
import { useAgenda } from "./calendar/AgendaProvider";
import type { Client, State } from "../contract/api";
import type { ChatHit } from "../contract/assistant";
import { ChatResults } from "./chat/ChatResults";
import { ChatSidebar } from "./chat/ChatSidebar";
import type { ThreadShelf } from "./chat/thread-shelf";
import type { Filter, SearchHit } from "../contract/library";
import { ImageResults, ProjectResults, SearchPaging } from "./search/SidebarResults";
import { SearchBox, openResultShortcut } from "./search/SearchBox";
import { SearchDialog, RecentProjects } from "./search/SearchDialog";
import { hasFilters } from "./search/search-qualifiers";
import { useSidebarSearch } from "./search/useSidebarSearch";
import type { SearchLocation } from "./search/sidebar-scopes";
import { searchFields } from "./search-fields";
import { MeetingResults } from "./MeetingResults";
import { meetingSections } from "./meetings/sections";
import { ProjectSidebar } from "./projects/ProjectSidebar";
import { Upcoming } from "./calendar/Upcoming";
import { selectItem, type Selection } from "./list-selection";
import { SelectionBar, type Review } from "./meetings/SelectionBar";
import { MeetingReview } from "./meetings/MeetingReview";
import { SettingsButton, SidebarTabs } from "./SidebarTabs";
import { SidebarDivider, restoreSidebarWidth } from "./SidebarDivider";
import type { AgentPlace, SidebarTab } from "./navigation";

type Props = {
  quickRecord?:()=>void;
  recordingControls:React.ReactNode;
  api: Client;
  tab: SidebarTab;
  switchTab: (tab:SidebarTab) => void;
  openSettings: () => void;
  changes:EventTarget;
  openChat:(hit:ChatHit)=>void;
  agentPlace?:AgentPlace;
  visitAgent:(place:AgentPlace)=>void;
  selectedChat?:string;
  selectedProject?: string;
  selectedImage?: string;
  openProject: (id: string) => void;
  session: RefObject<SearchLocation>;
  shelf?:ThreadShelf;
  state?: State;
  selected?: string;
  select: (id: string, tab?: string, query?:string, shot?: string) => void;
  create: () => void;
  openAISettings: () => void;
  notify: (message: string) => void;
};

export function Sidebar({visible,searchOpen,closeSearch,...props}:Props & {visible:boolean;searchOpen:boolean;closeSearch:()=>void}) {
  const directory=useRef<SearchLocation>({filter:{}});
  return <>
    {searchOpen && <LibraryBrowser {...props} dialogClose={closeSearch} tab="meetings"
      select={(...args)=>{closeSearch();props.select(...args);}}
      openChat={hit=>{closeSearch();props.openChat(hit);}}
      openProject={id=>{closeSearch();props.openProject(id);}}
      openAISettings={()=>{closeSearch();props.openAISettings();}}/>}
    {visible && <LibraryBrowser {...props} session={directory}/>}
    {!visible && props.recordingControls}
  </>;
}

function HomeSidebar({api,state,select,agentPlace,visitAgent}:Pick<Props,"api"|"state"|"select"|"agentPlace"|"visitAgent">) {
  const {settings}=useAgenda();
  return <div className="sidebar-home">
    {state?.calendarEnabled ? <Upcoming compact api={api} select={select}/> : <div className="agenda">
      <div className="agenda-heading"><CalendarDays/>{translate("今後の予定")}</div>
      <button className="quiet" onClick={settings}>{translate("カレンダー設定を開く")}</button>
    </div>}
    <AgentSidebar inbox={false} place={agentPlace} visit={visitAgent}/>
  </div>;
}

function LibraryBrowser({api, changes, state, tab, switchTab, openSettings, quickRecord, selected, selectedChat, selectedProject, selectedImage, openProject, session,
  shelf, openChat, agentPlace, visitAgent, select, create, openAISettings, notify, dialogClose, recordingControls}: Props & {dialogClose?:()=>void}) {
  const results = useRef<HTMLElement>(null);
  const search = useRef<HTMLInputElement>(null);
  const [selection,setSelection] = useState<Selection>();
  const [review,setReview] = useState<Review>();
  const lookup = useSidebarSearch(api, changes, state, !!selection, session, dialogClose ? "search" : "directory");
  const {filter, error, result, chats, scope, paging, move} = lookup;
  const showChats = scope === "chats";
  const resultLabel = {meetings: "ミーティング一覧", chats: "会話履歴", projects: "プロジェクト", images: "画像"} as const;
  const filters = hasFilters(filter);
  const searching = !!filter.query?.trim() || filters;
  const meetings = tab === "meetings";
  const [showAll,setShowAll]=useState(false);
  const recent=dialogClose && !searching && !filter.offset && !showAll;
  const items=recent ? result?.items.slice(0,6) : result?.items;
  const [collapsed,setCollapsed]=useState(()=>new Set<string>());
  function fold(label:string) {
    setCollapsed(previous=>{
      const next=new Set(previous);
      if (!next.delete(label)) next.add(label);
      return next;
    });
  }
  const sections=meetingSections(meetings && items ? items : [],dialogClose ? undefined : collapsed);
  const page=sections.flatMap(section=>section.collapsed ? [] : section.items.map(row=>row.id));
  const ids=page.filter(id=>selection?.ids.includes(id));
  useEffect(() => { results.current?.scrollTo(0, 0); }, [scope, filter, tab]);
  useEffect(() => { setSelection(undefined); }, [tab]);
  function update(patch:Filter, clear = false) {
    setShowAll(false);
    setSelection(undefined);
    lookup.update(patch, clear);
  }
  function toggle({id,matched,matchText,shot}:SearchHit, event: {metaKey:boolean; shiftKey:boolean}) {
    const next = selectItem(page, selection, selected, id, event);
    if (next) return setSelection(next);
    select(id,matched && searchFields[matched].tab,matched==="transcript" ? matchText : undefined,shot);
  }
  function actions(id:string) {
    setReview({ids:ids.includes(id) ? ids : [id], mode:filter.trash ? "restore" : "projects"});
  }
  const libraryResults = <>
    {scope === "meetings" && <>
      {!dialogClose && !selection && state && <ProjectSidebar api={api} projects={state.projects} selected={selectedProject} open={openProject} pinnedOnly/>}
      <div className="list-heading">{searching ? translate("検索結果") : translate("最近の項目")}
        {!selection && !!page.length &&
          <button className="icon" onClick={()=>setSelection({ids:[]})} aria-label={translate("会議を選択")}><ListChecks/></button>}
      </div>
      {state && items && <MeetingResults sections={sections} fold={fold} job={state.job} selection={selection && ids} selected={selected} toggle={toggle} actions={actions}/>}
      {recent && !selection && result && state && <>
        {result.items.length>6 && <button className="more-recent" onClick={()=>setShowAll(true)}>{translate("さらに読み込む")}</button>}
        <RecentProjects api={api} state={state} open={openProject}/>
      </>}
      {result && !result.items.length && <p className="notice">{filter.query || filters ? translate("条件に合う会議がありません") : translate("録音やメモを始めると、ここに会議が並びます。")}</p>}
    </>}
    {!showChats && !result && !error && filter.query && <p className="notice" role="status">{translate("検索中…")}</p>}
    {!recent && <SearchPaging paging={paging} move={direction => { setSelection(undefined); move(direction); }}/>}
  </>;
  const onKeyDown:React.KeyboardEventHandler<HTMLElement>=event=>{
    if (dialogClose && !review && !selection) openResultShortcut(event, results.current);
    if (review || !selection || event.nativeEvent.isComposing || event.key !== "Escape") return;
    event.preventDefault();
    setSelection(undefined);
    search.current?.focus();
  };
  const content=<>
    {meetings && error && !showChats && <p role="alert">{error}</p>}
    <nav ref={results} id={dialogClose ? "search-results" : "meeting-results"} role={dialogClose ? undefined : "tabpanel"} aria-labelledby={dialogClose ? undefined : `sidebar-${tab}`}
      aria-label={dialogClose ? translate(resultLabel[scope]) : undefined} aria-busy={showChats ? chats.pending : meetings && !result && !error}
      onKeyDown={event => {
        if (event.nativeEvent.isComposing || event.keyCode === 229) return;
        if (scope === "meetings" && page.length && event.metaKey && event.key.toLowerCase() === "a" &&
            (event.target as HTMLElement).closest(".meeting-row, .list-heading")) {
          event.preventDefault();
          setSelection({ids:page, anchor:page[0]});
          return;
        }
        const rows = [...event.currentTarget.querySelectorAll<HTMLButtonElement>("button.row:enabled, .meeting-section h3 button:enabled, .thread-section h3 button[aria-expanded], .thread-more:enabled")];
        const index = rows.indexOf(event.target as HTMLButtonElement);
        if (index < 0 || !["ArrowDown", "ArrowUp", "Escape"].includes(event.key)) return;
        event.preventDefault();
        if (event.key === "Escape" || (index === 0 && event.key === "ArrowUp")) search.current?.focus();
        else rows[index + (event.key === "ArrowDown" ? 1 : -1)]?.focus();
      }}>
      {meetings && !dialogClose && <div className="new-meeting">
        <button className="new" onClick={create} aria-description={translate("新しいミーティング (⌘N)")}>
          <SquarePen/>{translate("新しいミーティング")}<kbd>⌘N</kbd>
        </button>
        <button className="icon quick-record" onClick={quickRecord} disabled={!quickRecord} aria-label={translate("クイック録音")}
          aria-description={translate("新しいミーティングで録音を始める")}><Zap/></button>
      </div>}
      {tab==="home" && state && <HomeSidebar api={api} state={state} select={select} agentPlace={agentPlace} visitAgent={visitAgent}/>}
      {showChats && <ChatResults results={chats} open={openChat} selected={selectedChat}/>}
      {scope === "projects" && result?.projects && <ProjectResults items={result.projects.items} projects={state?.projects} selected={selectedProject} open={openProject}/>}
      {scope === "images" && result?.images && <ImageResults items={result.images.items} selected={selectedImage}
        open={hit => select(hit.id, "images", undefined, hit.shot)}/>}
      {meetings && libraryResults}
      {!searching && state && tab === "projects" && <ProjectSidebar api={api} projects={state.projects} selected={selectedProject} open={openProject}/>}
      {!searching && state && tab === "chat" && <ChatSidebar api={api} changes={changes} workspace={state.workspace}
        place={agentPlace} visit={visitAgent} shelf={shelf}/>}
    </nav>
    {meetings && selection && <SelectionBar page={page} ids={ids} trash={!!filter.trash} select={setSelection} review={setReview}/>}
    {state && review && <MeetingReview api={api} state={state} review={review} openAISettings={openAISettings}
      close={() => setReview(undefined)} done={message => {setReview(undefined); setSelection(undefined); notify(message);}}/>}
  </>;
  if (dialogClose) return <SearchDialog close={dialogClose} onKeyDown={onKeyDown}>
    <section className="filters">
      <SearchBox api={api} state={state} lookup={lookup} update={update} search={search} results={results}/>
    </section>
    {content}
  </SearchDialog>;
  return <aside ref={restoreSidebarWidth} onKeyDown={onKeyDown}>
    <SidebarDivider/>
    <div className="toolbar electrobun-webkit-app-region-drag"/>
    <SidebarTabs tab={tab} choose={switchTab}/>
    {content}
    {recordingControls}
    <footer className="sidebar-footer">
      <SettingsButton open={openSettings}/>
    </footer>
  </aside>;
}
