import { language, translate } from "../language";
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { categories, matchesSetupGuide, matchingCategories, rememberCategory, savedCategory, type Category } from "./categories";
import { Compass, Search, X } from "lucide-react";
import { SettingsDetails, SettingsNavigation } from "./SettingsNavigation";
import { settingPages } from "../../contract/setting-navigation";

type Props = {
  workspace:string;
  initial: {page:Category; focus?:string};
  pages?: Record<Category, ReactNode>;
  close: () => void;
  save: () => void;
  pending: string;
  launchBusy: boolean;
  error: string;
  resolve?: (keepEdits:boolean)=>void;
  guide?: () => void;
  resume: boolean;
  dirty: boolean;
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

export function SettingsDialog({workspace, initial, pages, close, save, pending, launchBusy, error, resolve, guide, resume, dirty}: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const backdrop=useRef(false);
  const [discard,confirmDiscard]=useState(false);
  const search = useRef<HTMLInputElement>(null);
  const navigation = useRef<HTMLElement>(null);
  const activePage = useRef<HTMLElement>(null);
  const revealed = useRef<Props["initial"]>(undefined);
  const validation = useRef<HTMLFormElement>(null);
  const [query, setQuery] = useState("");
  const [selected, select] = useState<Category>(initial.page);
  const matches = matchingCategories(query);
  const active = matches.find(item => item.id === selected) ?? matches[0];
  const autoSave = active?.id==="providers";
  const showGuide = matchesSetupGuide(query);
  const guideTitle = translate(resume ? "初期設定を再開" : "初期設定ガイド");
  const saveFirst = translate("変更を保存してからガイドを開いてください。");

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
    revealed.current = initial;
    const page = activePage.current;
    const target = page?.querySelector<HTMLElement>(`[data-setting="${CSS.escape(initial.focus)}"]`);
    if (!target) { page?.focus(); return; }
    const input = target.querySelector<HTMLElement>('button[aria-pressed="true"]:enabled') ??
      target.querySelector<HTMLElement>("input:enabled,select:enabled,textarea:enabled,button:enabled");
    (target.hasAttribute("tabindex") ? target : input ?? page)?.focus({preventScroll:true});
    target.scrollIntoView({block:"center"});
    target.classList.add("setting-target");
    const timer = setTimeout(()=>target.classList.remove("setting-target"),3000);
    return ()=>{clearTimeout(timer);target.classList.remove("setting-target");};
  },[initial,ready,active]);
  useLayoutEffect(() => {
    validation.current?.reportValidity();
    validation.current = null;
  }, [active]);

  function submit(form: HTMLFormElement) {
    if (autoSave || pending || !pages || resolve) return;
    const invalid = form.querySelector("input:invalid, textarea:invalid, select:invalid");
    if (!invalid) return save();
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

  return <dialog className="settings settings-dialog" aria-label={translate("設定")} ref={dialog}
    onPointerDown={event=>{backdrop.current=event.button===0 && outside(event.currentTarget,event);}}
    onClick={event=>{
      const dismiss=backdrop.current && outside(event.currentTarget,event);
      backdrop.current=false;
      if (!dismiss || pending) return;
      if (dirty || resolve) confirmDiscard(true);
      else close();
    }}
    onCancel={event=>{if (launchBusy && event.target===event.currentTarget) event.preventDefault();}}
    onClose={event => { if (event.target === event.currentTarget) close(); }}
    onKeyDown={event => {
      if (event.nativeEvent.isComposing || (event.target as HTMLElement).closest("dialog") !== dialog.current) return;
      if (event.key==="Escape" && discard) {
        event.preventDefault();
        confirmDiscard(false);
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
      <button type="button" aria-description={translate("閉じる")} disabled={launchBusy} onClick={close}><X aria-hidden/><span className="sr-only">{translate("閉じる")}</span></button>
    </div>
    {pages && <div className="settings-pages">
      <SettingsNavigation navigation={navigation} search={search} matches={matches} active={active?.id} select={choose}
        guideTitle={showGuide ? guideTitle : undefined} guide={pending ? undefined : guide}
        guideHint={guide ? undefined : saveFirst}/>
      <form id="preferences" noValidate onSubmit={event => { event.preventDefault(); submit(event.currentTarget); }}>
        {!active && (showGuide ? <div className="guide-result">
          <Compass/><h2>{guideTitle}</h2>
          <p>{guide ? translate("録音と言語、アクセス権、AI、カレンダーの設定を順に確認できます。") : saveFirst}</p>
          <button type="button" disabled={!guide || !!pending} onClick={guide}>{guideTitle}</button>
        </div> : <p role="status">{translate("該当する設定がありません。")}</p>)}
        <SettingsDetails active={active?.id} select={id=>{setQuery("");choose(id);}}/>
        {categories.map(({id}) => <section key={id} data-category={id} aria-label={settingPages[id][language()]} tabIndex={-1}
          ref={id === active?.id ? activePage : null} hidden={id !== active?.id}>
          {(id === active?.id || !["recording","permissions","meetingLinks","subtitles","memory","search","storage","backup","diagnostics","files","plugins"].includes(id)) && pages[id]}
        </section>)}
      </form>
    </div>}
    {(!autoSave || pending || error || discard || resolve) && <div className="settings-actions">
      {pending && <p role="status">{pending}</p>}
      {error && <p role="alert">{error}</p>}
      {discard ? <div className="setting-conflict" role="alert">
        <span>{translate("変更を破棄しますか？")}</span>
        <button type="button" autoFocus onClick={()=>confirmDiscard(false)}>{translate("編集を続ける")}</button>
        <button type="button" disabled={!!pending} onClick={close}>{translate("変更を破棄")}</button>
      </div> : resolve ? <SettingConflict resolve={resolve}/> : !autoSave && <button type="submit" form="preferences" disabled={!pages || !!pending}>{translate("設定を保存")}</button>}
    </div>}
  </dialog>;
}
