import { createEffect, createSignal, onCleanup, Show } from "solid-js";
import { Check, Link2, Workflow } from "@lucide/solid";
import type { CanvasAPI } from "../../contract/api";
import type { CanvasWindowSource } from "../../contract/canvas-link";
import type { RequestClient } from "../../contract/request";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { connectCanvas } from "./surface";

type API = Pick<RequestClient<CanvasAPI["bun"]["requests"]>,"source"|"openViewLink"|"copyCanvasLink">;

export function CanvasViewer(props:{api:Pick<API,"openViewLink">;source:string;standalone?:boolean}) {
  const t = createTranslator();
  const [error,setError] = createSignal("");
  const [canvas,setCanvas] = createSignal<ReturnType<typeof connectCanvas>>();
  createEffect(()=>[canvas(),props.source] as const, ([connection,source])=>{void connection?.update(source);});
  createEffect(canvas,connection=>connection?.close);
  return <>
    <Show when={error()}><p role="alert">{error()} <button onClick={()=>{setCanvas(undefined);setError("");}}>{t("再試行")}</button></p></Show>
    <Show when={!error()}><iframe class="canvas-viewer" aria-label="Canvas" src="./canvas/canvas-surface.html"
      onLoad={event=>{
        const frame = event.currentTarget;
        if (props.standalone) frame.contentDocument?.documentElement.classList.add("standalone");
        if (frame.contentWindow) setCanvas(connectCanvas(frame.contentWindow,props.api,setError));
      }}/></Show>
  </>;
}

export function CanvasLink(props:{copy:()=>Promise<void>}) {
  const t = createTranslator();
  const [copied,setCopied] = createSignal(false);
  const [error,setError] = createSignal("");
  let timer:ReturnType<typeof setTimeout>;
  onCleanup(()=>clearTimeout(timer));
  async function copy() {
    setError("");
    try {
      await props.copy();
      setCopied(true);
      clearTimeout(timer);
      timer = setTimeout(()=>setCopied(false),2400);
    } catch (reason) {setError(requestError(reason));}
  }
  return <div class="canvas-link">
    <button class="canvas-icon" aria-label={t("キャンバスのリンクをコピー")}
      data-hint={copied() ? undefined : t("キャンバスのリンクをコピー")} onClick={copy}>
      {copied() ? <Check aria-hidden="true"/> : <Link2 aria-hidden="true"/>}
    </button>
    {copied() && <span role="status">{t("リンクをコピーしました。この Mac でのみ開けます。")}</span>}
    {error() && <span role="alert">{error()}</span>}
  </div>;
}

export function CanvasWindow(props:{api:API;listen:(handler:()=>void)=>void}) {
  const t = createTranslator();
  const [board,setBoard] = createSignal<CanvasWindowSource>();
  const [error,setError] = createSignal("");
  let sequence = 0;
  async function refresh() {
    const request = ++sequence;
    try {
      const result = await props.api.source({});
      if (request===sequence) {setBoard(result);setError("");}
    } catch (reason) {
      if (request===sequence) {setBoard(undefined);setError(String(reason));}
    }
  }
  props.listen(refresh);
  onCleanup(()=>{sequence++;props.listen(()=>{});});
  void refresh();
  return <>
    {error() && <p role="alert">{error()}<button onClick={refresh}>{t("再試行")}</button></p>}
    <Show when={board()}>{current=><>
      <div class="canvas-window-title">{current().title}</div>
      <CanvasLink copy={()=>props.api.copyCanvasLink({})}/>
      <Show when={current().body!==null} fallback={<div class="empty canvas-waiting">
        <Workflow aria-hidden="true"/><b>{t("まだキャンバスがありません")}</b>
        <p>{t("この会議のキャンバスを作成すると、ここに表示されます。")}</p>
      </div>}>
        <CanvasViewer standalone api={props.api} source={current().body!}/>
      </Show>
    </>}</Show>
  </>;
}
