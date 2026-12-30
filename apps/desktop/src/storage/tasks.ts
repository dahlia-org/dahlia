import type { Destination } from "./agent-turns";
import type { InputId } from "../contract/ids";
import { requireManualModel } from "../contract/agent-model";
import type { Database } from "bun:sqlite";
import type { DisplayLanguage } from "../contract/appearance";
import { TaskModels } from "./task-models";
import { RecordingDeliveries } from "./recording-deliveries";
import { agentEvents, expireAgentEvents, recordAgentEvent } from "./agent-events";
import type { EventQuery } from "../contract/agent-events";
import type { ModelChoice } from "../contract/provider";
import type { PreferenceStore } from "./preferences";
import { isMeetingSignal } from "../contract/tasks";
import type { InboxFilter, Schedule, Task, TaskMode, TaskNotice, TaskReply, TaskRequests } from "../contract/tasks";
import { enqueueScheduledTask, insertSchedule, replaceSchedule } from "./schedules";
import { readSchedule, type ScheduleRow } from "./schedule-row";
import { dispatchTimers, resumeSchedule } from "./schedule-clock";
import { MeetingPreparations } from "./meeting-preparations";
import { CalendarSignals } from "./calendar-signals";
import { IntakeStore } from "./intake";
import { ReviewMeetings } from "./review-meetings";
import { Supervision } from "./supervision";
import { WorkerQueue } from "./worker-queue";
import { WorkerDeliveries } from "./worker-deliveries";
import { Reminders } from "./reminders";
import { InboxItems } from "./inbox-items";
import { enqueueAutomation, InboxSignals } from "./inbox-signals";
import { weeklyReview } from "./weekly-review";
import type { AssistantStore } from "./assistant";
import { inboxCounts, taskInbox } from "./task-inbox";
import { moveWorker, resolveTask } from "./worker-threads";
import { newSearchGrant } from "./worker-tools";
import { replyToTask, requireTaskThread, taskHistory, validatePrompt } from "./task-replies";
import { PersonalSchedules } from "./personal-schedules";

export class TaskStore {
  readonly personal:PersonalSchedules;
  private nextEventCleanup=0;
  readonly preparations: MeetingPreparations;
  readonly calendarSignals:CalendarSignals;
  readonly intake:IntakeStore;
  readonly reviews: ReviewMeetings;
  readonly supervision: Supervision;
  readonly followUps:WorkerQueue;
  readonly deliveries:WorkerDeliveries;
  readonly reminders: Reminders;
  readonly items: InboxItems;
  readonly signals: InboxSignals;

  readonly models:TaskModels;
  readonly recordings:RecordingDeliveries;

  constructor(private db:Database, private workspace:string, private assistant:AssistantStore, preferences:PreferenceStore) {
    this.models = new TaskModels(db,workspace,preferences);
    this.recordings = new RecordingDeliveries(db,workspace,this.models);
    this.preparations = new MeetingPreparations(db, workspace, this.models);
    this.calendarSignals = new CalendarSignals(db,workspace,this.models);
    this.intake = new IntakeStore(db,workspace,assistant,this.models);
    this.reviews = new ReviewMeetings(db, workspace);
    this.supervision = new Supervision(db, workspace);
    this.personal = new PersonalSchedules(db,workspace);
    this.reminders = new Reminders(db, workspace);
    this.items = new InboxItems(db,workspace);
    this.signals = new InboxSignals(db,workspace,this.reminders);
    this.followUps = new WorkerQueue(db,workspace,this.models,this.signals,assistant);
    this.deliveries = new WorkerDeliveries(db,workspace);
    db.run<[string]>(`UPDATE tasks SET status='failed',error='実行中に終了しました。' WHERE status='running'
      AND agent IN (SELECT id FROM agents WHERE workspace=?)`,[workspace]);
  }

  events(input:EventQuery) {
    return agentEvents(this.db,this.workspace,input);
  }

  inbox(agent?: string, filter?: InboxFilter, before?: string, task?:string) {
    if (agent !== undefined) this.assistant.agent(agent);
    const page=taskInbox(this.db,this.workspace,{agent,filter,before,task},this.followUps);
    const destination=this.models.manual();
    for (const item of page.tasks) {
      if (item.status!=="failed" && item.status!=="cancelled") continue;
      if (item.runMode==="manual") {
        item.retryDestination=destination;
        continue;
      }
      item.retryDestination=this.models.automaticRetry(item.agent);
    }
    return {...page,pendingRecordings:this.recordings.pending(agent),reminders:agent && !before && !task ? this.reminders.list(agent) : []};
  }

  counts() { return inboxCounts(this.db, this.workspace); }

  moveWorker(input: TaskRequests["moveWorker"]["params"]) { this.db.transaction(()=>moveWorker(this.db,this.workspace,input))(); }

  resolveTask(input:TaskRequests["resolveTask"]["params"]) { resolveTask(this.db,this.workspace,input); }

  history(task: Task) { return taskHistory(this.db, task); }

  review(task: Task) { return weeklyReview(this.db, this.workspace, task); }

  reply(input: TaskReply, now = Date.now(), display:DisplayLanguage="en") {
    this.db.transaction(() => {
      if (input.action==="followUp" && this.followUps.has(input.agent,input.id)) {
        this.followUps.add({...input,prompt:input.prompt.trim(),destination:this.models.manual()});
        return;
      }
      const task=replyToTask(this.db, this.assistant.agent(input.agent), input, now, display);
      if (!task) return;
      if (!task.thread) this.followUps.continueHome(task);
      this.models.pinManual(input.id);
    })();
  }

  interrupt(agent:string,id:string,revision:number,current:boolean,queued:string[]) {
    this.db.transaction(()=>{
      if (current) this.changeTask({agent,id,revision,action:"cancel"});
      for (const runId of queued) this.followUps.cancel(agent,id,runId);
    })();
  }

  assign(input:TaskRequests["assignTask"]["params"], now = Date.now()) {
    return this.db.transaction(()=>this.enqueueRequest(input,now))();
  }

  delegate(agent:string,prompt:string,selection?:ModelChoice) {
    return this.db.transaction(()=>this.enqueueRequest({agent,prompt},Date.now(),selection))();
  }

  private enqueueRequest({agent,prompt,meetingTools}:TaskRequests["assignTask"]["params"],now:number,selection?:ModelChoice) {
    const owner = this.assistant.agent(agent);
    if (owner.paused) throw new Error("Bot の自動実行は停止中です。");
    validatePrompt(prompt);
    const id = crypto.randomUUID();
    this.db.run<[string,string,string,number,string|null,string,string]>("INSERT INTO tasks(id,agent,prompt,created,searchGrant,origin,runMode) VALUES (?,?,?,?,?,?,?)",
      [id, agent, prompt, now, newSearchGrant(owner, meetingTools),"manual","manual"]);
    this.models.pinManual(id,selection);
    return id;
  }

  schedules(agent:string, offset:number, limit:number) {
    return this.db.query<ScheduleRow, [string,string,number,number]>(`SELECT s.* FROM schedules s JOIN agents a ON a.id=s.agent
      WHERE a.workspace=? AND s.agent=? ORDER BY s.rowid LIMIT ? OFFSET ?`).all(this.workspace,agent,limit,offset)
      .map(readSchedule);
  }

  findSchedule(agent: string, id: string) {
    const schedule = this.db.query<ScheduleRow, [string,string,string]>(`SELECT s.* FROM schedules s JOIN agents a ON a.id=s.agent
      WHERE a.workspace=? AND s.agent=? AND s.id=?`).get(this.workspace, agent, id);
    if (!schedule) throw new Error("スケジュールが見つかりません。");
    return readSchedule(schedule);
  }

  verifySchedule(agent:string,id:string,previous?:Schedule) {
    const current=this.findSchedule(agent,id);
    // Timer dispatch advances due independently of the settings under review.
    if (!previous || !Bun.deepEquals(current,{...previous,due:current.due})) {
      throw new Error("予定が変更されました。開き直して確認してください。");
    }
  }

  schedule(input:TaskRequests["schedule"]["params"], now=Date.now()) {
    this.assistant.agent(input.agent);
    if ("modelOverride" in input || "route" in input) throw new Error("Bot の設定を確認してください。");
    const previous=input.id===undefined ? undefined : this.findSchedule(input.previous?.agent ?? input.agent,input.id);
    input={...input,needsModel:!isMeetingSignal(input.trigger) && input.expectedAutomatic===null && !this.models.automatic(input.agent).model};
    if (!previous) return insertSchedule(this.db, input, now);
    if (previous.agent!==input.agent) {
      // Keep existing task history and event receipts with the original Bot.
      this.verifySchedule(previous.agent,previous.id,input.previous);
      return this.db.transaction(()=>{
        const id=insertSchedule(this.db,input,now,previous.homeContext ?? 0);
        if (!previous.enabled) this.changeSchedule({agent:input.agent,id,action:"pause"});
        replaceSchedule(this.db,previous);
        return id;
      })();
    }
    replaceSchedule(this.db, previous, input, now);
    return previous.id;
  }

  private enqueue(schedule:Schedule, now:number, runNow=false) {
    const id = enqueueScheduledTask(this.db,this.models,schedule,now,{runNow});
    if (schedule.trigger === "weeklyReview") this.db.run<[string,string,number]>("INSERT INTO task_reviews VALUES (?,?,?)", [id, schedule.id, now]);
  }

  changeSchedule({id,agent,action}:TaskRequests["changeSchedule"]["params"]) {
    const schedule = this.findSchedule(agent, id);
    switch (action) {
      case "delete": replaceSchedule(this.db, schedule); break;
      case "pause": this.db.run<[string]>("UPDATE schedules SET enabled=0 WHERE id=?",[id]); break;
      case "resume":
        if (schedule.needsModel) throw new Error("このモデルは利用できません。別のモデルを選択してください。");
        resumeSchedule(this.db,schedule,Date.now());
        break;
      case "run":
        if (schedule.due===null || !schedule.enabled || this.assistant.agent(agent).paused) throw new Error("実行できません。");
        this.db.transaction(() => this.enqueue(schedule,Date.now(),true))(); break;
      default: throw new Error("操作を確認してください。");
    }
  }

  dispatch(now:number) {
    if (now>=this.nextEventCleanup) {
      expireAgentEvents(this.db,now);
      this.nextEventCleanup=now+86400000;
    }
    return this.db.transaction(()=>{
      const timers = dispatchTimers(this.db,this.workspace,now,schedule=>this.enqueue(schedule,now));
      return timers + Number(this.followUps.promote()) + this.reminders.dispatch(now,(agent,prompt,homeContext)=>{
        const id=enqueueAutomation(this.db,"reminder",{agent,prompt},now,homeContext);
        this.models.pin(id,agent);
      });
    })();
  }

  delayed(now:number) {
    return this.db.run<[number,string]>(`UPDATE tasks SET error='録音終了から24時間経過しました。文字起こしの完了を待っています。'
      WHERE status='pending' AND thread IS NULL AND created<=? AND error='' AND agent IN (SELECT id FROM agents WHERE workspace=? AND paused=0)
      AND NOT EXISTS (SELECT 1 FROM held_tasks WHERE task=tasks.id)
      AND EXISTS (SELECT 1 FROM waiting_transcripts w WHERE w.task=tasks.id)`,[now-86400000,this.workspace]).changes;
  }

  event(task:Task) {
    const row = this.db.query<{title:string; started:number; ended:number|null; recording:string; trigger:"started"|"finished"; revision:string|null}, [string,string|null,string]>(`
      SELECT m.title,r.started,r.ended,e.recording,e.trigger,t.current_revision revision FROM task_recordings e JOIN recordings r ON e.recording=r.id
      JOIN meetings m ON m.id=r.meeting LEFT JOIN transcripts t ON t.recording=r.id
        AND NOT EXISTS (SELECT 1 FROM live_revisions l WHERE l.revision=t.current_revision)
      WHERE e.task=? AND m.id=? AND m.workspace=? AND (e.trigger='started' OR r.status='finished')
      AND NOT EXISTS (SELECT 1 FROM waiting_transcripts w WHERE w.task=e.task)`).get(task.id,task.meeting,this.workspace);
    if (!row) throw new Error("対象録音が見つかりません。");
    return row;
  }

  claim({preparation,mode,excludeAgent}:{preparation?:string;mode?:TaskMode;excludeAgent?:string}={}) {
    return this.db.query<Task, [string,string|null,string|null,string|null]>(`UPDATE tasks SET status='running',revision=revision+1,error='' WHERE id=(SELECT t.id FROM tasks t
      JOIN agents a ON a.id=t.agent WHERE t.status='pending' AND a.workspace=? AND a.paused=0
      AND (t.runMode='manual' OR EXISTS(SELECT 1 FROM agent_events ev WHERE ev.id=t.id AND ev.agent=t.agent))
      AND (?3 IS NULL OR t.runMode=?3) AND (?4 IS NULL OR t.agent<>?4)
      AND NOT EXISTS (SELECT 1 FROM held_tasks WHERE task=t.id)
      AND CASE WHEN ?2 IS NOT NULL THEN t.id=?2 ELSE t.thread IS NOT NULL OR NOT EXISTS (SELECT 1 FROM task_events e WHERE e.task=t.id) END
      AND (t.thread IS NOT NULL OR NOT EXISTS (SELECT 1 FROM waiting_transcripts w WHERE w.task=t.id)) ORDER BY t.created,t.rowid LIMIT 1)
      RETURNING *`).get(this.workspace,preparation ?? null,mode ?? null,excludeAgent ?? null);
  }

  defer(task:Task) {
    this.db.run<[string,number]>("UPDATE tasks SET status='pending' WHERE id=? AND revision=? AND status='running'",[task.id,task.revision]);
  }

  running(task: Task) {
    return !!this.db.query<{"1":number}, [string,string,number]>(`SELECT 1 FROM tasks t WHERE id=? AND agent=? AND revision=? AND status='running'
      AND NOT EXISTS(SELECT 1 FROM held_tasks WHERE task=t.id)`).get(task.id,task.agent,task.revision);
  }

  ready(task: Task) {
    const current = this.db.query<Pick<Task, "hold">, [string,number]>(`SELECT h.reason AS hold FROM tasks t
      LEFT JOIN held_tasks h ON h.task=t.id WHERE t.id=? AND t.revision=? AND t.status='running'`).get(task.id, task.revision);
    if (!current) return false;
    if (!current.hold) return true;
    this.db.run<[string,string]>("UPDATE tasks SET status=? WHERE id=?", [current.hold === "paused" ? "pending" : "cancelled", task.id]);
    return false;
  }

  finish(task:Task, outcome:{body:string; kind?:TaskNotice}|{error:string}|{silent:true},home?:Destination) {
    return this.db.transaction(()=>{
      if (!this.db.query<{"1":number}, [string,string,number]>("SELECT 1 FROM tasks WHERE id=? AND agent=? AND revision=? AND status='running'").get(task.id, task.agent, task.revision)) return false;
      if ("silent" in outcome) {
        if (!this.reviews.requested(task)) throw new Error("予定の状態を確認してください。");
        this.db.run<[string]>("DELETE FROM tasks WHERE id=? AND thread IS NULL",[task.id]);
        return false;
      }
      if ("error" in outcome) {
        this.db.run<[string,string]>("UPDATE tasks SET status='failed',error=? WHERE id=?",[outcome.error,task.id]);
        return true;
      }
      let thread=task.thread;
      if (home) {
        if (home.agent!==task.agent || thread || task.runMode!=="automatic") throw new Error("実行先を確認してください。");
        // tasks.thread denotes an independent worker. Home messages link back through messages.task.
        this.assistant.turns.appendAutomation(home,task.id,task.prompt,outcome.body);
      } else {
        const target = {id:task.agent,scope:"agent" as const};
        const source = {task: task.id};
        thread = this.assistant.append(target,thread ?? undefined,"user",task.prompt,source);
        for (const {body} of this.deliveries.additions(task)) this.assistant.append(target,thread,"user",body,source);
        this.assistant.append(target,thread,"assistant",outcome.body,source);
      }
      const notice = outcome.kind ?? "report";
      this.db.run<[InputId<"thread">|null,string,string,string]>(`UPDATE tasks SET thread=?,status='completed',notice=?,seen=0,searchGrant=NULL,
        placement=CASE WHEN placement='continued' THEN 'continued' WHEN placement='settling' OR ?='report' THEN 'settled'
        ELSE 'active' END WHERE id=?`,[thread,notice,notice,task.id]);
      return true;
    })();
  }

  changeTask({id,agent,action,revision,expected}:TaskRequests["changeTask"]["params"]) {
    const owner = this.assistant.agent(agent);
    const update = action==="seen" ? "seen=1 WHERE status IN ('completed','failed','cancelled') AND notice NOT IN ('question','suggestion')" :
      action==="unread" ? "seen=0 WHERE status IN ('completed','failed','cancelled')" :
      action==="cancel" ? "status='cancelled' WHERE status IN ('pending','running')" :
      action==="retry" ? `status='pending',revision=revision+1,runNumber=runNumber+1,runToken=NULL,error='',seen=0,searchGrant=NULL,
        placement=CASE WHEN resolution IS NOT NULL THEN 'active' ELSE placement END,resolution=NULL WHERE status IN ('failed','cancelled')` : null;
    this.db.transaction(()=>{
      if (!update || !this.db.run<[string,string,number|null]>(`UPDATE tasks SET ${update} AND id=? AND agent=? AND revision=coalesce(?,revision)`,[id,agent,revision ?? null]).changes) {
        throw new Error("タスクの状態を確認してください。");
      }
      if (action==="retry") {
        const task=this.db.query<Pick<Task,"thread"|"runMode">, [string]>("SELECT thread,runMode FROM tasks WHERE id=?").get(id)!;
        requireTaskThread(this.db,owner,task.thread);
        if (this.db.query<{"1":number}, [string]>("SELECT 1 FROM held_tasks WHERE task=?").get(id)) throw new Error("予定の状態を確認してください。");
        if (task.runMode==="manual") {
          this.models.verifyManual(expected);
          requireManualModel(this.models.manual());
          this.models.pinManual(id);
        } else {
          this.models.pinRetry(id,agent,expected);
          if (!this.db.query<{"1":number}, [string]>("SELECT 1 FROM agent_events WHERE id=?").get(id)) {
            recordAgentEvent(this.db,id,agent,"run",Date.now());
          }
        }
        this.db.run<[string]>("UPDATE calendar_signals SET retryAt=0 WHERE task=?",[id]);
      }
    })();
  }
}
