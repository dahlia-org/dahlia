import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import type { AgendaItem, CalendarGap, CalendarRequests, Occurrence } from "../../contract/calendar";
import type { CalendarProvider } from "../../contract/calendar-selection";
import type { RequestClient } from "../../contract/request";
import type { JoinPlan } from "../../contract/recording-preferences";
import { translate } from "../language";
import { requestSetting } from "../setting-route";
import { observeWorkspace } from "../workspace-changes";

type Recording = {plan?: JoinPlan; blocked: boolean};
type Props = Recording & Pick<Agenda,"openMeeting"|"openSchedule"> & {api: RequestClient<CalendarRequests>; changes:EventTarget; active: boolean; children: ReactNode};
type AgendaResult = {
  events?: AgendaItem[];
  gaps?: CalendarGap[];
  missing?: CalendarProvider[];
  error?: string;
};
type Agenda = AgendaResult & Recording & {
  reload: (refresh?: boolean) => void;
  refreshing: boolean;
  settings: () => void;
  openSchedule: ()=>void;
  openMeeting: (occurrence:Occurrence)=>void;
};
const AgendaContext = createContext<Agenda | null>(null);

export function AgendaProvider({api, changes, active, children, plan, blocked, openSchedule, openMeeting}: Props) {
  const [result, setResult] = useState<AgendaResult>({});
  const [refreshing, setRefreshing] = useState(false);
  const version = useRef(0);
  const reload = useCallback((refresh = false) => {
    const request = ++version.current;
    if (!active) return;
    if (refresh) setRefreshing(true);
    api.upcoming({refresh}).then(page => {
      if (request === version.current) setResult(page);
    }).catch(() => {
      if (request === version.current) setResult({error:translate("予定を取得できません。カレンダーの選択と接続を確認してください。")});
    }).finally(()=>{ if (request === version.current) setRefreshing(false); });
  }, [api, active]);

  useEffect(() => {
    setResult({});
    setRefreshing(false);
    if (!active) return;
    const load = () => reload();
    load();
    const timer = setInterval(load, 30_000);
    const stop = observeWorkspace(changes,change=>{
      if (change.kind==="recordings") load();
      if (change.kind==="calendar" || change.kind==="preferences") { setResult({}); load(); }
    });
    window.addEventListener("focus", load);
    return () => {
      version.current++;
      clearInterval(timer);
      stop();
      window.removeEventListener("focus", load);
    };
  }, [active, changes, reload]);

  const settings = () => { void requestSetting(changes,{page:"calendar"}); };
  return <AgendaContext.Provider value={{...result, reload, refreshing, settings, plan, blocked, openSchedule, openMeeting}}>{children}</AgendaContext.Provider>;
}

export function useAgenda() {
  const agenda = useContext(AgendaContext);
  if (!agenda) throw new Error("Missing AgendaProvider");
  return agenda;
}
