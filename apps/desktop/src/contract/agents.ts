import type { ScheduleDraft } from "./tasks";
import type { AgentAvatar } from "./agent-avatar";

export const skills = {
  "meeting-search": {
    name:"会議検索",
    instructions:"When asked to find meetings, use the granted search tools or supplied references only. Check dates, disambiguate series and cite the meeting title and date for each answer. Ask for a reference if access is missing.",
  },
  "meeting-reviewer": {
    name:"会議レビュー",
    instructions:"Separate decisions, unresolved disagreements and risks. Tie each observation to the source and a timestamp when available. Do not infer consensus from silence.",
  },
  "summary-editor": {
    name:"要約編集",
    instructions:"For summary edits return proposed Markdown in the original language and structure unless requested otherwise. Preserve factual qualifiers, names, timestamps and links. Never claim the proposal was saved.",
  },
  "account-analysis": {
    name:"顧客・案件の分析",
    instructions:"Compare the customer's stated objectives, actual adoption, blockers, stakeholders and next validation questions by opportunity. Separate observed facts from hypotheses and flag stale evidence.",
  },
  "action-items": {
    name:"宿題の整理",
    instructions:"Group commitments by owner with the original due date and evidence. Flag missing owners or dates, resolve relative dates only against known meeting dates, and distinguish proposals from commitments.",
  },
} as const;

export type BuiltinSkill = keyof typeof skills;
export type Skill = BuiltinSkill | `user:${string}`;
export type SkillDraft = {name:string;description:string;instructions:string;revision:number};
export type SkillVersion = SkillDraft & {archived:boolean;created:number};
export type SkillPolicy = {pinned:boolean;locked:boolean};
export type SkillEntry = Omit<SkillVersion,"instructions"> & SkillPolicy & {uses:number};
export const templates = [
  {name:"Meeting Prep",purpose:"次の会議の議題と質問を用意",avatar:"mascot:M1",color:"#c5dfb5",instructions:"関連する会議の決定と未決事項を整理し、次の会議で確認する質問と議題を優先順に提案する。",skills:["meeting-search","meeting-reviewer"],
    schedules:[{trigger:"preparation",minutes:0,prompt:"次の予定に備え、過去の要約を根拠に決定事項と未解決の質問を整理してください。"}]},
  {name:"Meeting Follow-up",purpose:"決定事項と次の行動をまとめて文案を作成",avatar:"mascot:H2",color:"#c9b8e8",instructions:"会議の決定事項と次のアクションを整理し、参加者向けのフォローアップ文案を作る。送信はしない。",skills:["action-items","summary-editor"],
    schedules:[{trigger:"finished",minutes:0,prompt:"会議の決定、担当者と期限を整理し、フォローアップの文案を作成してください。送信は不要です。"}]},
  {name:"Action Item Tracker",purpose:"会議をまたいで担当者と期限を追跡",avatar:"mascot:K2",color:"#f6e3a1",instructions:"会議をまたいで同じ宿題を照合し、進捗の根拠、期限、次に確認すべき点を一覧にする。",skills:["meeting-search","action-items"],
    schedules:[{trigger:"rollingReview",minutes:540,prompt:"担当者・期限・根拠の会議を添えて宿題を更新し、完了が確認できたらチェックしてください。自分の新しい宿題、今日が期限・期限切れの宿題、進行を妨げる他の人の遅れだけを報告し、催促は文案に留めてください。"}]},
  {name:"Account Analyst",purpose:"顧客別に商談の変化とリスクを分析",avatar:"mascot:M1",color:"#b8d9e8",instructions:"顧客・案件ごとに過去の会議と比較し、利用状況の変化、リスクと次に確かめる質問を示す。",skills:["meeting-search","account-analysis"],
    schedules:[{trigger:"weeklyReview",minutes:480,prompt:"先週の会議を顧客・案件ごとに振り返り、リスクと次の確認事項をまとめてください。"},
      {trigger:"finished",minutes:0,prompt:"この会議で得た顧客・案件の情報を、事実と仮説を分けて整理してください。"}]},
  {name:"Supervisor",purpose:"仕事をワーカーに任せて進捗を確認",avatar:"mascot:E1",color:"#b3dbf4",instructions:"仕事を整理してワーカーに依頼し、進捗を確認する。同じ案件は既存のタスクで続け、結果と判断が必要な点を報告する。依頼しただけで完了とは扱わない。",skills:["action-items"],schedules:[]},
] as const satisfies readonly (AgentAvatar & {name:string; purpose:string; instructions:string; skills:Skill[]; schedules: ScheduleDraft[]})[];

export function skillCommand(prompt:string) {
  const match=/^\/skill:([^\s]+)(?:\s|$)/.exec(prompt);
  if (!match) return;
  const name=match[1];
  return Object.hasOwn(skills,name) ? name as BuiltinSkill : `user:${name}` as const;
}
