import { translate } from "./language";
import {useEffect, useState} from "react";
import {CircleArrowUp, RotateCw} from "lucide-react";
import type {UpdateRequests, UpdateStatus} from "../contract/updates";
import type {RequestClient} from "../contract/request";

type Props = {api: RequestClient<UpdateRequests>; changes: EventTarget; report: (message:string) => void};

export function UpdateButton({api, changes, report}: Props) {
  const [status, setStatus] = useState<UpdateStatus>();
  useEffect(() => {
    let revision = 0;
    const refresh = async () => {
      const request = ++revision;
      const value = await api.updateStatus({}).catch(() => undefined);
      if (request === revision) setStatus(value);
    };
    void refresh();
    changes.addEventListener("updateChanged",refresh);
    return () => { changes.removeEventListener("updateChanged",refresh); };
  }, [api,changes]);

  if (status !== "available" && status !== "ready") return null;
  const label = status === "available" ? translate("アップデートがあります") : translate("再起動して更新");
  return <button className="app-update electrobun-webkit-app-region-no-drag" aria-label={label}
    onClick={() => void api.checkForUpdates({}).catch(error => report(String(error)))}>
    {status === "available" ? <CircleArrowUp/> : <RotateCw/>}<span>{status === "available" ? translate("更新") : label}</span>
  </button>;
}
