import type { Database } from "bun:sqlite";
import type { Thinking } from "../contract/provider";
import type { InboxCounts, InboxPage, InboxQuery, InboxTask, Task } from "../contract/tasks";
import { readSchedule, type ScheduleRow } from "./schedule-row";
import { relatedTasks } from "./signal-tasks";
import { taskWaitFields } from "./task-wait-fields";
import { readSearchGrant } from "./worker-tools";
import type { WorkerQueue } from "./worker-queue";

const unread = "t.seen=0 AND t.status IN ('completed','failed','cancelled')";
const pageSize = 50;

type InboxRow = Task & {resultPosition:number|null;home:string|null;provider:string|null; model:string|null; thinking:Thinking|null; calendarNote:string|null; hasCalendarPage:number; hasIntakeLink:number; hasQueued:number};

function inboxTask({home,resultPosition,provider,model,thinking,hasQueued,...task}:InboxRow,queue:WorkerQueue):InboxTask {
  if (task.searchGrant!==null) {
    try { readSearchGrant(task.searchGrant); }
    catch { task.searchGrant=null; }
  }
  const item:InboxTask = {...task,thread:task.thread ?? home,seen:!!task.seen,waiting:!!task.waiting,hasCalendarPage:!!task.hasCalendarPage,hasIntakeLink:!!task.hasIntakeLink};
  if (hasQueued) item.queued=queue.list(task.agent,task.id);
  if (home && resultPosition) item.resultPosition=resultPosition;
  if (model!==null && provider!==null) {
    item.executionModel = model && provider ? {provider,model,thinking:thinking ?? undefined} : null;
  }
  return item;
}

export function inboxCounts(db: Database, workspace: string): InboxCounts {
  const rows = db.query<{agent:string; count:number}, [string]>(`SELECT agent,count(*) AS count FROM (
    SELECT t.agent FROM tasks t JOIN agents a ON a.id=t.agent WHERE a.workspace=?1 AND ${unread}
    UNION ALL SELECT item.agent FROM agent_items item JOIN agents a ON a.id=item.agent WHERE a.workspace=?1 AND item.status='open'
  ) GROUP BY agent`).all(workspace);
  return {total: rows.reduce((total, row) => total + row.count, 0), byAgent: Object.fromEntries(rows.map(row => [row.agent, row.count]))};
}

export function taskInbox(db: Database, workspace: string, {agent, before, task, filter = "all"}: InboxQuery, queue:WorkerQueue): Omit<InboxPage,"reminders"|"pendingRecordings"> {
  if (task!==undefined && (!agent || !task)) throw new Error("Invalid task target");
  const condition=filter==="unread" ? unread :
    filter==="active" ? "(t.status IN ('pending','running') OR EXISTS(SELECT 1 FROM worker_queue q WHERE q.task=t.id))" :
    filter==="resolved" ? "t.resolution IS NOT NULL" : filter==="all" ? "1" : null;
  if (!condition) throw new Error("Invalid inbox filter");
  const tasks = db.query<InboxRow, [string,string|null,string|null,string|null,number]>(`SELECT t.*,
      CASE WHEN t.status='pending' AND t.runMode='automatic' AND m.connection IS NULL THEN coalesce(live.provider,'') ELSE m.provider END AS provider,
      CASE WHEN t.status='pending' AND t.runMode='automatic' AND m.connection IS NULL THEN coalesce(live.model,'') ELSE m.model END AS model,
      CASE WHEN t.status='pending' AND t.runMode='automatic' AND m.connection IS NULL THEN live.thinking ELSE m.thinking END AS thinking,
      CASE WHEN t.thread IS NULL THEN result.thread END AS home, result.rowid AS resultPosition,
      EXISTS(SELECT 1 FROM worker_queue q WHERE q.task=t.id) AS hasQueued,
      c.note AS calendarNote, c.calendarPage IS NOT NULL AS hasCalendarPage,
      EXISTS(SELECT 1 FROM intake_items item WHERE item.task=t.id AND item.url IS NOT NULL) AS hasIntakeLink,
      ${taskWaitFields},
      substr(result.body,1,501) AS preview
    FROM tasks t JOIN agents a ON a.id=t.agent LEFT JOIN task_models m ON m.task=t.id
    LEFT JOIN agent_models live ON live.agent=t.agent AND live.kind='unattended'
    LEFT JOIN messages result ON result.rowid=CASE WHEN t.status='completed' THEN
      (SELECT rowid FROM messages WHERE task=t.id AND role='assistant' ORDER BY rowid DESC LIMIT 1) END
    LEFT JOIN calendar_signals c ON c.task=t.id
    WHERE a.workspace=?1 AND (?2 IS NULL OR t.agent=?2) AND (?3 IS NULL OR t.id=?3) AND ${condition}
      AND (?4 IS NULL OR (t.created,t.rowid)<(SELECT prev.created,prev.rowid FROM tasks prev
        JOIN agents owner ON owner.id=prev.agent WHERE owner.workspace=?1 AND prev.id=?4))
    ORDER BY t.created DESC,t.rowid DESC LIMIT ?5`).all(workspace,agent ?? null,task ?? null,before || null,pageSize+1);
  const schedules = agent && !before && !task ? db.query<ScheduleRow, [string,string]>(`SELECT s.* FROM schedules s
    JOIN agents a ON a.id=s.agent WHERE a.workspace=? AND s.agent=? ORDER BY s.rowid`).all(workspace, agent) : [];
  const page=tasks.slice(0,pageSize).map(row=>inboxTask(row,queue));
  const suggestions=page.filter(item=>item.status==="completed" && item.notice==="suggestion" && !item.resolution);
  const related=relatedTasks(db,workspace,agent,suggestions.map(item=>item.id));
  for (const item of suggestions) {
    if (related?.[item.id]) item.related=related[item.id];
  }
  return {
    tasks: page,
    next: tasks.length > pageSize ? tasks[pageSize - 1]!.id : undefined,
    schedules: schedules.map(readSchedule),
  };
}
