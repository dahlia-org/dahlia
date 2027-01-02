import { subscriptions, type ModelKeyProvider, type Subscription } from "../../contract/assistant";
import { defaultWorkspaceName, type Gateway } from "../../contract/gateway";

export type Account=Subscription|"Databricks";

export function providerAccounts(connected:Subscription[],hosts:string[],names:Record<string,string>,keys:ModelKeyProvider[],gateways:Gateway[]) {
  const accounts=new Map<string,{label:string;account?:Account;host?:string;keyProvider?:string}>();
  for (const account of connected) accounts.set("provider:"+account,{label:subscriptions[account],account});
  for (const host of hosts) accounts.set("unity:"+host,{label:names[host] ?? defaultWorkspaceName(host),host,account:"Databricks"});
  for (const {provider,saved} of keys) {
    if (!saved) continue;
    const id="provider:"+provider;
    accounts.set(id,{label:provider,...accounts.get(id),keyProvider:provider});
  }
  for (const {host,managed} of gateways) {
    if (!managed) accounts.set("provider:"+host,{label:host});
  }
  return accounts;
}
