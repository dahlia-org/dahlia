import { createContext, useContext } from "solid-js";
import type { ModelChoice } from "../../contract/provider";

export const ReviewDestination=createContext<(choice:ModelChoice|null)=>string>();
export const useDestinationLabel=()=>useContext(ReviewDestination);
