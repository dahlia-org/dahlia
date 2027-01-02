import { ArrowUpLeft, CalendarClock, CalendarDays, FileText, FolderTree, ListChecks, MessagesSquare, Speech, SquarePen, X } from "@lucide/solid";
import { starterPrompts } from "./starter-prompts";
import { createTranslator } from "../language";

type Props={
  personal:boolean; calendar?:boolean; available:boolean; setup:boolean;
  choose:(text:string,action?:"review"|"organize")=>void;
};

export function NewChat(props:Props) {
  const translate=createTranslator();
  const review=()=>translate(starterPrompts.review);
  const organize=()=>translate(starterPrompts.organize);
  return <div class="chat-scroll"><div class="history"><div class="empty new-chat">
    {props.setup ? <SquarePen/> : <MessagesSquare/>}
    <b>{props.setup ? translate("質問を下書きする") : props.personal ? translate("何を確認しますか？") : translate("会議について質問")}</b>
    <p>{props.setup ? translate("入力欄でモデルを選択してください。候補がない場合は「AI を設定」で接続できます。") : props.personal ? translate("必要な会議を選んで、質問に添えられます。") : translate("決まったことや、次にやることを確認できます。")}</p>
    {props.available && <div class="starter-list">
      {props.setup ? <button type="button" onClick={()=>props.choose(translate(starterPrompts.summary))}>
        <FileText/><span>{translate("会議の要点をまとめる")}<small>{props.personal ? translate("「＋」から会議の資料を添付") : translate("合意したことと検討中のこと")}</small></span><ArrowUpLeft/>
      </button> : <button type="button" onClick={()=>props.choose(`/skill:meeting-reviewer ${review()}`,"review")}>
        <Speech/><span>{translate("発言を振り返る")}<small>{props.personal ? translate("会議の文字起こしや要約を選択") : translate("具体的な場面と、次回の言い換え例")}</small></span><ArrowUpLeft/>
      </button>}
      {props.personal && !props.setup ? <button type="button" onClick={()=>props.choose(organize(),"organize")}>
        <FolderTree/><span>{translate("直近30日の会議を整理")}<small>{translate("プロジェクトへの振り分けと指示の見直し")}</small></span><ArrowUpLeft/>
      </button> : <button type="button" onClick={()=>props.choose(translate(starterPrompts.actions))}>
        <ListChecks/><span>{translate("次にやることを整理")}<small>{translate("決定事項と担当者・期限を確認")}</small></span><ArrowUpLeft/>
      </button>}
    </div>}
    {props.available && props.personal && props.calendar && !props.setup && <div class="calendar-starters" role="group" aria-label={translate("カレンダーの質問例")}>
      <button type="button" onClick={()=>props.choose(translate(starterPrompts.tomorrow))}>
        <CalendarClock/>{translate("明日の空き時間")}</button>
      <button type="button" onClick={()=>props.choose(translate(starterPrompts.today))}>
        <CalendarDays/>{translate("今日の予定")}</button>
    </div>}
  </div></div></div>;
}

export function ProjectScope(props:{cancel:()=>void;disabled:boolean}) {
  const translate=createTranslator();
  return <div class="project-scope" role="status">
    <FolderTree/><span><strong>{translate("直近30日の会議を整理")}</strong>
      {translate("今回だけ会議名・日時・所属・要約と全プロジェクトの名前・指示を共有します。変更は1件ずつ確認できます。")}</span>
    <button type="button" class="quiet" aria-label={translate("整理の範囲を外す")} disabled={props.disabled} onClick={props.cancel}><X/></button>
  </div>;
}
