import { Send } from "lucide-react";
import { translate } from "../language";

type Props = {
  question:boolean; disabled:boolean; send:(prompt:string)=>void; cancel?:()=>void;
  prompt:string; edit:(prompt:string)=>void; maxLength?:number;
};

export function ReplyEditor({question,disabled,send,cancel,prompt,edit,maxLength=32000}:Props) {
  const label=question ? translate("回答を送信") : translate("追加で依頼");
  return <form data-unsaved={!!prompt || undefined} onSubmit={event=>{
    event.preventDefault();
    if (!disabled && prompt.trim()) send(prompt);
  }}>
    <textarea rows={2} autoFocus={!question} aria-label={label} maxLength={maxLength} value={prompt} disabled={disabled}
      placeholder={translate("Enter で送信、Shift + Enter で改行")} onChange={event=>edit(event.target.value)}
      onKeyDown={event=>{
        if (event.key!=="Enter" || event.shiftKey || event.nativeEvent.isComposing || event.nativeEvent.keyCode===229) return;
        event.preventDefault();
        event.currentTarget.form?.requestSubmit();
      }}/>
    {!question && <button type="button" className="quiet" onClick={cancel}>{translate("キャンセル")}</button>}
    <button className="primary" disabled={!prompt.trim() || disabled} aria-label={label}><Send/></button>
  </form>;
}
