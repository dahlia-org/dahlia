import { translate, useDisplayLanguage, type Message } from "./language";
import {useEffect, useEffectEvent, useRef, useState} from "react";
import { Bold, Heading2, Italic, List, ListOrdered, Redo2, Undo2, type LucideIcon } from "lucide-react";
import {DocumentCore, type DocumentBlock} from "../../../../packages/ui/src/documents/core";
import {mountDocumentEditor} from "../../../../packages/ui/src/documents/editor";
import "../../../../packages/ui/src/documents/editor.css";
import type { MeetingPage } from "../contract/library";

type Editor = ReturnType<typeof mountDocumentEditor>;
const newID = () => crypto.randomUUID();
const commands: [Message, LucideIcon, (editor: Editor) => void, string?][] = [
  ["太字", Bold, editor => editor.chain().focus().toggleBold().run(), "bold"],
  ["斜体", Italic, editor => editor.chain().focus().toggleItalic().run(), "italic"],
  ["見出し", Heading2, editor => editor.chain().focus().toggleHeading({level:2}).run(), "heading"],
  ["箇条書き", List, editor => editor.chain().focus().toggleBulletList().run(), "bulletList"],
  ["番号付き", ListOrdered, editor => editor.chain().focus().toggleOrderedList().run(), "orderedList"],
  ["元に戻す", Undo2, editor => editor.commands.undo()],
  ["やり直す", Redo2, editor => editor.commands.redo()],
];

export function Notes({page, readOnly, autoFocus, save}: {page:MeetingPage; readOnly:boolean; autoFocus:boolean; save:(next:MeetingPage)=>void}) {
  const host = useRef<HTMLDivElement>(null);
  const active = useRef<{core:DocumentCore; editor:Editor} | null>(null);
  const [error,setError] = useState("");
  const [retry,setRetry] = useState(0);
  const [lost,setLost] = useState<DocumentBlock[]>([]);
  const [formats,setFormats] = useState("");
  const persist = useEffectEvent((core:DocumentCore) => {
    try {
      save({...page, note:core.projection().text, checkpoint:core.checkpoint()});
      setError("");
    } catch (reason) { setError(String(reason)); }
  });
  useEffect(()=>{
    let core:DocumentCore | undefined;
    let editor:Editor | undefined;
    try {
      const document = core = new DocumentCore(page.checkpoint);
      if (!page.checkpoint && page.note) document.insertText(page.note,newID);
      document.validate();
      if (document.projection().text!==page.note) throw new Error(translate("メモの本文が一致しません。"));
      editor = mountDocumentEditor(host.current!,document.document,!readOnly,translate("メモを入力…"),setError,setLost);
      active.current = {core:document,editor};
      editor.on("transaction",({editor})=>setFormats(commands.map(([,,,format])=>
        format && editor.isActive(format) ? format : "").join(" ")));
      editor.on("create",({editor})=>{
        document.document.on("update",()=>{ if (editor.isEditable) persist(document); });
        if (autoFocus) editor.commands.focus("end");
      });
      setError("");
    } catch (reason) { setError(translate("メモを開けませんでした。{0}", String(reason))); }
    return ()=>{
      active.current = null;
      editor?.destroy();
      core?.destroy();
    };
  },[page.id,retry]);
  const locale = useDisplayLanguage();
  useEffect(()=>{
    const editor = active.current?.editor;
    if (!editor) return;
    editor.setOptions({editorProps:{...editor.options.editorProps, attributes:{
      ...editor.options.editorProps.attributes, "aria-label":translate("メモ"), "aria-placeholder":translate("メモを入力…"),
    }}});
  },[page.id,retry,locale]);
  useEffect(()=>{ active.current?.editor.setEditable(!readOnly); },[readOnly]);
  function recover() {
    if (!active.current) return;
    try { active.current.core.restore(lost,newID); setLost([]); }
    catch (reason) { setError(String(reason)); }
  }
  return <div className="notes" data-unsaved={!!error || !!lost.length || undefined}>
    <div className="actions" role="group" aria-label={translate("メモの書式")}>
      {commands.map(([label,Icon,command,format])=><button key={label} disabled={readOnly} aria-label={translate(label)}
        aria-pressed={format ? formats.includes(format) : undefined} onMouseDown={event=>event.preventDefault()}
        onClick={()=>{ if (active.current) command(active.current.editor); }}><Icon/></button>)}
    </div>
    {error && <p role="alert">{error}</p>}
    {error && !active.current && <><button onClick={()=>setRetry(retry+1)}>{translate("再試行")}</button><pre>{page.note}</pre></>}
    {lost.length>0 && <button disabled={readOnly} onClick={recover}>{translate("未反映の段落を末尾に復元")}</button>}
    <div className="dahlia-document-host" ref={host}/>
  </div>;
}
