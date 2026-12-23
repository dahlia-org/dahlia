import { ArrowUpLeft, CalendarClock, CalendarDays, FileText, FolderTree, ListChecks, MessagesSquare, Speech, SquarePen, X } from "lucide-react";
import { translate } from "../language";

type Props={
  personal:boolean; calendar?:boolean; available:boolean; setup:boolean;
  choose:(text:string,action?:"review"|"organize")=>void;
};

export function NewChat({personal,calendar,available,setup,choose}:Props) {
  const review=translate("会議の目的に照らして、効果的だった発言と改善できる場面を、時刻と次回の言い換え例を添えて振り返ってください。");
  const organize=translate("直近30日の会議とプロジェクトを整理してください。要約を根拠に、必要な所属変更とプロジェクトへの指示の改善を提案してください。");
  return <div className="chat-scroll"><div className="history"><div className="empty new-chat">
    {setup ? <SquarePen/> : <MessagesSquare/>}
    <b>{setup ? translate("質問を下書きする") : personal ? translate("何を確認しますか？") : translate("会議について質問")}</b>
    <p>{setup ? translate("入力欄でモデルを選択してください。候補がない場合は「AI を設定」で接続できます。") : personal ? translate("必要な会議を選んで、質問に添えられます。") : translate("決まったことや、次にやることを確認できます。")}</p>
    {available && <div className="starter-list">
      {setup ? <button type="button" onClick={()=>choose(translate("会議の要点を、合意したことと検討中のことに分けて簡潔にまとめてください。"))}>
        <FileText/><span>{translate("会議の要点をまとめる")}<small>{personal ? translate("「＋」から会議の資料を添付") : translate("合意したことと検討中のこと")}</small></span><ArrowUpLeft/>
      </button> : <button type="button" onClick={()=>choose(`/skill:meeting-reviewer ${review}`,"review")}>
        <Speech/><span>{translate("発言を振り返る")}<small>{personal ? translate("会議の文字起こしや要約を選択") : translate("具体的な場面と、次回の言い換え例")}</small></span><ArrowUpLeft/>
      </button>}
      {personal && !setup ? <button type="button" onClick={()=>choose(organize,"organize")}>
        <FolderTree/><span>{translate("直近30日の会議を整理")}<small>{translate("プロジェクトへの振り分けと指示の見直し")}</small></span><ArrowUpLeft/>
      </button> : <button type="button" onClick={()=>choose(translate("決定事項と次のアクションを整理し、担当者・期限が不明なものは分けてください。"))}>
        <ListChecks/><span>{translate("次にやることを整理")}<small>{translate("決定事項と担当者・期限を確認")}</small></span><ArrowUpLeft/>
      </button>}
    </div>}
    {available && personal && calendar && !setup && <div className="calendar-starters" role="group" aria-label={translate("カレンダーの質問例")}>
      <button type="button" onClick={()=>choose(translate("明日の9時から17時で、30分以上空いている時間を教えてください。"))}>
        <CalendarClock/>{translate("明日の空き時間")}</button>
      <button type="button" onClick={()=>choose(translate("今日の残りの予定を時刻順にまとめてください。"))}>
        <CalendarDays/>{translate("今日の予定")}</button>
    </div>}
  </div></div></div>;
}

export function ProjectScope({cancel,disabled}:{cancel:()=>void;disabled:boolean}) {
  return <div className="project-scope" role="status">
    <FolderTree/><span><strong>{translate("直近30日の会議を整理")}</strong>
      {translate("今回だけ会議名・日時・所属・要約と全プロジェクトの名前・指示を共有します。変更は1件ずつ確認できます。")}</span>
    <button type="button" className="quiet" aria-label={translate("整理の範囲を外す")} disabled={disabled} onClick={cancel}><X/></button>
  </div>;
}
