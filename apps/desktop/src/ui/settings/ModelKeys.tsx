import { createMemo, createSignal, For, Show } from "solid-js";
import { Check, ChevronRight, KeyRound } from "@lucide/solid";
import type { ModelKeyProvider } from "../../contract/assistant";
import { Confirm } from "../ConfirmButton";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import "./model-keys.css";

export function ModelKeys(props:{
  providers:ModelKeyProvider[];provider?:string;disabled:boolean;save:(provider:string,key:string|null)=>Promise<void>;
}) {
  const t=createTranslator();
  const [open,expand]=createSignal(false);
  const [selected,select]=createSignal("");
  const [error,fail]=createSignal("");
  const [filled,fill]=createSignal(false);
  const choices=createMemo(()=>props.providers.filter(item=>item.saved===!!props.provider).sort((a,b)=>a.provider.localeCompare(b.provider)));
  const current=()=>choices().find(item=>item.provider===(props.provider ?? selected()))?.provider;
  let input!:HTMLInputElement;
  async function save(key:string|null) {
    const provider=current();
    if (!provider || props.disabled) return;
    fail("");
    try {
      await props.save(provider,key);
      input.value="";fill(false);expand(false);
    } catch (reason) {fail(requestError(reason));}
  }
  return <div class="model-keys">
    <button type="button" class="quiet" aria-expanded={open() ? "true" : "false"} disabled={props.disabled} onClick={()=>{
      expand(!open());fill(false);fail("");
    }}>
      <KeyRound aria-hidden="true"/>{t("モデルの API キー")}
      <small>{t(props.provider ? "キーを保存済み" : "接続先を追加")}</small><ChevronRight aria-hidden="true"/>
    </button>
    <Show when={open()}><div class="model-key-editor">
      <small>{t("キーは macOS キーチェーンに保存し、すぐに反映します。既定モデルは変わりません。")}</small>
      <Show when={!props.provider}><select aria-label={t("API キーの接続先")} value={current() ?? ""} disabled={props.disabled}
        onChange={event=>{select(event.currentTarget.value);fill(false);fail("");}}>
        <option value="">{t("接続先を選択…")}</option>
        <For each={choices()}>{item=><option value={item.provider}>{item.provider}</option>}</For>
      </select></Show>
      <Show when={current()} keyed>{provider=><>
        <Show when={provider==="anthropic"}><small>{t("API キーを保存している場合は Claude サブスクリプションよりも優先します。")}</small></Show>
        <div class="model-key-input">
          <input type="password" autocomplete="new-password" spellcheck={false} maxlength={8192} ref={input}
            aria-label={t("{0} の API キー",provider)} disabled={props.disabled}
            placeholder={t(props.provider ? "新しいキーに置き換える" : "API キーを入力")}
            onInput={event=>fill(!!event.currentTarget.value.trim())} onKeyDown={event=>{
              if (event.key!=="Enter" || event.isComposing || event.keyCode===229) return;
              event.preventDefault();
              if (filled()) void save(event.currentTarget.value);
            }}/>
          <button type="button" disabled={!filled() || props.disabled} onClick={()=>save(input.value)}>{t("キーを保存")}</button>
        </div>
        <Show when={props.provider}><div class="model-key-saved" role="status"><Check aria-hidden="true"/>{t("{0} のキーを保存済み",provider)}
          <Confirm label={t("キーを削除")} message={t("{0} の API キーを削除しますか？",provider)}
            disabled={props.disabled} run={()=>save(null)}/>
        </div></Show>
      </>}</Show>
    </div></Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
  </div>;
}
