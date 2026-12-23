import { translate } from "./language";
import { clickedBackdrop } from "./dialog-backdrop";
import { useRef } from "react";

type Props = { label:string; message:string; disabled?:boolean; accept:()=>void };

export function ConfirmButton({label,message,disabled,accept}:Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  return <>
    <button type="button" disabled={disabled} onClick={()=>dialog.current?.showModal()}>{label}</button>
    <dialog className="settings" ref={dialog} aria-label={label} onClick={event => { if (clickedBackdrop(event)) event.currentTarget.close(); }}>
      <p>{message}</p>
      <div className="actions">
        <button type="button" onClick={()=>dialog.current?.close()}>{translate("キャンセル")}</button>
        <button type="button" disabled={disabled} onClick={()=>{dialog.current?.close(); accept();}}>{label}</button>
      </div>
    </dialog>
  </>;
}
