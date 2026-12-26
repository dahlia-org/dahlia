import { useRef, type ReactNode } from "react";
import { ChevronRight, ImagePlus, MessagesSquare, NotebookText, Plus, SquareSlash, Trash2 } from "lucide-react";
import { chatImageLimits } from "../../contract/assistant";
import type { PluginCommand } from "../../contract/chat-plugins";
import { translate } from "../language";
import { useComposerPopover } from "./useComposerPopover";
import type { useImageDraft } from "./useImageDraft";
import "./composer-add.css";

type Props={
  pictures:ReturnType<typeof useImageDraft>; references:number; meetings:boolean; pick:()=>void;
  disabled:boolean; inputDisabled:boolean; textOnly:boolean; canCompact:boolean;
  discard?:()=>void;
  skills:{name:string;label:string}[]; refresh:()=>void; plugins:PluginCommand[];
  command:(name:string)=>void; preview:(item:PluginCommand)=>void; children:ReactNode;
};

export function ComposerAdd({pictures,references,meetings,pick,disabled,inputDisabled,textOnly,canCompact,
  skills,refresh,plugins,command,preview,children,discard}:Props) {
  const {button,popup,close}=useComposerPopover();
  const field=useRef<HTMLInputElement>(null);
  const label=translate("追加");
  function choose(value:string) {
    close();
    if (value.startsWith("/")) return command(value);
    const selected=plugins.find(item=>item.id===value);
    if (selected) preview(selected);
  }
  return <>
    <button type="button" className="quiet composer-add" {...button} disabled={inputDisabled || textOnly && disabled}
      aria-label={label}><Plus aria-hidden/></button>
    <input ref={field} type="file" hidden multiple accept="image/png,image/jpeg,image/webp,image/gif,image/tiff" aria-label={translate("画像を添付")}
      onChange={event=>{if (event.target.files) void pictures.add(event.target.files);event.target.value="";}}/>
    <div className="chat-options" {...popup} aria-label={label}>
      {!textOnly && <>
        <button className="quiet chat-attach" type="button" disabled={inputDisabled || pictures.preparing || pictures.images.length>=chatImageLimits.count}
          onClick={()=>{close();field.current?.click();}}><ImagePlus aria-hidden/>{translate("画像を添付")}</button>
        <button className="quiet reference-trigger" type="button" aria-haspopup="dialog" disabled={disabled || references>=5}
          onClick={()=>{close();pick();}}>{meetings ? <><NotebookText aria-hidden/>{translate("ミーティングやチャットを参照")}</>
            : <><MessagesSquare aria-hidden/>{translate("チャットを参照")}</>}</button>
      </>}
      <label className="composer-commands"><SquareSlash aria-hidden/>{translate("コマンド")}<ChevronRight aria-hidden/>
        <select disabled={disabled} aria-label={translate("スキルを呼び出す")} value="" onFocus={refresh} onChange={event=>choose(event.target.value)}>
          <option value="" disabled>{translate("スキルを呼び出す…")}</option><option value="/clear">/clear · {translate("新しいセッション")}</option>
          {canCompact && <option value="/compact">/compact · {translate("会話を圧縮")}</option>}
          <option value="/learn">{translate("/learn · 手順を提案")}</option>
          {skills.map(({name,label})=><option key={name} value={`/skill:${name}`}>{label}</option>)}
          {!!plugins.length && <optgroup label={translate("プラグイン")}>{plugins.map(item=><option key={item.id} value={item.id}>
            {item.name} · {item.plugin} · {translate(item.kind==="skill" ? "スキル" : "プロンプト")}
          </option>)}</optgroup>}
        </select>
      </label>
      {!textOnly && <div className="composer-access">{children}</div>}
      {discard && <button className="quiet" type="button" disabled={disabled} onClick={()=>{close();discard();}}>
        <Trash2 aria-hidden/>{translate("下書きを破棄")}</button>}
    </div>
  </>;
}
