import { useCallback, useEffect, useState } from "react";
import type { RequestClient } from "../../contract/request";
import type { StorageAccount, StorageRequests } from "../../contract/volume";
import { requestError } from "../language";
import { latestRequest } from "../workspace-changes";

export function useStorageAccounts(api:RequestClient<Pick<StorageRequests,"storageAccounts">>,paused=false) {
  const [pending]=useState(latestRequest);
  const [accounts,setAccounts]=useState<StorageAccount[]>();
  const [error,setError]=useState("");
  const reload=useCallback(()=>{
    setError("");
    setAccounts(undefined);
    return pending.run(()=>api.storageAccounts({}),setAccounts,reason=>setError(requestError(reason)));
  },[api,pending]);
  useEffect(()=>{
    if (!paused) void reload();
    return pending.cancel;
  },[paused,reload,pending]);
  return {accounts,error,reload};
}
