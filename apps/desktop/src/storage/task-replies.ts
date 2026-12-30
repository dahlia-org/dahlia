import type { Database } from "bun:sqlite";
import type { DisplayLanguage } from "../contract/appearance";
import type { Agent, Message } from "../contract/assistant";
import type { Task, TaskReply } from "../contract/tasks";

// Home runs have no worker thread. Only their task-tagged exchange belongs to the worker.
export const resultThread = `coalesce(t.thread,(SELECT m.thread FROM messages m JOIN threads h ON h.id=m.thread
  JOIN agents owner ON owner.id=h.agent WHERE m.task=t.id AND m.role='assistant'
  AND h.agent=t.agent AND h.workspace=owner.workspace AND h.archived=0 ORDER BY m.rowid DESC LIMIT 1))`;

export function validatePrompt(prompt: string) {
  if (typeof prompt !== "string" || !prompt.trim() || prompt.length > 32000) throw new Error("指示を32,000文字以内で入力してください。");
}

export function taskHistory(db: Database, task: Task) {
  if (!task.thread) return;
  const rows=db.query<Pick<Message, "role" | "body">, [string,string,string]>(`SELECT m.role,m.body FROM messages m JOIN threads c ON c.id=m.thread
    WHERE m.thread=? AND m.task=? AND c.agent=? ORDER BY m.rowid DESC LIMIT 40`).all(task.thread,task.id,task.agent).reverse();
  return rows.length ? rows : undefined;
}

export function requireTaskThread(db: Database, agent: Agent, thread: string | null) {
  if (agent.paused) throw new Error("Bot の自動実行は停止中です。");
  if (thread && !db.query<{"1":number}, [string,string]>("SELECT 1 FROM threads WHERE id=? AND agent=? AND archived=0").get(thread, agent.id)) {
    throw new Error("会話を復元してください。");
  }
}

export function replyToTask(db: Database, agent: Agent, input: TaskReply, now: number, display:DisplayLanguage) {
  const {id, revision, action} = input;
  const task = db.query<Task, [string,string,number]>(`SELECT * FROM tasks
    WHERE id=? AND agent=? AND revision=? AND status='completed' AND (thread IS NOT NULL OR EXISTS(SELECT 1 FROM messages WHERE task=tasks.id))`).get(id, agent.id, revision);
  if (!task) throw new Error("タスクの状態が変わりました。受信箱を開き直してください。");
  const {notice, thread} = task;
  if (action === "dismiss" && (notice === "question" || notice === "suggestion")) {
    db.run<[string]>(`UPDATE tasks SET seen=1,notice='dismissed',revision=revision+1,
      placement=CASE WHEN placement='continued' THEN 'continued' ELSE 'settled' END WHERE id=?`, [id]);
    return;
  }
  requireTaskThread(db, agent, thread);
  let prompt: string;
  if (action === "accept" && notice === "suggestion") {
    prompt = display==="ja" ? "提案を採用します。このタスクの範囲で続けてください。" : "I accept the suggestion. Continue within this task’s scope.";
  } else if ((action === "answer" && notice === "question") ||
    (action === "followUp" && (notice === "report" || notice === "dismissed"))) {
    prompt = input.prompt;
    validatePrompt(prompt);
  } else throw new Error("タスクの種類と操作を確認してください。");
  db.run<[string,number,string]>(`UPDATE tasks SET status='pending',runMode='manual',runNumber=runNumber+1,runToken=NULL,prompt=?,notice='report',seen=0,revision=revision+1,created=?,error='',searchGrant=NULL,
    placement=CASE WHEN resolution IS NOT NULL THEN 'active' ELSE placement END,resolution=NULL
    WHERE id=?`, [prompt.trim(), now, id]);
  return task;
}
