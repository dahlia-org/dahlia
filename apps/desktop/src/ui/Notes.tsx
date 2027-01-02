import { createEffect, createSignal, For, Show, untrack } from "solid-js";
import { Bold, Heading2, Italic, List, ListOrdered, Redo2, Undo2 } from "@lucide/solid";
import { DocumentCore, type DocumentBlock } from "../../lib/documents/core";
import { mountDocumentEditor } from "../../lib/documents/editor";
import "../../lib/documents/editor.css";
import type { MeetingPage } from "../contract/library";
import { createTranslator } from "./language";
import type { Message } from "./language-core";

type Editor=ReturnType<typeof mountDocumentEditor>;
const newID=()=>crypto.randomUUID();
const commands:[Message,typeof Bold,(editor:Editor)=>void,string?][]=[
  ["太字",Bold,editor=>editor.chain().focus().toggleBold().run(),"bold"],
  ["斜体",Italic,editor=>editor.chain().focus().toggleItalic().run(),"italic"],
  ["見出し",Heading2,editor=>editor.chain().focus().toggleHeading({level:2}).run(),"heading"],
  ["箇条書き",List,editor=>editor.chain().focus().toggleBulletList().run(),"bulletList"],
  ["番号付き",ListOrdered,editor=>editor.chain().focus().toggleOrderedList().run(),"orderedList"],
  ["元に戻す",Undo2,editor=>editor.commands.undo()],
  ["やり直す",Redo2,editor=>editor.commands.redo()],
];

export function Notes(props:{page:MeetingPage;autoFocus:boolean;readOnly:boolean;save:(page:MeetingPage)=>void}) {
  const t=createTranslator();
  let host!:HTMLDivElement;
  const [active,setActive]=createSignal<{core:DocumentCore;editor:Editor}>();
  const [error,fail]=createSignal("");
  const [lost,remember]=createSignal<DocumentBlock[]>([]);
  const [formats,update]=createSignal<string[]>([]);
  const [retry,reopen]=createSignal(0);

  // MeetingPreview is keyed by meeting ID. Saving a checkpoint must not replace the live editor.
  createEffect(retry,()=>untrack(()=>{
    let core:DocumentCore|undefined,editor:Editor|undefined;
    try {
      const {note,checkpoint}=props.page;
      if (checkpoint==="") throw Error(t("メモの保存形式を確認してください。"));
      const doc=core=new DocumentCore(checkpoint);
      if (!checkpoint && note) doc.insertText(note,newID);
      doc.validate();
      if (doc.projection().text!==note) throw Error(t("メモの本文が一致しません。"));
      const view=editor=mountDocumentEditor(host,doc.document,!props.readOnly,t("メモを入力…"),fail,remember);
      if (props.autoFocus) view.on("create",()=>{
        if (document.activeElement!==document.body || document.querySelector("dialog[open]")) return;
        // WebKit can suspend animation frames between the draft opening and the first keystroke.
        view.commands.setTextSelection(view.state.doc.content.size);
        view.view.focus();
      });
      view.on("transaction",()=>update(commands.flatMap(([,,,name])=>name && view.isActive(name) ? [name] : [])));
      doc.document.on("update",()=>{
        if (!view.isEditable) return;
        try {
          props.save({...props.page,note:doc.projection().text,checkpoint:doc.checkpoint()});
          fail("");
        } catch (reason) {fail(String(reason));}
      });
      setActive({core:doc,editor:view});
      fail("");
    } catch (reason) {fail(t("メモを開けませんでした。{0}",String(reason)));}
    return ()=>{editor?.destroy();core?.destroy();};
  }));
  createEffect(()=>[active()?.editor,t("メモ"),t("メモを入力…")] as const,([editor,label,placeholder])=>{
    if (editor) editor.setOptions({editorProps:{...editor.options.editorProps,attributes:{
      ...editor.options.editorProps.attributes,"aria-label":label,"aria-placeholder":placeholder,
    }}});
  });
  createEffect(()=>[active()?.editor,props.readOnly] as const,([editor,readOnly])=>{
    if (editor && editor.isEditable===readOnly) editor.setEditable(!readOnly);
  });
  function recover() {
    try {active()!.core.restore(lost(),newID);remember([]);}
    catch (reason) {fail(String(reason));}
  }
  const disabled=()=>props.readOnly || !active();
  return <div class="notes" data-unsaved={!!error() || !!lost().length || undefined}>
    <div class="actions" role="group" aria-label={t("メモの書式")}>
      <For each={commands}>{item=>{
        const [label,Icon,run,name]=item;
        return <button type="button" disabled={disabled()} aria-label={t(label)}
          aria-pressed={name ? formats().includes(name) ? "true" : "false" : undefined}
          onMouseDown={event=>event.preventDefault()} onClick={()=>run(active()!.editor)}><Icon/></button>;
      }}</For>
    </div>
    <Show when={error()}><p role="alert">{error()}</p>
      <Show when={!active()}><button onClick={()=>reopen(n=>n+1)}>{t("再試行")}</button><pre>{props.page.note}</pre></Show>
    </Show>
    <Show when={lost().length}><button disabled={disabled()} onClick={recover}>{t("未反映の段落を末尾に復元")}</button></Show>
    <div ref={host} class="meeting-note dahlia-document-host"/>
  </div>;
}
