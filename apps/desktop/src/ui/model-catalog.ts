import { createContext, useContext } from "react";
import type { ModelOption } from "../contract/model-visibility";
import type { ModelChoice } from "../contract/provider";
import { destinationLabel } from "./reasoning";

export type Catalog={catalog?:ModelOption[];error:string;retry:()=>void};
export const ModelCatalog=createContext<Catalog|undefined>(undefined);

export function useDestinationLabel() {
  const models=useContext(ModelCatalog);
  return (choice:ModelChoice|null)=>destinationLabel(choice,models?.catalog);
}
