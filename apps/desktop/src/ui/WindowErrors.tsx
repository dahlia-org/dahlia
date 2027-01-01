import { english, translate, type Message } from "./language";
import { useState } from "react";
import type { MeetingError } from "../contract/library";

type ActionError = {meeting?: string; source: "action" | "capture" | "start" | `summaryFile:${string}`; message: string};

export function useWindowErrors() {
  const [errors, setErrors] = useState<ActionError[]>([]);

  function report(message: string, meeting?: string, source: ActionError["source"] = "action") {
    setErrors(current => {
      const rest = current.filter(item => item.meeting !== meeting || item.source !== source);
      return message ? [...rest, {meeting, source, message}] : rest;
    });
  }

  function dismiss(error: ActionError) {
    setErrors(current => current.filter(item => item !== error));
  }

  return {errors, report, dismiss};
}

export function ErrorBanner({message, close, checkAccess}: {message: string; close: () => void; checkAccess?: () => void}) {
  const count = Object.hasOwn(english,message) ? undefined : message.match(/^\d+(?= )/)?.[0];
  const key = count ? message.replace(/^\d+/, "{0}") : message;
  return <div className="error-banner" role="alert">
    <span>{Object.hasOwn(english,key) ? translate(key as Message, ...(count ? [count] : [])) : message}</span>
    {checkAccess && <button onClick={checkAccess}>{translate("アクセス権を確認")}</button>}
    <button onClick={close}>{translate("閉じる")}</button>
  </div>;
}

type Props = {
  local: ReturnType<typeof useWindowErrors>;
  meeting?: string;
  errors?: MeetingError[];
  checkAccess: () => void;
  dismiss: (id: string, errorId: string) => void;
};

export function WindowErrors({local, meeting, errors, dismiss, checkAccess}: Props) {
  const visible = local.errors.filter(item => !item.meeting || item.meeting === meeting);
  if (!visible.length && !(meeting && errors?.length)) return null;
  return <div className="window-errors">
    {visible.map(item => <ErrorBanner key={`${item.meeting}:${item.source}`} message={item.message} close={() => local.dismiss(item)}
      checkAccess={item.source === "capture" || item.source === "start" && !!item.meeting ? checkAccess : undefined}/>)}
    {meeting && errors?.map(error => <ErrorBanner key={error.id} message={error.message} close={() => dismiss(meeting, error.id)}
      checkAccess={error.checkAccess ? checkAccess : undefined}/>)}
  </div>;
}
