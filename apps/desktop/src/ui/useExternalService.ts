import { createContext, useContext, useEffect, useState } from "react";
import type { Gateway, GatewayRequests, ServiceSelection } from "../contract/gateway";
import type { RequestClient } from "../contract/request";
import { requestError } from "./language";
import { latestRequest, observeWorkspace } from "./workspace-changes";

type Connections = { changes: EventTarget; manage: () => Promise<boolean> };
export const ServiceConnections = createContext<Connections | undefined>(undefined);

type Choice = ServiceSelection | "removed" | undefined;
type Catalog = { options: ServiceSelection[]; choice: Choice; loading: boolean; error?: string };

export function serviceCatalog(accounts: Gateway[], choice: Choice, required?: string): Catalog {
  const options = accounts.flatMap(({host, services}) => services
    .filter(service => !required || service === required).map(service => ({host, service})));
  if (choice && choice !== "removed" && !options.some(item => item.host === choice.host && item.service === choice.service)) {
    return {options, choice:"removed", loading:false};
  }
  return {options, choice, loading:false};
}

export function useExternalService(api: RequestClient<Pick<GatewayRequests, "gateways">>, enabled: boolean, required?: string) {
  const connections = useContext(ServiceConnections);
  const changes = connections?.changes;
  const [catalog, update] = useState<Catalog>();
  const [request] = useState(latestRequest);
  const opened = !!catalog;

  function refresh() {
    update(current => ({options:current?.options ?? [], choice:current?.choice, loading:true}));
    void request.run(() => api.gateways({}),
      accounts => update(current => serviceCatalog(accounts, current?.choice, required)),
      reason => update(current => ({options:[], choice:current?.choice, loading:false, error:requestError(reason)})));
  }

  function reset() {
    request.cancel();
    update(undefined);
  }

  useEffect(() => {
    if (!enabled) { reset(); return; }
    if (!opened || !changes) return;
    const stop = observeWorkspace(changes, change => {
      if (change.kind === "preferences" && change.providerAccounts) refresh();
    });
    return () => { stop(); request.cancel(); };
  }, [api, changes, enabled, opened, required, request]);

  const choice = enabled ? catalog?.choice : undefined;
  const blocked = !!choice && (choice === "removed" || !!catalog?.loading || !!catalog?.error);
  return {
    catalog, required, refresh, reset, blocked, manage:connections?.manage,
    value: choice && choice !== "removed" && !blocked ? choice : undefined,
    choose: (choice?: ServiceSelection) => update(current => current && {...current, choice}),
  };
}

export type ExternalService = ReturnType<typeof useExternalService>;
