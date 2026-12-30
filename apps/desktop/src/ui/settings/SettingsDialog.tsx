import { language, translate } from "../language";
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { categories, matchesSetupGuide, matchingCategories, rememberCategory, savedCategory, type Category } from "./categories";
import { Compass, Search, X } from "lucide-react";
import { SettingsNavigation } from "./SettingsNavigation";
import { MeetingProcessingFlow } from "./MeetingProcessingFlow";
import { isProcessingPage } from "./meeting-processing";
import { settingPages } from "../../contract/setting-navigation";
import type { Autosaver } from "./useAutosave";

export type Saving = Pick<Autosaver,"leave"|"stay"|"abandon"|"flush"|"blocked"|"notice">;

type Props = {
  workspace:string;
  initial: {page:Category; focus?:string};
  pages?: Record<Category, ReactNode>;
  close: () => void;
  pending: string;
  status: string;
  operationBusy: boolean;
  error: string;
  resolve?: (keepEdits:boolean)=>void;
  saving: Saving;
  guide: () => void;
  resume: boolean;
};

export function SettingConflict({resolve}: {resolve: (keepEdits:boolean)=>void}) {
  return <div className="setting-conflict" role="alert">
    <span>{translate("編集中の項目が別の画面で変更されました。")}</span>
    <button type="button" onClick={()=>resolve(false)}>{translate("保存済みの値を使う")}</button>
    <button type="button" onClick={()=>resolve(true)}>{translate("編集中の値を残す")}</button>
  </div>;
}

function outside(panel:HTMLDialogElement, event:React.MouseEvent) {
  const rect=panel.getBoundingClientRect();
  return event.target===panel && (event.clientX<rect.left || event.clientX>=rect.right || event.clientY<rect.top || event.clientY>=rect.bottom);
}

export function SettingsDialog({workspace, initial, pages, close, pending, status, operationBusy, error, resolve, saving, guide, resume}: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const form = useRef<HTMLFormElement>(null);
  const backdrop=useRef(false);
  const search = useRef<HTMLInputElement>(null);
  const navigation = useRef<HTMLElement>(null);
  const activePage = useRef<HTMLElement>(null);
  const [accountReady,setAccountReady]=useState(0);
  const revealed = useRef<Props["initial"]>(undefined);
  const validation = useRef<HTMLFormElement>(null);
  const flowFocus = useRef(false);
  const [query, setQuery] = useState("");
  const [selected, select] = useState<Category>(initial.page);
  const matches = matchingCategories(query);
  const active = matches.find(item => item.id === selected) ?? matches[0];
  const [visitedAccounts,setVisitedAccounts]=useState(false);
  useEffect(()=>{if (active?.id==="providers") setVisitedAccounts(true);},[active?.id]);
  const showGuide = matchesSetupGuide(query);
  const guideTitle = translate(resume ? "初期設定を再開" : "初期設定ガイド");

  useLayoutEffect(() => { dialog.current?.showModal(); }, []);
  useLayoutEffect(()=>{
    setQuery("");
    select(initial.page === "general" && !initial.focus ? savedCategory(workspace) : initial.page);
  },[initial,workspace]);
  function choose(page:Category) {
    rememberCategory(workspace,page);
    select(page);
  }
  const loaded = !!pages;
  const ready = loaded && !pending;
  useLayoutEffect(() => {
    navigation.current?.querySelector('[aria-current="page"]')?.scrollIntoView({block:"nearest", inline:"nearest"});
  }, [loaded, active, query, initial]);
  useEffect(()=>{
    if (!initial.focus || !ready || active?.id!==initial.page || revealed.current===initial) return;
    const page = activePage.current;
    if (!page) return;
    const selector = `[data-setting="${CSS.escape(initial.focus)}"]:not([aria-busy=true])`;
    const target = page.querySelector<HTMLElement>(selector);
    if (!target && initial.page==="providers") {
      page.focus();
      const observer = new MutationObserver(() => {
        if (!page.querySelector(selector)) return;
        observer.disconnect();
        setAccountReady(n=>n+1);
      });
      observer.observe(page,{childList:true,subtree:true,attributeFilter:["aria-busy"]});
      return ()=>observer.disconnect();
    }
    revealed.current = initial;
    if (!target) { page.focus(); return; }
    const input = target.querySelector<HTMLElement>('button[aria-pressed="true"]:enabled,input[type=radio]:enabled:checked') ??
      target.querySelector<HTMLElement>("input:enabled,select:enabled,textarea:enabled,button:enabled");
    const control = target.hasAttribute("tabindex") ? target : input ?? page;
    control?.focus({preventScroll:true});
    const anchor = control?.matches("input[type=radio]") && target.offsetHeight > page.clientHeight ? control : target;
    anchor.scrollIntoView({block:"center"});
    target.classList.add("setting-target");
    const timer = setTimeout(()=>target.classList.remove("setting-target"),3000);
    return ()=>{clearTimeout(timer);target.classList.remove("setting-target");};
  },[initial,ready,active,accountReady]);
  useLayoutEffect(() => {
    validation.current?.reportValidity();
    validation.current = null;
  }, [active]);

  function reveal(form: HTMLFormElement | null) {
    const invalid = form?.querySelector("input:invalid, textarea:invalid, select:invalid");
    if (!form || !invalid) return;
    const target = invalid.closest<HTMLElement>("[data-category]")?.dataset.category;
    const page = categories.find(item => item.id === target);
    if (!page || page === active) {
      form.reportValidity();
      return;
    }
    validation.current = form;
    setQuery("");
    select(page.id);
  }
  function stay() {
    saving.stay();
    reveal(form.current);
  }
  const leave = () => { if (!operationBusy) saving.leave(close); };

  return <dialog closedby={operationBusy ? "none" : undefined} className="settings settings-dialog" aria-label={translate("設定")} ref={dialog}
    onPointerDown={event=>{backdrop.current=event.button===0 && outside(event.currentTarget,event);}}
    onClick={event=>{
      const dismiss=backdrop.current && outside(event.currentTarget,event);
      backdrop.current=false;
      if (dismiss && !pending) leave();
    }}
    onCancel={event=>{
      if (event.target!==event.currentTarget) return;
      event.preventDefault();
      leave();
    }}
    onClose={event => { if (event.target === event.currentTarget) close(); }}
    onKeyDown={event => {
      if (event.nativeEvent.isComposing || (event.target as HTMLElement).closest("dialog") !== dialog.current) return;
      if (event.key==="Escape" && saving.blocked) {
        event.preventDefault();
        stay();
      } else if (event.metaKey && event.key.toLowerCase() === "f") {
        event.preventDefault();
        search.current?.focus();
        search.current?.select();
      } else if (event.key === "Escape" && query) {
        event.preventDefault();
        setQuery("");
        if (active) select(active.id);
        search.current?.focus();
      }
    }}>
    <div className="session">
      <div className="settings-search"><Search aria-hidden="true"/>
      <input type="search" ref={search} placeholder={translate("設定を検索")} aria-label={translate("設定を検索")} value={query}
        aria-keyshortcuts="Meta+f"
        onChange={event => {
          if (active) select(active.id);
          setQuery(event.target.value);
        }}
        onKeyDown={event => {
          if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return;
          if (event.key === "ArrowDown" && !event.metaKey && !event.altKey && !event.ctrlKey && !event.shiftKey) {
            const current = navigation.current?.querySelector<HTMLButtonElement>('button[aria-current="page"]:enabled');
            if (current) { event.preventDefault(); current.focus(); }
            return;
          }
          if (event.key !== "Enter") return;
          event.preventDefault();
          if (active) activePage.current?.focus();
          else if (showGuide && ready) guide?.();
        }}/>
      {!query && <kbd aria-hidden="true">⌘F</kbd>}</div>
      <h2><span>{translate("設定")}　/　</span>{active ? settingPages[active.id][language()] : showGuide ? guideTitle : translate("検索")}</h2>
      <button type="button" aria-description={translate("閉じる")} disabled={operationBusy} onClick={leave}><X aria-hidden/><span className="sr-only">{translate("閉じる")}</span></button>
    </div>
    {pages && <div className="settings-pages">
      <SettingsNavigation navigation={navigation} search={search} matches={matches} active={active?.id} select={choose}
        guideTitle={showGuide ? guideTitle : undefined} guide={pending ? undefined : guide}/>
      <form id="preferences" ref={form} noValidate onSubmit={event => {
        event.preventDefault();
        saving.flush();
        reveal(event.currentTarget);
      }}>
        {!active && (showGuide ? <div className="guide-result">
          <Compass/><h2>{guideTitle}</h2>
          <p>{translate("録音と言語、アクセス権、AI、カレンダーの設定を順に確認できます。")}</p>
          <button type="button" disabled={!!pending} onClick={guide}>{guideTitle}</button>
        </div> : <p role="status">{translate("該当する設定がありません。")}</p>)}
        {categories.map(({id}) => <section key={id} data-category={id} aria-label={settingPages[id][language()]} tabIndex={-1}
          ref={id === active?.id ? activePage : null} hidden={id !== active?.id}>
          {id === active?.id && isProcessingPage(id) && <MeetingProcessingFlow active={id} focus={flowFocus} select={page=>{
            flowFocus.current = page !== id;
            setQuery("");
            choose(page);
          }}/>}
          {(id === active?.id || id==="providers" && visitedAccounts || !["generation","recording","permissions","meetingLinks","subtitles","search","storage","backup","diagnostics","chat","plugins","providers","connections"].includes(id)) && pages[id]}
        </section>)}
      </form>
    </div>}
    {(status || error || saving.notice || saving.blocked || resolve) && <div className="settings-actions">
      {status && <p role="status">{status}</p>}
      {error && <p role="alert">{error}</p>}
      {saving.notice && <p role="alert">{saving.notice}</p>}
      {saving.blocked ? <div className="setting-conflict" role="alert">
        <span>{translate("変更を破棄しますか？")}</span>
        <button type="button" autoFocus onClick={stay}>{translate("編集を続ける")}</button>
        <button type="button" disabled={!!pending} onClick={saving.abandon}>{translate("変更を破棄")}</button>
      </div> : resolve && <SettingConflict resolve={resolve}/>}
    </div>}
  </dialog>;
}
