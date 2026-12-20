import { useEffect, useRef, useState } from "react";
import { Camera, PanelLeft, CalendarDays, AudioLines, AlignLeft, CircleDot, Square, NotebookPen } from "lucide-react";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../../../../packages/ui/src/components/ui/tabs";
import type { Client, MeetingPage, State } from "../contract/api";
import { Sidebar } from "./Sidebar";
import { Transcript } from "./Transcript";
import { Screenshots } from "./Screenshots";
import { date, elapsed, phases } from "./time";
import "./style.css";

function Timer({started}: {started:number}) {
  const [now,setNow] = useState(Date.now);
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, []);
  return <time>{elapsed(now-started)}</time>;
}

export function App({ api, changes }: { api: Client; changes: EventTarget }) {
  const [sidebar,setSidebar] = useState(() => window.innerWidth > 650);
  const [notice,setNotice] = useState("");
  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(""),2600);
    return () => clearTimeout(timer);
  },[notice]);
  const [state, setState] = useState<State>();
  const [error, setError] = useState("");
  const [shooting, setShooting] = useState(false);
  const [shotError, setShotError] = useState<{id: string; text: string}>();
  const selection = useRef<string | undefined>(undefined);
  const revision = useRef(0);
  const [fields, setFields] = useState<MeetingPage>();
  const [saveError, setSaveError] = useState("");
  const pending = useRef<MeetingPage | undefined>(undefined);
  const writing = useRef<Promise<boolean> | undefined>(undefined);
  const navigating = useRef(false);
  const [switching,setSwitching] = useState(false);
  const journal = "pending-edit:" + state?.workspace;

  // Serialize writes, retaining only the most recent input while a save is in flight.
  function flush(): Promise<boolean> {
    if (writing.current) return writing.current;
    if (!pending.current) return Promise.resolve(true);
    writing.current = (async () => {
      while (pending.current) {
        const edit = pending.current;
        try {
          await api.edit(edit);
          if (draft) void refresh();
          else setState(previous => {
            if (!previous || previous.meeting?.id !== edit.id) return previous;
            const title = edit.title.trim() || "新しいミーティング";
            if (previous.meeting.title === title) return previous;
            return { ...previous, meeting: {...previous.meeting, title},
              list: previous.list.map(item => item.id === edit.id ? {...item, title} : item) };
          });
        } catch (e) {
          setSaveError("保存できませんでした。 " + String(e));
          return false;
        }
        if (pending.current === edit) {
          pending.current = undefined;
          localStorage.removeItem(journal);
        }
      }
      setSaveError("");
      return true;
    })().finally(() => { writing.current = undefined; });
    return writing.current;
  }

  function edit(next: MeetingPage, composing: boolean) {
    setFields(next);
    if (composing) return;
    pending.current = next;
    try {
      localStorage.setItem(journal, JSON.stringify(next));
    } catch {
      localStorage.removeItem(journal);
      setSaveError("一時保存できません。保存が完了するまで閉じないでください。");
    }
    void flush();
  }

  async function refresh() {
    const id = selection.current;
    const version = ++revision.current;
    try {
      const next = await api.state({id});
      if (version === revision.current) {
        selection.current = next.meeting?.id;
        setState(next);
      }
    } catch (e) { setError(String(e)); }
  }
  useEffect(() => {
    const update = () => void refresh();
    changes.addEventListener("changed", update);
    window.addEventListener("focus", update);
    update();
    return () => {
      changes.removeEventListener("changed", update);
      window.removeEventListener("focus", update);
    };
  }, [api, changes]);

  async function navigate(id?: string) {
    if (navigating.current) return;
    navigating.current = true;
    setSwitching(true);
    setError("");
    try {
      if (!await flush()) return;
      // Keep the current controls live until selection commits, even if saving fails.
      const before = revision.current;
      const next = id ? await api.state({id}) : await api.draft({});
      const changedDuringSelection = before !== revision.current;
      revision.current++;
      selection.current = next.meeting?.id;
      setFields(undefined);
      setState(next);
      if (changedDuringSelection) void refresh();
      if (window.innerWidth <= 650) setSidebar(false);
    } catch (e) { setError(String(e)); }
    finally { navigating.current = false; setSwitching(false); }
  }

  async function act(request: Promise<void>) {
    setError("");
    try { await request; await refresh(); }
    catch (e) { setError(String(e)); }
  }

  async function capture(id: string) {
    setShooting(true);
    setShotError(undefined);
    setNotice("");
    try {
      await api.capture({id});
      setNotice("「" + title + "」に保存しました");
      await refresh();
    }
    catch (e) { setShotError({id, text: String(e)}); }
    finally { setShooting(false); }
  }

  const meeting = state?.meeting;
  const job = state?.job;
  const current = job && job.meeting === meeting?.id;
  const draft = meeting && !state.list.some(item => item.id === meeting.id);
  const values = fields ?? meeting;
  const title = values?.title.trim() || "新しいミーティング";

  const controls = <>
    {job?.phase === "transcribing" && <button onClick={() => act(api.cancel({recording:job.recording}))}>
      文字起こしを中止</button>}
    {job?.phase === "recording" && <button id="action" className="record stop"
      onClick={() => act(api.stop({recording:job.recording}))}>
      <Square fill="currentColor"/><Timer started={job.started!}/>停止</button>}
  </>;

  return <div className="shell">
    <button className="icon sidebar-toggle electrobun-webkit-app-region-no-drag" aria-expanded={sidebar}
      aria-label={sidebar ? "サイドバーを閉じる" : "サイドバーを開く"} onClick={() => setSidebar(!sidebar)}>
      <PanelLeft/>
    </button>
    {sidebar && <Sidebar state={state} select={navigate} create={() => navigate()}/>}
    <main>
      <div className="toolbar electrobun-webkit-app-region-drag">
        <CalendarDays/>ミーティング
        {meeting && <><span>/</span><b className="truncate">{title}</b></>}
      </div>
      {job && !current && <div className="active-job">
        <button className="return" onClick={() => navigate(job.meeting)}>
          <AudioLines/><span className="truncate">{state?.list.find(item => item.id === job.meeting)?.title}</span>
          {phases[job.phase]}の会議へ
        </button>
        {controls}
      </div>}
      {error && <p role="alert">{error}</p>}
      {saveError && <p role="alert">{saveError}<button onClick={() => void flush()}>再試行</button></p>}
      {!meeting || !values ? <div className="empty"><CalendarDays/><b>{state ? "ミーティングを作成" : "読み込み中…"}</b>
        {state && <button onClick={() => navigate()}>新しいミーティングを開く</button>}
      </div> : <div className="panel" key={meeting.id}>
        <header>
          <div className="title">
            <input readOnly={switching} className="meeting-title" aria-label="ミーティング名" placeholder="新しいミーティング"
              value={values.title} maxLength={120} autoFocus={!!draft}
              onChange={e => edit({...values, title:e.target.value}, (e.nativeEvent as InputEvent).isComposing)}
              onCompositionEnd={e => edit({...values,title:e.currentTarget.value},false)}
              onKeyDown={e => { if (e.key === "Enter" && !e.nativeEvent.isComposing) e.currentTarget.blur(); }}/>
            <div className="meta"><CalendarDays/>{date(meeting.created)}　·　録音 {state.recordings.length} 件</div>
          </div>
          <div className="actions">
            <button id="capture" className="icon" aria-label="スクリーンショットを撮る" title="この会議にスクリーンショットを保存"
              disabled={shooting} onClick={() => capture(meeting.id)}><Camera/></button>
            {!job && <button id="action" className="record" onClick={() => act(api.record({id:meeting.id}))}>
              <CircleDot/>録音を開始</button>}
            {current && controls}
          </div>
        </header>
        {state.error && <p role="alert">{state.error}</p>}
        {shotError?.id === meeting.id && <p role="alert">{shotError.text}</p>}
        <Tabs defaultValue="text" className="tabs">
          <TabsList aria-label="会議の記録">
            <TabsTrigger value="text"><AlignLeft/>文字起こし</TabsTrigger>
            <TabsTrigger value="note"><NotebookPen/>メモ</TabsTrigger>
            <TabsTrigger value="images"><Camera/>スクリーンショット<small>{state.shots.length}</small></TabsTrigger>
          </TabsList>
          <TabsContent value="text">
            <Transcript key={state.recordings.length} api={api} id={meeting.id} recordings={state.recordings}
              job={job} retry={recording => act(api.transcribe({id:meeting.id,recording}))}/>
          </TabsContent>
          <TabsContent value="note">
            <textarea readOnly={switching} className="note" aria-label="メモ" placeholder="メモを入力…" value={values.note}
              onChange={e => edit({...values, note:e.target.value}, (e.nativeEvent as InputEvent).isComposing)}
              onCompositionEnd={e => edit({...values,note:e.currentTarget.value},false)}/>
          </TabsContent>
          <TabsContent value="images"><Screenshots api={api} id={meeting.id} shots={state.shots} recordings={state.recordings}/></TabsContent>
        </Tabs>
        {current && <footer role="status">{job.phase === "recording" && <i/>}
          {phases[job.phase]}{job.phase === "recording" && "　マイクと Mac の音声"}</footer>}
      </div>}
    </main>
    {notice && <div className="toast" role="status">{notice}</div>}
  </div>;
}
