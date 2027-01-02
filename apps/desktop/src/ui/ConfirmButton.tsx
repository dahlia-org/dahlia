import { clickedBackdrop } from "./dialog-backdrop";
import { createTranslator } from "./language";

export function Confirm(props:{label:string;message:string;disabled:boolean;run:()=>void}) {
  const t=createTranslator();
  let dialog!:HTMLDialogElement;
  return <>
    <button type="button" disabled={props.disabled} onClick={()=>dialog.showModal()}>{props.label}</button>
    <dialog class="settings" ref={dialog} aria-label={props.label} onClick={event=>{if (clickedBackdrop(event)) dialog.close();}}>
      <p>{props.message}</p>
      <div class="actions">
        <button type="button" onClick={()=>dialog.close()}>{t("キャンセル")}</button>
        <button type="button" disabled={props.disabled} onClick={()=>{dialog.close();props.run();}}>{props.label}</button>
      </div>
    </dialog>
  </>;
}
