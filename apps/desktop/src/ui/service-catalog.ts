import type { Gateway, ServiceSelection } from "../contract/gateway";

type Choice = ServiceSelection | "removed" | undefined;
export type Catalog = { options: ServiceSelection[]; choice: Choice; loading: boolean; error?: string };

export function serviceCatalog(accounts: Gateway[], choice: Choice, required?: string): Catalog {
  const options = accounts.flatMap(({host, services}) => services
    .filter(service => !required || service === required).map(service => ({host, service})));
  if (choice && choice !== "removed" && !options.some(item => item.host === choice.host && item.service === choice.service)) {
    return {options, choice:"removed", loading:false};
  }
  return {options, choice, loading:false};
}

export function serviceSelection(catalog?:Catalog) {
  const choice=catalog?.choice;
  const blocked=!!choice && (choice==="removed" || !!catalog?.loading || !!catalog?.error);
  return {blocked,value:choice && choice!=="removed" && !blocked ? choice : undefined};
}
