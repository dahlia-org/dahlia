import { createEffect, createMemo, createSignal } from "solid-js";
import type { Client } from "../../contract/api";
import { requestError } from "../language-core";

export function createShotPreview(api:Pick<Client,"image">,id:string,key:string,version:()=>number,
  element:()=>HTMLElement,pinned:()=>boolean=()=>false) {
  const [visible,reveal]=createSignal(false);
  const [image,display]=createSignal<string>();
  const [failure,fail]=createSignal("");
  const [retry,reload]=createSignal(0);
  createEffect(()=>true,()=>{
    const observer=new window.IntersectionObserver(entries=>reveal(!!entries[0]?.isIntersecting),{rootMargin:"160px 0px"});
    observer.observe(element());
    return ()=>observer.disconnect();
  });
  const needed=createMemo(()=>visible() || pinned());
  createEffect(()=>[needed(),version(),retry()] as const,([load,version])=>{
    display(undefined);fail("");
    if (!load) return;
    let active=true;
    void api.image({id,shot:key,version}).then(src=>{if (active) display(src);},reason=>{if (active) fail(requestError(reason));});
    return ()=>{active=false;};
  });
  return {image,display,failure,fail,reload};
}
